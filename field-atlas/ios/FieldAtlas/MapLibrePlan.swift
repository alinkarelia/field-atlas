import SwiftUI
import MapLibre
import CoreLocation
import FieldCore

struct MapLibrePlan:UIViewRepresentable {
    var records:[Observation];var origin:GeoOrigin?
    var accessibilityID="survey-map"
    var catalog:TerritoryCatalog?=nil;var mapURL:URL?=nil
    var basemapStyleURL:URL?=nil
    var geographicPosition:GeoOrigin?=nil;var accuracy:Double?=nil
    var focus:GeoOrigin?=nil;var focusZoom:Double=12
    var focusBounds:[Double]?=nil
    var track:[[[Double]]]=[];var currentPosition:[Double]?=nil
    var centerRequest:UUID?=nil;var zoomRequest=0;var fitRequest:UUID?=nil
    var selectedPlace:TerritoryPlace?=nil
    var reviewPoints:[[Double]]=[];var selectedVertex:Int?=nil;var problemSegments:[[[Double]]]=[]
    var placing=false
    var onPick:(([Double])->Void)?=nil;var onVertex:((Int)->Void)?=nil;var onSite:((TerritoryPlace)->Void)?=nil
    var onRecord:((String)->Void)?=nil
    var onScale:((String)->Void)?=nil
    var onMapError:((URL?)->Void)?=nil
    var onMapCenter:((GeoOrigin)->Void)?=nil
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->MLNMapView {
        MapNetworking.configure()
        let map=SurveyMapView(frame:.zero,styleURL:basemapStyleURL ?? Bundle.main.url(forResource:"map-style",withExtension:"json"))
        map.prefetchesTiles=false
        map.delegate=context.coordinator;map.accessibilityIdentifier=accessibilityID
        map.onLayout={ [weak coordinator=context.coordinator] map in coordinator?.fitInitial(map) }
        map.logoView.isHidden=true;map.attributionButton.isHidden=true
        let tap=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView=false
        tap.delegate=context.coordinator
        for gesture in map.gestureRecognizers ?? [] {if let existing=gesture as? UITapGestureRecognizer,existing.numberOfTapsRequired==2{tap.require(toFail:existing)}}
        map.addGestureRecognizer(tap)
        context.coordinator.map=map
        return map
    }
    func updateUIView(_ map:MLNMapView,context:Context){
        let c=context.coordinator,old=c.parent;c.parent=self
        if old.basemapStyleURL != basemapStyleURL{map.styleURL=basemapStyleURL ?? Bundle.main.url(forResource:"map-style",withExtension:"json")}
        if old.mapURL != mapURL{c.installBase(map)}
        c.fitInitial(map)
        if old.fitRequest != fitRequest{c.fit(map)}
        if old.zoomRequest != zoomRequest{map.setZoomLevel(map.zoomLevel+Double(zoomRequest-old.zoomRequest),animated:false)}
        if old.centerRequest != centerRequest{c.awaitingPosition=true}
        if c.awaitingPosition,let p=geographicPosition{map.setCenter(CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon),zoomLevel:(accuracy ?? 0)>1000 ? 10:(accuracy ?? 0)>100 ? 14:17,animated:false);c.awaitingPosition=false;c.initializedCamera=true}
        if old.focus != focus || old.focusBounds != focusBounds,let p=focus{if !c.fitCoverage(map){map.setCenter(CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon),zoomLevel:focusZoom,animated:false)};c.initializedCamera=true;c.awaitingPosition=false}
        if old.selectedPlace?.id != selectedPlace?.id,let p=selectedPlace?.point{map.setCenter(CLLocationCoordinate2D(latitude:p[0],longitude:p[1]),zoomLevel:16,animated:false)}
        c.refresh(map)
    }
    final class Coordinator:NSObject,MLNMapViewDelegate,UIGestureRecognizerDelegate {
        var parent:MapLibrePlan;weak var map:MLNMapView?
        var towns:[(String,CLLocationCoordinate2D)]=[]
        var initializedCamera=false
        var renderedGeometry:[String:[[[Double]]]]=[:]
        var awaitingPosition:Bool
        init(_ parent:MapLibrePlan){self.parent=parent;awaitingPosition=parent.records.isEmpty && parent.origin==nil && parent.focus==nil}
        @objc func tap(_ gesture:UITapGestureRecognizer){
            guard gesture.state == .ended,let map else{return}
            let point=gesture.location(in:map)
            if let onVertex=parent.onVertex {
                let nearby=parent.reviewPoints.indices.compactMap{i->(Int,CGFloat)? in
                    guard let c=SurveyGeography.coordinate(parent.reviewPoints[i],origin:parent.origin) else{return nil}
                    let p=map.convert(c,toPointTo:map),distance=hypot(p.x-point.x,p.y-point.y)
                    return distance<=24 ? (i,distance):nil
                }.min{$0.1<$1.1}
                if let nearby{onVertex(nearby.0);return}
            }
            // Annotation selection has its own action; do not simultaneously place a field point.
            if !parent.placing,let hit=map.hitTest(point,with:nil),hit is MLNAnnotationView || hit.superview is MLNAnnotationView{return}
            if !parent.placing,let onRecord=parent.onRecord {
                var closest:(String,CGFloat)?
                for record in parent.records where record.isSurvey {
                    for part in record.surveyDisplayParts where part.count>=2 {
                        var pixels=part.compactMap{SurveyGeography.coordinate($0,origin:record.origin)}.map{map.convert($0,toPointTo:map)}
                        guard pixels.count==part.count else{continue}
                        if record.isConfirmedBoundary{pixels.append(pixels[0])}
                        for i in 1..<pixels.count {
                            let a=pixels[i-1],b=pixels[i],dx=b.x-a.x,dy=b.y-a.y,length=dx*dx+dy*dy
                            let t=length>0 ? max(0,min(1,((point.x-a.x)*dx+(point.y-a.y)*dy)/length)):0
                            let distance=hypot(point.x-a.x-t*dx,point.y-a.y-t*dy)
                            if distance<=16 && distance<(closest?.1 ?? 17){closest=(record.id,distance)}
                        }
                    }
                }
                if let closest{onRecord(closest.0);return}
            }
            let coordinate=map.convert(point,toCoordinateFrom:map)
            if CLLocationCoordinate2DIsValid(coordinate){parent.onPick?([coordinate.latitude,coordinate.longitude])}
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool {
            parent.placing && gestureRecognizer is UITapGestureRecognizer && otherGestureRecognizer is UITapGestureRecognizer
        }
        func fitInitial(_ map:MLNMapView){
            guard !initializedCamera,map.bounds.width>1,map.bounds.height>1,map.style != nil else{return}
            initializedCamera=true;fit(map)
        }
        func fit(_ map:MLNMapView){
            if fitCoverage(map){return}
            let coordinates=parent.records.flatMap{record in ([record.point].compactMap{$0}+record.points+record.segments.flatMap{$0}).compactMap{SurveyGeography.coordinate($0,origin:record.origin)}} + parent.track.flatMap{$0}.compactMap{SurveyGeography.coordinate($0,origin:parent.origin)}
            if let first=coordinates.first {
                let latitudes=coordinates.map(\.latitude),longitudes=coordinates.map(\.longitude)
                let sw=CLLocationCoordinate2D(latitude:latitudes.min()!,longitude:longitudes.min()!),ne=CLLocationCoordinate2D(latitude:latitudes.max()!,longitude:longitudes.max()!)
                if abs(sw.latitude-ne.latitude)+abs(sw.longitude-ne.longitude)<0.00001{map.setCenter(first,zoomLevel:18,animated:false)}
                else{map.setVisibleCoordinateBounds(MLNCoordinateBounds(sw:sw,ne:ne),edgePadding:UIEdgeInsets(top:min(150,map.bounds.height*0.18),left:min(50,map.bounds.width*0.12),bottom:min(260,map.bounds.height*0.32),right:min(65,map.bounds.width*0.15)),animated:false)}
            }
            else if let origin=parent.origin{map.setCenter(CLLocationCoordinate2D(latitude:origin.lat,longitude:origin.lon),zoomLevel:17,animated:false)}
            else if let p=parent.focus ?? parent.geographicPosition{map.setCenter(CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon),zoomLevel:parent.focus != nil ? parent.focusZoom:16,animated:false)}
            else{map.setCenter(CLLocationCoordinate2D(latitude:62,longitude:35),zoomLevel:3,animated:false)}
        }
        @discardableResult func fitCoverage(_ map:MLNMapView)->Bool{
            guard let b=parent.focusBounds,b.count==4,b.allSatisfy(\.isFinite),b[0]<b[2],b[1]<b[3] else{return false}
            let sw=CLLocationCoordinate2D(latitude:b[1],longitude:b[0]),ne=CLLocationCoordinate2D(latitude:b[3],longitude:b[2])
            guard CLLocationCoordinate2DIsValid(sw),CLLocationCoordinate2DIsValid(ne)else{return false}
            map.setVisibleCoordinateBounds(MLNCoordinateBounds(sw:sw,ne:ne),edgePadding:UIEdgeInsets(top:min(130,map.bounds.height*0.15),left:32,bottom:min(230,map.bounds.height*0.3),right:64),animated:false)
            return true
        }
        func mapView(_ mapView:MLNMapView,didFinishLoading style:MLNStyle){renderedGeometry=[:];installBase(mapView);fitInitial(mapView);refresh(mapView)}
        func mapViewDidFailLoadingMap(_ mapView:MLNMapView,withError error:Error){let failedStyle=mapView.styleURL;DispatchQueue.main.async{[weak self] in self?.parent.onMapError?(failedStyle)}}
        func installBase(_ map:MLNMapView){
            if parent.basemapStyleURL != nil{towns=[];return}
            guard let style=map.style,let url=parent.mapURL,let background=style.layer(withIdentifier:"background") else{return}
            for name in ["boundary","water","green","road","building"]{if let layer=style.layer(withIdentifier:"territory-"+name){style.removeLayer(layer)}}
            if let source=style.source(withIdentifier:"territory"){style.removeSource(source)}
            let source=MLNShapeSource(identifier:"territory",url:url,options:nil);style.addSource(source)
            // Basemap layers must stay below MapLibre's shape-annotation layers.
            // Appending them with addLayer hides recorded paths and boundary strokes.
            var previous:MLNStyleLayer=background
            for (kind,color) in [("boundary",UIColor(red:0.9,green:0.93,blue:0.87,alpha:1)),("water",UIColor(red:0.67,green:0.82,blue:0.85,alpha:1)),("green",UIColor(red:0.75,green:0.82,blue:0.7,alpha:1)),("building",UIColor(red:0.76,green:0.71,blue:0.63,alpha:1))]{
                let layer=MLNFillStyleLayer(identifier:"territory-"+kind,source:source)
                layer.predicate=NSPredicate(format:"layer == %@",kind);layer.fillColor=NSExpression(forConstantValue:color)
                if kind=="building"{layer.minimumZoomLevel=13};style.insertLayer(layer,above:previous);previous=layer
            }
            let road=MLNLineStyleLayer(identifier:"territory-road",source:source);road.predicate=NSPredicate(format:"layer == %@","road")
            road.lineColor=NSExpression(forConstantValue:UIColor(red:0.68,green:0.58,blue:0.43,alpha:1));road.lineWidth=NSExpression(forConstantValue:1.4);style.insertLayer(road,above:previous)
            towns=[]
            if let data=try? Data(contentsOf:url),let json=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],let features=json["features"] as? [[String:Any]]{
                for f in features{guard let p=f["properties"] as? [String:Any],p["layer"] as? String=="settlement",let name=p["name"] as? String,let geometry=f["geometry"] as? [String:Any],let point=geometry["coordinates"] as? [Double],point.count==2 else{continue};towns.append((name,CLLocationCoordinate2D(latitude:point[1],longitude:point[0])))}
            }
        }
        func mapView(_ mapView:MLNMapView,regionDidChangeAnimated animated:Bool){refresh(mapView);let p=GeoOrigin(lat:mapView.centerCoordinate.latitude,lon:mapView.centerCoordinate.longitude);DispatchQueue.main.async{[weak self] in self?.parent.onMapCenter?(p)}}
        func refresh(_ map:MLNMapView){
            guard map.style != nil else{return}
            // Keep measurement geometry in persistent style sources. Replacing
            // every shape annotation on each layout/region callback briefly
            // removes the very lines a person is trying to review.
            var geometry:[String:[[[Double]]]]=[:]
            func append(_ name:String,_ coordinates:[CLLocationCoordinate2D]){
                geometry[name,default:[]].append(coordinates.map{[$0.longitude,$0.latitude]})
            }
            if let existing=map.annotations{map.removeAnnotations(existing)}
            for record in parent.records {
                guard let recordOrigin=record.origin else{continue}
                func coordinate(_ point:[Double])->CLLocationCoordinate2D?{SurveyGeography.coordinate(point,origin:recordOrigin)}
                if let point=record.point,let location=coordinate(point){let a=TerritoryAnnotation();a.coordinate=location;a.title=record.title.isEmpty ? "Полевой объект":record.title;a.kind="field";a.recordID=record.id;a.recordKind=record.kind;map.addAnnotation(a)}
                if record.isSurvey{for part in record.surveyDisplayParts where part.count==1{if let location=coordinate(part[0]){let a=TerritoryAnnotation();a.coordinate=location;a.title=record.title+" · отдельная точка";a.kind="field";a.recordID=record.id;map.addAnnotation(a)}}}
                for part in record.surveyDisplayParts where part.count>=2 {
                    var coords=part.compactMap(coordinate);guard coords.count==part.count else{continue}
                    if record.isConfirmedBoundary{coords.append(coords[0]);append("boundary-fill",coords);append("boundary-line",coords)}
                    else if record.isSurvey && record.status != "complete"{append("draft-line",coords)}
                    else if record.kind=="road"{append("road-line",coords)}
                    else if record.kind=="path"{append("path-line",coords)}
                    else{append("boundary-line",coords)}
                }
            }
            for part in parent.track where part.count>=2{let coordinates=part.compactMap{SurveyGeography.coordinate($0,origin:parent.origin)};if coordinates.count==part.count{append("track-line",coordinates)}}
            let nonempty=parent.track.filter{!$0.isEmpty}
            for i in nonempty.indices.dropFirst(){
                let a=nonempty[i-1].last!,b=nonempty[i][0]
                guard a.count==2,b.count==2,let c=SurveyGeography.coordinate([(a[0]+b[0])/2,(a[1]+b[1])/2],origin:parent.origin) else{continue}
                let mark=TerritoryAnnotation();mark.kind="gap";mark.coordinate=c;mark.title="Разрыв \(i) · \(Int(SurveyGeometry.distance(a,b))) м";map.addAnnotation(mark)
            }
            for part in parent.problemSegments where part.count>=2{
                let coordinates=part.compactMap{SurveyGeography.coordinate($0,origin:parent.origin)}
                if coordinates.count==part.count{append("problem-line",coordinates)}
            }
            var drawn:[CGPoint]=[]
            for i in parent.reviewPoints.indices {
                guard let c=SurveyGeography.coordinate(parent.reviewPoints[i],origin:parent.origin) else{continue}
                let p=map.convert(c,toPointTo:map),selected=i==parent.selectedVertex
                guard selected || map.bounds.contains(p) && !drawn.contains(where:{hypot($0.x-p.x,$0.y-p.y)<20}) else{continue}
                let a=TerritoryAnnotation();a.kind=selected ? "vertex-selected":"vertex";a.coordinate=c;a.title="Точка \(i+1)";a.vertexIndex=i;map.addAnnotation(a);drawn.append(p)
            }
            if let p=parent.geographicPosition{
                let c=CLLocationCoordinate2D(latitude:p.lat,longitude:p.lon)
                if let radius=parent.accuracy,radius>0,radius<=10000{
                    var circle=(0..<64).compactMap{i in SurveyGeography.coordinate([radius*cos(Double(i)*2 * .pi/64),radius*sin(Double(i)*2 * .pi/64)],origin:p)}
                    if let first=circle.first{circle.append(first);append("accuracy-fill",circle);append("accuracy-line",circle)}
                }
                let a=TerritoryAnnotation();a.kind="gps";a.coordinate=c;a.title="Моё положение";map.addAnnotation(a)
            }else if let p=parent.currentPosition,let c=SurveyGeography.coordinate(p,origin:parent.origin){let a=TerritoryAnnotation();a.kind="gps";a.coordinate=c;a.title="Моё положение";map.addAnnotation(a)}
            renderGeometry(map,geometry)
            let important:Set<String>=["Вытегра","Ошта","Анненский Мост","Саминский Погост","Янишево"]
            for (name,coordinate) in towns where map.zoomLevel>=11 || important.contains(name){
                let point=map.convert(coordinate,toPointTo:map);guard map.bounds.insetBy(dx:-80,dy:-30).contains(point)else{continue}
                let a=TerritoryAnnotation();a.kind="town";a.coordinate=coordinate;a.title=name;map.addAnnotation(a)
            }
            if map.zoomLevel>=12 {
                for p in parent.catalog?.places ?? []{guard let point=p.point else{continue};let coordinate=CLLocationCoordinate2D(latitude:point[0],longitude:point[1]);guard map.bounds.contains(map.convert(coordinate,toPointTo:map))else{continue};let a=TerritoryAnnotation();a.coordinate=coordinate;a.title=p.name;a.siteID=p.id;a.kind="site";map.addAnnotation(a)}
            }
            guard initializedCamera else{return}
            let meters=map.metersPerPoint(atLatitude:map.centerCoordinate.latitude)*100
            let label=meters>=1000 ? String(format:"100 пт ≈ %.1f км",meters/1000):String(format:"100 пт ≈ %.0f м",meters)
            DispatchQueue.main.async{[weak self] in self?.parent.onScale?(label)}
        }
        private func renderGeometry(_ map:MLNMapView,_ geometry:[String:[[[Double]]]]){
            guard let style=map.style else{return}
            let green=UIColor(red:0.05,green:0.4,blue:0.28,alpha:1)
            let layers:[(String,UIColor,Bool)]=[
                ("accuracy-fill",UIColor.systemBlue.withAlphaComponent(0.12),true),
                ("boundary-fill",UIColor(red:0.25,green:0.5,blue:0.3,alpha:0.22),true),
                ("accuracy-line",UIColor.systemBlue.withAlphaComponent(0.4),false),
                ("boundary-line",green,false),("road-line",UIColor(red:0.08,green:0.35,blue:0.62,alpha:1),false),
                ("path-line",UIColor(red:0.5,green:0.3,blue:0.12,alpha:1),false),("draft-line",.systemOrange,false),
                ("track-line",green,false),("problem-line",.systemRed,false)]
            for (name,color,fill) in layers {
                let id="field-survey-"+name,parts=geometry[name] ?? []
                let existing=style.source(withIdentifier:id) as? MLNShapeSource
                if existing != nil && renderedGeometry[name]==parts{continue}
                let shapes:[MLNShape]=parts.map{part in
                    var coordinates=part.map{CLLocationCoordinate2D(latitude:$0[1],longitude:$0[0])}
                    if fill{return MLNPolygon(coordinates:&coordinates,count:UInt(coordinates.count))}
                    return MLNPolyline(coordinates:&coordinates,count:UInt(coordinates.count))
                }
                let collection=MLNShapeCollection(shapes:shapes)
                if let existing{existing.shape=collection}
                else{
                    let source=MLNShapeSource(identifier:id,shape:collection,options:[.simplificationTolerance:0])
                    style.addSource(source)
                    if fill{let layer=MLNFillStyleLayer(identifier:id,source:source);layer.fillColor=NSExpression(forConstantValue:color);style.addLayer(layer)}
                    else{
                        // White casing keeps measured lines legible over forests,
                        // buildings and raster roads without inventing continuity.
                        if name != "accuracy-line"{let casing=MLNLineStyleLayer(identifier:id+"-casing",source:source);casing.lineColor=NSExpression(forConstantValue:UIColor.white.withAlphaComponent(0.9));casing.lineWidth=NSExpression(forConstantValue:7);style.addLayer(casing)}
                        let layer=MLNLineStyleLayer(identifier:id,source:source);layer.lineColor=NSExpression(forConstantValue:color);layer.lineWidth=NSExpression(forConstantValue:4);style.addLayer(layer)
                    }
                }
                renderedGeometry[name]=parts
            }
        }
        func mapView(_ mapView:MLNMapView,viewFor annotation:MLNAnnotation)->MLNAnnotationView? {
            guard let item=annotation as? TerritoryAnnotation else{return nil}
            let view=MLNAnnotationView(reuseIdentifier:nil),label=UILabel()
            if item.kind=="town" || item.kind=="gap"{label.text=item.title;label.font = .systemFont(ofSize:11,weight:.semibold);label.textColor = item.kind=="gap" ? .systemRed:.darkGray;label.backgroundColor=UIColor.white.withAlphaComponent(0.9);label.sizeToFit();view.frame=CGRect(x:0,y:0,width:label.bounds.width+8,height:22);label.frame=view.bounds.insetBy(dx:4,dy:2);view.isUserInteractionEnabled=false}
            else if let index=item.vertexIndex{let selected=item.kind=="vertex-selected",size:CGFloat=selected ? 30:10;view.frame=CGRect(x:0,y:0,width:size,height:size);view.backgroundColor=selected ? .systemBlue:.white;view.layer.cornerRadius=size/2;view.layer.borderWidth=2;view.layer.borderColor=UIColor.systemOrange.cgColor;label.text=selected ? "\(index+1)":"";label.font = .systemFont(ofSize:10,weight:.semibold);label.textColor = .white;label.textAlignment = .center;label.frame=view.bounds}
            else if item.kind=="field",let kind=item.recordKind{
                view.frame=CGRect(x:0,y:0,width:44,height:44)
                let color:UIColor=["dump","obstacle","anomaly"].contains(kind) ? UIColor(red:0.58,green:0.29,blue:0.03,alpha:1):["entrance","container"].contains(kind) ? UIColor(red:0.08,green:0.35,blue:0.62,alpha:1):UIColor(red:0.04,green:0.36,blue:0.29,alpha:1)
                let circle=UIView(frame:CGRect(x:4,y:4,width:36,height:36));circle.backgroundColor=color;circle.layer.cornerRadius=18;circle.layer.borderColor=UIColor.white.cgColor;circle.layer.borderWidth=2;circle.isUserInteractionEnabled=false
                let symbol=SurveyFeature(rawValue:kind)?.symbol ?? (kind=="grave" ? "person.text.rectangle":kind=="room" ? "door.left.hand.open":"mappin")
                let icon=UIImageView(image:UIImage(systemName:symbol,withConfiguration:UIImage.SymbolConfiguration(pointSize:16,weight:.semibold)));icon.tintColor = .white;icon.contentMode = .scaleAspectFit;icon.frame=CGRect(x:10,y:10,width:24,height:24);icon.isUserInteractionEnabled=false
                view.addSubview(circle);view.addSubview(icon);view.accessibilityIdentifier="field-marker-"+kind
            }
            else{view.frame=CGRect(x:0,y:0,width:32,height:32);view.backgroundColor=item.kind=="gps" ? .systemBlue:item.kind=="field" ? .systemOrange:UIColor(red:0.16,green:0.35,blue:0.28,alpha:1);view.layer.cornerRadius=16;view.layer.borderColor=UIColor.white.cgColor;view.layer.borderWidth=2;label.text=item.kind=="gps" ? "●":item.kind=="field" ? "+":"•";label.textColor = .white;label.textAlignment = .center;label.frame=view.bounds}
            view.addSubview(label);view.isAccessibilityElement=item.kind != "town";view.accessibilityLabel=item.title;return view
        }
        func mapView(_ mapView:MLNMapView,didSelect annotation:MLNAnnotation){
            guard !parent.placing,let item=annotation as? TerritoryAnnotation else{return}
            if let id=item.siteID,let p=parent.catalog?.places.first(where:{$0.id==id}){parent.onSite?(p)}
            else if let id=item.recordID{parent.onRecord?(id)}
        }
        func mapView(_ mapView:MLNMapView,strokeColorForShapeAnnotation annotation:MLNShape)->UIColor{annotation is SurveyProblemPolyline ? .systemRed:annotation is SurveyDraftPolyline ? .systemOrange:annotation is GPSAccuracyPolygon ? UIColor.systemBlue.withAlphaComponent(0.4):UIColor(red:0.05,green:0.4,blue:0.28,alpha:1)}
        func mapView(_ mapView:MLNMapView,lineWidthForPolylineAnnotation annotation:MLNPolyline)->CGFloat{4}
        func mapView(_ mapView:MLNMapView,fillColorForPolygonAnnotation annotation:MLNPolygon)->UIColor{annotation is GPSAccuracyPolygon ? UIColor.systemBlue.withAlphaComponent(0.12):UIColor(red:0.25,green:0.5,blue:0.3,alpha:0.22)}
    }
}
final class SurveyMapView:MLNMapView {
    var onLayout:((MLNMapView)->Void)?
    override func layoutSubviews(){super.layoutSubviews();onLayout?(self)}
}
final class TerritoryAnnotation:MLNPointAnnotation {var kind="site";var siteID:String?;var recordID:String?;var recordKind:String?;var vertexIndex:Int?}
final class GPSAccuracyPolygon:MLNPolygon {}
final class SurveyDraftPolyline:MLNPolyline {}
final class SurveyProblemPolyline:MLNPolyline {}

enum SurveyGeography {
    static func coordinate(_ point:[Double],origin:GeoOrigin?)->CLLocationCoordinate2D? {
        guard let origin,point.count==2,point.allSatisfy(\.isFinite),origin.lat.isFinite,origin.lon.isFinite,abs(origin.lat)<89.9,abs(origin.lon)<=180 else{return nil}
        let value=CLLocationCoordinate2D(latitude:origin.lat+point[1]/111320,longitude:origin.lon+point[0]/(111320*cos(origin.lat * .pi/180)))
        return CLLocationCoordinate2DIsValid(value) ? value:nil
    }
}
