import Foundation
import CoreLocation
import FieldCore

struct SurveyFix:Codable,Equatable {
    var latitude:Double;var longitude:Double;var accuracy:Double;var time:Double;var result:String
}
struct TrackSnapshot:Codable,Equatable {
    var kind:String;var points:[[Double]];var segments:[[[Double]]];var needsReview:Bool
    var manual:Bool?=nil;var origin:GeoOrigin?=nil
    var id:String?=nil;var fixes:[SurveyFix]?=nil;var startedAt:Double?=nil
}

@MainActor final class LocationRecorder:NSObject,ObservableObject,CLLocationManagerDelegate {
    @Published var position:[Double]?;@Published var positionTime:Date?;@Published var accuracy:Double?
    @Published var message="Положение не определено"
    @Published var points:[[Double]]=[];@Published var segments:[[[Double]]]=[]
    @Published var recording=false;@Published var paused=false;@Published var needsReview=false;@Published var manual=false
    @Published private(set) var geographicPosition:GeoOrigin?
    @Published private(set) var authorization:CLAuthorizationStatus = .notDetermined
    @Published private(set) var reducedAccuracy=false;@Published private(set) var locating=false
    @Published private(set) var gapReason:String?
    var trackChanged:(()->Void)?;var origin:GeoOrigin?;var originChanged:((GeoOrigin)->Void)?
    private(set) var trackID=UUID().uuidString
    private(set) var fixes:[SurveyFix]=[]
    private(set) var startedAt=Date().timeIntervalSince1970
    private let manager=CLLocationManager()
    private var last:CLLocation?;private var lastReceived:Date?;private var breakNext=false
    override init(){
        super.init()
        #if DEBUG
        // Deterministic UI/unit fixtures feed receive() directly. Simulator
        // permission callbacks must not overwrite their supplied GPS status.
        if ProcessInfo.processInfo.environment["FIELD_ATLAS_TEST_SESSION"]==nil{manager.delegate=self}
        #else
        manager.delegate=self
        #endif
        manager.desiredAccuracy=kCLLocationAccuracyBest
        manager.distanceFilter=0.7;manager.activityType = .fitness;manager.pausesLocationUpdatesAutomatically=false
        authorization=manager.authorizationStatus
    }
    func locate(){
        #if DEBUG
        if ProcessInfo.processInfo.environment["FIELD_ATLAS_TEST_SESSION"] != nil {
            if let value=ProcessInfo.processInfo.environment["FIELD_ATLAS_TEST_LOCATION"] {
                let p=value.split(separator:",").compactMap{Double($0)}
                if p.count==3 {authorization = .authorizedWhenInUse;receive(CLLocation(coordinate:.init(latitude:p[0],longitude:p[1]),altitude:0,horizontalAccuracy:p[2],verticalAccuracy:100,timestamp:Date()))}
            };return
        }
        #endif
        authorization=manager.authorizationStatus;reducedAccuracy=manager.accuracyAuthorization == .reducedAccuracy
        switch authorization {
        case .notDetermined:locating=true;message="Разрешите определение положения";manager.requestWhenInUseAuthorization()
        case .authorizedAlways,.authorizedWhenInUse:
            locating=true
            if visiblePosition==nil{message="Определяем положение… Можно начать карточку или рисовать вручную."}
            manager.allowsBackgroundLocationUpdates=recording && !manual && !paused
            manager.showsBackgroundLocationIndicator=manager.allowsBackgroundLocationUpdates
            manager.startUpdatingLocation()
        case .denied:locating=false;message="Геолокация запрещена · можно рисовать вручную"
        case .restricted:locating=false;message="Геолокация ограничена устройством"
        @unknown default:locating=false;message="Геолокация недоступна"
        }
    }
    func requestPrecise(){manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey:"FieldSurvey"){[weak self] _ in Task{@MainActor in self?.locate()}}}
    var visiblePosition:GeoOrigin? {
        guard let time=positionTime,(-1..<60).contains(Date().timeIntervalSince(time)),let accuracy,accuracy>=0,accuracy<=10000 else{return nil};return geographicPosition
    }
    var freshPosition:[Double]? {
        guard let time=positionTime,(-1..<15).contains(Date().timeIntervalSince(time)),let accuracy,accuracy>=0,accuracy<=20 else{return nil};return position
    }
    var canOpenSettings:Bool{authorization == .denied || authorization == .restricted}
    var gapCount:Int{max(0,segments.filter{!$0.isEmpty}.count-1)}
    func snapshot(kind:String)->TrackSnapshot{TrackSnapshot(kind:kind,points:points,segments:segments,needsReview:needsReview,manual:manual,origin:origin,id:trackID,fixes:fixes,startedAt:startedAt)}
    func restore(_ saved:TrackSnapshot){
        if let savedOrigin=saved.origin{origin=savedOrigin}
        trackID=saved.id ?? UUID().uuidString;fixes=saved.fixes ?? [];startedAt=saved.startedAt ?? Date().timeIntervalSince1970
        points=saved.points;segments=saved.segments;needsReview=saved.needsReview;manual=saved.manual ?? false
        paused = !manual;recording=true;breakNext=true;last=nil;lastReceived=nil
        gapReason="Запись восстановлена после перерыва"
        message=manual ? "Контур восстановлен · добавляйте точки":"Обход восстановлен · запись на паузе"
    }
    func begin(manual:Bool=false){
        self.manual=manual;trackID=UUID().uuidString;startedAt=Date().timeIntervalSince1970;fixes=[]
        breakNext=false;points=[];segments=[];last=nil;needsReview=manual;recording=true;paused=false;gapReason=nil
        if manual{message="Касайтесь карты, добавляя углы по порядку"}else{locate()}
    }
    func addManual(_ point:[Double]){
        guard manual,recording,!paused,point.count==2,point.allSatisfy(\.isFinite) else{return}
        if let last=points.last,SurveyGeometry.distance(last,point)<0.05{return}
        guard points.count<10000 else{pauseForWork();message="Сохраните эту часть перед продолжением";return}
        points.append(point);segments=[points];trackChanged?()
    }
    func pauseForWork(){
        guard recording else{return};paused=true;breakNext=true;gapReason="Пауза в записи"
        manager.allowsBackgroundLocationUpdates=false;trackChanged?()
    }
    func pause(){
        if paused{paused=false;breakNext = !points.isEmpty;gapReason=nil;locate();trackChanged?()}
        else{pauseForWork()}
    }
    func undo(){
        guard !points.isEmpty else{return};points.removeLast()
        while segments.last?.isEmpty == true{segments.removeLast()}
        if !segments.isEmpty{segments[segments.count-1].removeLast()}
        // Undo changes the drawn line, not the last trustworthy GPS fix.
        // Keeping it prevents a subsequent GPS jump from bypassing validation.
        needsReview=true;trackChanged?()
    }
    func stop(){recording=false;manager.allowsBackgroundLocationUpdates=false}
    func refreshAge(now:Date=Date()){
        guard let time=positionTime,now.timeIntervalSince(time)>15 else{return}
        positionTime=nil;markGap("Нет свежей позиции GPS");message="Нет свежей позиции · обход сохранён, ждём сигнал"
    }
    func stopLocation(){locating=false;manager.stopUpdatingLocation();manager.allowsBackgroundLocationUpdates=false}
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager){
        authorization=manager.authorizationStatus;reducedAccuracy=manager.accuracyAuthorization == .reducedAccuracy
        if canOpenSettings{position=nil;geographicPosition=nil;positionTime=nil;locating=false;markGap("Нет разрешения на геолокацию");message="GPS запрещён · откройте настройки"}
        else if locating && (authorization == .authorizedAlways || authorization == .authorizedWhenInUse){locate()}
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error){
        positionTime=nil;markGap("Потерян сигнал GPS");message="Нет свежей позиции. Собранные точки сохранены."
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]){for value in locations.sorted(by:{$0.timestamp<$1.timestamp}){receive(value)}}
    private func markGap(_ reason:String){
        guard recording,!manual,!paused else{return}
        let changed=gapReason != reason || !breakNext
        breakNext = !points.isEmpty;needsReview = needsReview || !points.isEmpty;gapReason=reason
        if changed{trackChanged?()}
    }
    private func evidence(_ value:CLLocation,_ result:String){
        guard fixes.count<30000 else{return}
        fixes.append(SurveyFix(latitude:value.coordinate.latitude,longitude:value.coordinate.longitude,accuracy:value.horizontalAccuracy,time:value.timestamp.timeIntervalSince1970,result:result))
    }
    func receive(_ value:CLLocation,now:Date=Date()){
        guard value.horizontalAccuracy.isFinite,value.horizontalAccuracy>=0,(-2..<15).contains(now.timeIntervalSince(value.timestamp)),CLLocationCoordinate2DIsValid(value.coordinate),lastReceived.map({value.timestamp>$0}) ?? true else{return}
        lastReceived=value.timestamp;accuracy=value.horizontalAccuracy;positionTime=value.timestamp
        geographicPosition=GeoOrigin(lat:value.coordinate.latitude,lon:value.coordinate.longitude)
        message=value.horizontalAccuracy>12 ? "Положение ±\(Int(min(1_000_000,value.horizontalAccuracy))) м · для обхода ждём точнее":"GPS ±\(Int(value.horizontalAccuracy)) м"
        if origin==nil && recording && manual && !points.isEmpty{message="Локальный контур не привязан к GPS";return}
        if origin==nil && value.horizontalAccuracy<=20{origin=geographicPosition;originChanged?(origin!)}
        if let origin{position=Geometry.local(lat:value.coordinate.latitude,lon:value.coordinate.longitude,origin:origin)}
        guard recording,!manual,!paused else{return}
        guard points.count<10000 else{pauseForWork();message="Записано 10 000 точек. Сохраните эту часть и продолжите новой линией.";return}
        guard value.horizontalAccuracy<=12,let position else{evidence(value,"accuracy");markGap("Слабый GPS: ±\(Int(min(1_000_000,value.horizontalAccuracy))) м");return}
        if let previous=last {
            let dt=value.timestamp.timeIntervalSince(previous.timestamp),distance=value.distance(from:previous)
            // A gap does not authorize the next outlier. Keep the last reliable fix for comparison.
            if dt<=0{return}
            if distance/dt>6 && distance>max(8,previous.horizontalAccuracy+value.horizontalAccuracy){
                evidence(value,"jump");markGap("Скачок GPS отклонён");message="Скачок GPS отклонён · ждём устойчивую позицию";positionTime=nil;return
            }
            if dt>15{markGap("Был перерыв в координатах")}
        }
        // Fresh stationary fixes still prove continuity. Sampling distance is
        // measured from the last drawn point so slow movement accumulates.
        last=value
        if let drawn=points.last,SurveyGeometry.distance(drawn,position)<0.7 && !breakNext{evidence(value,"stationary");return}
        if breakNext || segments.isEmpty{segments.append([]);breakNext=false}
        segments[segments.count-1].append(position);points.append(position);gapReason=nil
        evidence(value,"accepted");trackChanged?()
    }
}
