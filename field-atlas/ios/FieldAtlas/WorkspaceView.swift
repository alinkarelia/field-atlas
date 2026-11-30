import SwiftUI
import FieldCore

struct WorkspaceView:View {
    @EnvironmentObject var store:AppStore
    @EnvironmentObject var maps:MapPackageStore
    @EnvironmentObject var missions:FieldMissionRecorder
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let project:FieldProject;let onBack:()->Void
    @StateObject private var location=LocationRecorder()
    @State private var editing:Observation?
    @State private var showTools=false
    @State private var showList=false
    @State private var showScan=false
    @State private var showTransfer=false
    @State private var showArchive=false
    @State private var trackKind:String?
    @State private var marker:SurveyFeature?
    @State private var markerGPS=false
    @State private var showGeo=true
    @StateObject private var territory=TerritoryStore()
    @State private var showTerritory=false
    @State private var showMaps=false
    @State private var showLayers=false
    @State private var mapLayers=FieldMapLayers()
    @State private var showGPS=false
    @State private var mapFocus:GeoOrigin?
    @State private var mapFocusZoom:Double=10
    @State private var mapFocusBounds:[Double]?
    @State private var sitePlace:TerritoryPlace?
    @State private var selectedPlace:TerritoryPlace?
    @State private var geoScale="Карта округа"
    @State private var geoZoom=0
    @State private var geoFit=UUID()
    @State private var notice:String?
    @State private var pendingPoint:Observation?
    @State private var confirmBoundary=false
    @State private var confirmDiscard=false
    @State private var centerRequest=UUID()
    @State private var showScanReview=false
    @State private var showAssistant=false
    @State private var showMissions=false
    @State private var showTrackOptions=false
    @State private var showTrackMenu=false
    @State private var requestedTrack="boundary"
    @State private var recordFilter="all"
    @State private var reviewingSurvey:Observation?
    @State private var recoveryFailed=false
    @State private var hasLoaded=false
    private var records:[Observation]{store.records(project.id)}
    private var objects:[Observation]{records.filter{!["boundary","road","path"].contains($0.kind)}}
    private var busyMap:Bool{trackKind != nil || marker != nil || pendingPoint != nil}
    private var hasBoundary:Bool{records.contains{$0.isConfirmedBoundary}}
    private var draftSurveys:[Observation]{records.filter{$0.isSurvey && $0.status != "complete"}}
    private var compact:Bool{verticalSizeClass == .compact}
    private func trackTitle(_ kind:String)->String{kind=="boundary" ? "Граница":kind=="road" ? "Дорога":"Тропинка"}
    var body:some View {
        ZStack(alignment:.top) {
            if showGeo && project.type.outdoor {MapLibrePlan(records:records.filter{mapLayers.includes($0)},origin:store.state.origins[project.id],catalog:mapLayers.places ? territory.catalog:nil,mapURL:territory.mapURL,basemapStyleURL:maps.styleURL,geographicPosition:location.visiblePosition,accuracy:location.accuracy,focus:mapFocus,focusZoom:mapFocusZoom,focusBounds:mapFocusBounds,track:location.segments,currentPosition:location.freshPosition,centerRequest:centerRequest,zoomRequest:geoZoom,fitRequest:geoFit,selectedPlace:selectedPlace,placing:busyMap,onPick:selectGeographic,onSite:{sitePlace=$0},onRecord:{id in if let record=records.first(where:{$0.id==id}){if record.isSurvey{reviewingSurvey=record}else{editing=record}}},onScale:{if geoScale != $0{geoScale=$0}},onMapError:{maps.mapFailed(style:$0)},onMapCenter:{maps.updateContext($0)}).ignoresSafeArea(edges:.bottom)}
            else{LocalPlan(records:records,track:location.segments,currentPosition:location.freshPosition,centerRequest:centerRequest,onPick:selectPoint).ignoresSafeArea(edges:.bottom)}
            VStack(spacing:8) {
                header
                if !compact{HStack{Spacer();Button{mapFocus=nil;mapFocusBounds=nil;maps.updateContext(location.visiblePosition);location.locate();centerRequest=UUID();if location.canOpenSettings{showGPS=true}}label:{Image(systemName:"location").frame(width:48,height:48).background(.regularMaterial,in:Circle())}.accessibilityLabel("Моё положение").accessibilityIdentifier("map-locate")}.padding(.horizontal,16)}
                if showGeo && project.type.outdoor {geoControls}
                Spacer(minLength:0)
                VStack(spacing:8){
                if showGeo && project.type.outdoor{HStack{MapAttribution();Spacer()}.padding(.horizontal,16)}
                if missions.active{Button("● Записывается: "+(missions.selected?.title ?? "маршрут")){showMissions=true}.font(.footnote).padding(8).background(.regularMaterial,in:Capsule())}
                if let notice {HStack{Text(notice).font(.footnote);Spacer();Button{self.notice=nil}label:{Image(systemName:"xmark").frame(width:36,height:36)}.accessibilityLabel("Убрать уведомление")}.padding(.leading,12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12)).padding(.horizontal)}
                if let kind=trackKind{trackPanel(kind)}
                else if marker != nil || pendingPoint != nil{placementPanel}
                else{nextStepPanel}
                }.frame(maxWidth:compact && busyMap ? 340:.infinity).frame(maxWidth:.infinity,alignment:.trailing)
                dockBar
            }
        }
        .onAppear{loadWorkspace()}
        .task{while !Task.isCancelled{location.refreshAge();try? await Task.sleep(for:.seconds(3))}}
        .onDisappear{saveTrack();location.stop();location.stopLocation()}
        .onChange(of:phase){_,p in if p == .background{saveTrack();if trackKind==nil || location.manual || location.paused{location.stopLocation()}}else if p == .active,project.type.outdoor{location.locate()}}
        .onChange(of:location.positionTime){_,_ in if markerGPS,let p=location.freshPosition{saveMarker(p,gps:true)}}
        .alert("Отменить текущий обход?",isPresented:$confirmDiscard){Button("Удалить незавершённый обход",role:.destructive){do{try store.clearTrack(project.id);location.stop();location.points=[];location.segments=[];trackKind=nil;notice="Незавершённый обход удалён"}catch{notice=error.localizedDescription}};Button("Продолжить",role:.cancel){}}message:{Text("Сохранённые границы, дороги и карточки останутся.")}
        .confirmationDialog("Действия с обходом",isPresented:$showTrackMenu,titleVisibility:.visible){
            Button("Убрать последнюю точку"){location.undo()}.disabled(location.points.isEmpty).accessibilityIdentifier("track-undo")
            Button("Сохранить и свернуть"){_ = prepareWork()}
            Button("Удалить незавершённый обход",role:.destructive){confirmDiscard=true}.accessibilityIdentifier("track-discard")
            Button("К обходу",role:.cancel){}
        }
        .fullScreenCover(item:$editing){record in ObservationWizard(project:project,initial:record,onPick:{value in pendingPoint=value;editing=nil;showGeo=project.type.outdoor;notice=nil})}
        .fullScreenCover(isPresented:$showList){recordsView}
        .fullScreenCover(isPresented:$showScanReview){ScanReviewScreen(project:project)}
        .fullScreenCover(item:$reviewingSurvey){record in SurveyReviewView(project:project,record:record,onResume:{value in reviewingSurvey=nil;resumeSurvey(value)})}
        .sheet(isPresented:$showTransfer){TransferView(project:project)}
        .sheet(isPresented:$showAssistant){FieldAssistantView(project:project,context:"Тип работы: \(project.type.title). Границ: \(records.filter{$0.kind=="boundary"}.count). Захоронений: \(records.filter{$0.kind=="grave"}.count). Карточек: \(objects.count). Секторов: \(store.state.scans.filter{$0.projectId==project.id}.count).")}
        .sheet(isPresented:$showMissions){FieldMissionsView(project:project)}
        .fullScreenCover(isPresented:$showArchive){NavigationStack{ArchiveLinksView(project:project).toolbar{Button("Готово"){showArchive=false}}}}
        .fullScreenCover(isPresented:$showScan){CapturePreparationScreen(project:project)}
        .sheet(isPresented:$showMaps){MapLibraryView(onSelect:{maps.select($0);mapFocus=$0.center;mapFocusBounds=$0.bounds;mapFocusZoom=$0.area>10 ? 6:$0.area>1 ? 9:12;showGeo=true})}
        .sheet(isPresented:$showGPS){GPSStatusView(location:location)}
        .sheet(isPresented:$showLayers){MapLayersView(layers:$mapLayers,records:records)}
        .sheet(isPresented:$showTerritory){TerritoryView(territory:territory,onSelect:{selectedPlace=$0;showGeo=true})}
        .sheet(item:$sitePlace){place in TerritoryPlaceView(place:place,onLocate:{selectedPlace=place;showGeo=true})}
        .sheet(isPresented:$showTools){toolsView}
        .sheet(isPresented:$showTrackOptions){trackOptions}
    }
    @ViewBuilder private var geoControls:some View {
        if compact {
            HStack(spacing:4){
                if !busyMap{Text(geoScale).font(.caption2).lineLimit(1).accessibilityIdentifier("map-scale")}
                Spacer(minLength:4)
                Button{mapFocus=nil;mapFocusBounds=nil;location.locate();centerRequest=UUID()}label:{Image(systemName:"location").frame(width:44,height:44)}.accessibilityLabel("Моё положение").accessibilityIdentifier("map-locate")
                Button{geoZoom+=1}label:{Image(systemName:"plus").frame(width:44,height:44)}.accessibilityLabel("Приблизить").accessibilityIdentifier("map-zoom-in")
                Button{geoZoom-=1}label:{Image(systemName:"minus").frame(width:44,height:44)}.accessibilityLabel("Отдалить").accessibilityIdentifier("map-zoom-out")
                Button{mapFocusBounds=nil;mapFocus=nil;geoFit=UUID()}label:{Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:44,height:44)}.accessibilityLabel("Показать весь план").accessibilityIdentifier("map-fit")
                Button{showLayers=true}label:{Image(systemName:"square.3.layers.3d").frame(width:44,height:44)}.accessibilityLabel("Слои карты").accessibilityIdentifier("workspace-map-layers")
            }.padding(.horizontal,12).background(.regularMaterial,in:Capsule()).frame(maxWidth:300).padding(.horizontal,16).frame(maxWidth:.infinity,alignment:.trailing)
        }else{
        HStack(alignment:.top){
            if !busyMap {VStack(alignment:.leading,spacing:6){
                Button{showMaps=true}label:{HStack(spacing:8){Image(systemName:maps.mode.symbol);VStack(alignment:.leading,spacing:3){Text(maps.activeMapName).font(.caption.weight(.semibold));Text(maps.mode == .overview ? "Нужна подробная карта":maps.mode == .downloaded ? "Готова без сети":"Онлайн-подложка").font(.caption2)}}.padding(10).foregroundStyle(maps.mode == .overview ? Palette.warning:Palette.ink).background(.white,in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).stroke(Palette.line,lineWidth:0.7))}.accessibilityIdentifier("workspace-map-downloads")
                HStack(spacing:6){
                    Button{showTerritory=true}label:{Label("Места",systemImage:"map").font(.caption.weight(.semibold)).padding(.horizontal,12).frame(minHeight:44).background(.white,in:Capsule())}.accessibilityIdentifier("workspace-territory")
                    Button{showGPS=true}label:{Label(location.accuracy.map{String(format:"± %.0f м",$0)} ?? "GPS…",systemImage:"location.circle").font(.caption.weight(.semibold)).padding(.horizontal,10).frame(minHeight:44).background(.white,in:Capsule())}.accessibilityLabel("Состояние GPS: "+location.message).accessibilityIdentifier("workspace-gps-status")
                    Button{showLayers=true}label:{Image(systemName:mapLayers.allVisible ? "square.3.layers.3d":"line.3.horizontal.decrease.circle.fill").frame(width:44,height:44).background(.white,in:Circle())}.accessibilityLabel("Слои карты").accessibilityIdentifier("workspace-map-layers")
                }
            }}
            Spacer()
            VStack(spacing:4){Button{geoZoom+=1}label:{Image(systemName:"plus").frame(width:44,height:44)}.accessibilityLabel("Приблизить").accessibilityIdentifier("map-zoom-in");Button{geoZoom-=1}label:{Image(systemName:"minus").frame(width:44,height:44)}.accessibilityLabel("Отдалить").accessibilityIdentifier("map-zoom-out");Button{mapFocusBounds=nil;mapFocus=nil;geoFit=UUID()}label:{Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:44,height:44)}.accessibilityLabel("Показать весь план").accessibilityIdentifier("map-fit")}.background(.regularMaterial,in:Capsule())
        }.overlay(alignment:.bottomLeading){if !busyMap{Text(geoScale).font(.caption2).padding(6).background(.regularMaterial,in:Capsule()).offset(y:28).allowsHitTesting(false).accessibilityIdentifier("map-scale")}}.padding(.horizontal,16)
        }
    }
    private func selectGeographic(_ coordinate:[Double]){
        guard TerritoryCatalog.validCoordinate(coordinate)else{return}
        if location.origin==nil {
            guard pendingPoint != nil || marker != nil || (trackKind != nil && location.manual) else{return}
            // A legacy local track has no geographic anchor and must stay local.
            guard location.points.isEmpty else{notice="У этого контура нет географической привязки. Продолжите его на локальном плане.";return}
            let origin=GeoOrigin(lat:coordinate[0],lon:coordinate[1])
            do{try store.setOrigin(origin,projectId:project.id);location.origin=origin}catch{notice=error.localizedDescription;return}
        }
        guard let origin=location.origin else{return}
        selectPoint(Geometry.local(lat:coordinate[0],lon:coordinate[1],origin:origin))
    }
    private var header:some View {
        HStack(spacing:6){Button{if prepareWork(){onBack()}}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.accessibilityLabel("К проектам");VStack(alignment:.leading,spacing:3){Text(project.title).font(.headline).foregroundStyle(Palette.ink).lineLimit(1);if !compact{Label(project.type.title,systemImage:project.type.symbol).font(.caption).foregroundStyle(project.type.fieldColor)}};Spacer(minLength:0);Button{if prepareWork(){showAssistant=true}}label:{Text("x0").font(.system(size:20,weight:.bold,design:.rounded)).frame(width:44,height:44).background(Palette.green.opacity(0.08),in:Circle())}.accessibilityLabel("Помощник x0").accessibilityIdentifier("workspace-assistant");Button{if prepareWork(){showTransfer=true}}label:{Image(systemName:"icloud.and.arrow.up").frame(width:44,height:44)}.accessibilityLabel("Передать").accessibilityIdentifier("workspace-transfer")}.padding(6).background(.white,in:RoundedRectangle(cornerRadius:18)).overlay(RoundedRectangle(cornerRadius:18).stroke(Palette.line,lineWidth:0.7)).padding(.horizontal,12).padding(.top,8)
    }
    private var nextStepPanel:some View {
        VStack(alignment:.leading,spacing:10){
            if let draft=draftSurveys.last{Button{reviewingSurvey=draft}label:{Label("\(draft.title) · продолжить / исправить",systemImage:"pencil.and.outline").font(.subheadline).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)}.accessibilityIdentifier("workspace-survey-draft")}
            HStack{Text(project.type == .cemetery ? "Работа на кладбище":"План работы").font(.headline);Spacer();Button("Все действия"){showTools=true}.font(.subheadline).accessibilityIdentifier("workspace-guide")}
            if project.type.outdoor {
                HStack(spacing:6){quick("Граница","point.topleft.down.curvedto.point.bottomright.up","boundary");quick("Дорога","road.lanes","road");quick("Тропинка","figure.walk","path")}
                if project.type == .cemetery && !compact{Text(hasBoundary ? "Граница нанесена. Добавляйте захоронения и метки; снимайте сектора по мере обхода.":"Начните с обхода границы. Захоронения можно добавлять и до завершения карты.").font(.caption).foregroundStyle(.secondary)}
            } else{Text("«Снять» открывает камеру. После обмера комнаты проверьте её план, проёмы и размеры.").font(.subheadline).foregroundStyle(.secondary)}
            HStack{Text("Карточек: \(objects.count)");Spacer();Button("Секторы: \(store.state.scans.filter{$0.projectId==project.id}.count)"){showScanReview=true}.accessibilityIdentifier("workspace-scans")}.font(.caption)
        }.padding(14).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)).padding(.horizontal,12)
    }
    private func quick(_ title:String,_ symbol:String,_ kind:String)->some View {
        Button{openTrack(kind)}label:{VStack(spacing:6){Image(systemName:symbol);Text(title).font(.caption.weight(.semibold))}.frame(maxWidth:.infinity,minHeight:52).background(Palette.green.opacity(0.09),in:RoundedRectangle(cornerRadius:10))}.buttonStyle(.plain).accessibilityIdentifier("workspace-"+kind)
    }
    private var dockBar:some View {
        HStack(spacing:0){dock(project.type == .cemetery ? "Захоронение":"Карточка","plus"){if prepareWork(){createObject()}}.accessibilityLabel("Добавить: "+project.type.objectTitle).accessibilityIdentifier("workspace-add");dock("Метки","mappin.and.ellipse"){if prepareWork(){showTools=true}}.accessibilityIdentifier("workspace-tools");dock("Снять","viewfinder"){if prepareWork(){showScan=true}}.accessibilityIdentifier("workspace-scan");dock("Задания","clock"){if prepareWork(){showMissions=true}}.accessibilityIdentifier("workspace-missions");dock("Список","list.bullet"){if prepareWork(){showList=true}}.accessibilityIdentifier("workspace-objects")}.padding(5).background(.white,in:RoundedRectangle(cornerRadius:20)).overlay(RoundedRectangle(cornerRadius:20).stroke(Palette.line,lineWidth:0.7)).padding(.horizontal,12).padding(.bottom,8)
    }
    private func dock(_ title:String,_ symbol:String,action:@escaping()->Void)->some View {Button(action:action){VStack(spacing:3){Image(systemName:symbol).font(.system(size:20,weight:.medium)).frame(width:38,height:34).foregroundStyle(symbol=="plus" ? .white:Palette.green).background(symbol=="plus" ? Palette.green:Color.clear,in:Capsule());Text(title).font(.system(size:10,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(Palette.ink)}.frame(maxWidth:.infinity,minHeight:56).contentShape(Rectangle())}.buttonStyle(.plain)}
    private func trackPanel(_ kind:String)->some View {
        VStack(alignment:.leading,spacing:8){
            HStack{Image(systemName:location.paused ? "pause.circle.fill":location.manual ? "hand.draw":"record.circle").foregroundStyle(location.paused ? .orange:Palette.green);Text(trackTitle(kind)).font(compact ? .subheadline:.headline).lineLimit(1);if !compact{Text(location.manual ? "по точкам":location.paused ? "пауза":"GPS").font(.caption)};Spacer();Text("\(location.points.count) точек").monospacedDigit().font(.caption).lineLimit(1).accessibilityIdentifier("track-count")}
            if !compact{
                if location.manual{Text("Добавляйте точки касанием. Их можно будет передвинуть в редакторе.").font(.caption)}
                else{Button{showGPS=true}label:{Text(location.message+(location.gapCount>0 ? " · разрывов: \(location.gapCount)":"")).font(.caption).frame(maxWidth:.infinity,alignment:.leading)}.accessibilityIdentifier("track-gps-status")}
            }
            HStack(spacing:8){
                if !location.manual{Button{location.pause()}label:{Image(systemName:location.paused ? "play.fill":"pause.fill").frame(width:44,height:44)}.buttonStyle(.bordered).accessibilityLabel(location.paused ? "Продолжить запись":"Пауза записи").accessibilityIdentifier("track-pause")}
                Button{showTrackMenu=true}label:{Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle())}.buttonStyle(.plain).accessibilityLabel("Действия с обходом").accessibilityIdentifier("track-menu")
                Button{finishTrack()}label:{Text("Сохранить").font(.headline).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).accessibilityIdentifier("track-save")
            }
        }.padding(12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)).padding(.horizontal,12)
    }
    private var placementPanel:some View {
        VStack(alignment:.leading,spacing:10){Text(pendingPoint != nil ? "Место захоронения / объекта":marker?.title ?? "Метка").font(.headline);Text("Коснитесь нужного места на плане. Масштаб можно изменить кнопками + и −.").font(.subheadline)
            HStack{if marker != nil{Button(markerGPS ? "Ожидаем GPS…":"Поставить здесь по GPS"){markerGPS=true;if let p=location.freshPosition{saveMarker(p,gps:true)}else{location.locate()}}.buttonStyle(.borderedProminent).disabled(markerGPS)};Spacer();Button("Отмена"){if let value=pendingPoint{pendingPoint=nil;editing=value};marker=nil;markerGPS=false;location.stop()}}
            if markerGPS{Text(location.message).font(.caption)}
        }.padding(14).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)).padding(.horizontal,12)
    }
    private var toolsView:some View {
        NavigationStack{List{
            if recoveryFailed{Section("Восстановление обхода"){
                Text("Повреждённый временный файл не перезаписан. Можно сохранить его в «Файлы» для восстановления и затем начать другой обход.").font(.footnote)
                ShareLink(item:store.trackURL(project.id)){Label("Сохранить исходный файл",systemImage:"square.and.arrow.up")}
                Button("Сохранить резервную копию и разблокировать обход"){do{_ = try store.preserveUnreadableTrack(project.id);recoveryFailed=false;notice="Исходный файл оставлен в папке Recovery приложения. Можно начать новый обход."}catch{notice=error.localizedDescription}}
            }}
            if project.type.outdoor{Section("1 · Территория и пути"){
                SurveyAction(title:"Обойти границу",detail:"Замкнутый полигон кладбища или участка",symbol:"point.topleft.down.curvedto.point.bottomright.up"){openTrack("boundary")}
                SurveyAction(title:"Записать дорогу",detail:"Пройти по дороге с записью GPS",symbol:"road.lanes"){openTrack("road")}
                SurveyAction(title:"Записать тропинку",detail:"Отдельная линия пешеходного прохода",symbol:"figure.walk"){openTrack("path")}
            }}
            Section(project.type == .cemetery ? "2 · Захоронения":"Карточки"){
                SurveyAction(title:project.type == .cemetery ? "Создать карточку захоронения":"Создать карточку",detail:"Место → фото → надпись и люди → размеры → проверка",symbol:"plus.rectangle.on.rectangle"){afterTools{createObject()}}
            }
            Section("Метки на плане"){
                ForEach(SurveyFeature.allCases.filter{project.type == .cemetery || ![.anomaly,.sector,.plot].contains($0)}){feature in
                    SurveyAction(title:feature.title,detail:feature == .anomaly ? "Наблюдение, требующее проверки":"Указать на плане или по текущему GPS",symbol:feature.symbol){showTools=false;showGeo=project.type.outdoor;marker=feature;notice=nil}.accessibilityIdentifier("marker-"+feature.rawValue)
                }
            }
            Section("Съёмка и помощь"){
                SurveyAction(title:"Снимать LiDAR",detail:"Полный экран камеры, сохранение частями",symbol:"viewfinder"){afterTools{showScan=true}}
                SurveyAction(title:"Помощник x0",detail:"Подсказки по работе; чтение надписи — из её фотографии в карточке",symbol:"sparkles"){afterTools{showAssistant=true}}
                SurveyAction(title:"Полевые задания",detail:"Маршрут пешком или на машине, время и скорость",symbol:"clock"){afterTools{showMissions=true}}
                Button("Снятые сектора и привязка"){afterTools{showScanReview=true}}
                if project.type.outdoor{Button(showGeo ? "Показать рабочий план":"Показать географический обзор"){showGeo.toggle();showTools=false;if showGeo{let local=records.filter{$0.origin==nil && ($0.point != nil || !$0.points.isEmpty)}.count;notice=local>0 ? "Без географической привязки: \(local). Эти объекты остаются на рабочем плане.":nil}}}
            }
        }.navigationTitle(project.type == .cemetery ? "Работа на кладбище":"Действия проекта").navigationBarTitleDisplayMode(.inline).toolbar{Button("К карте"){showTools=false}}}
    }
    private var trackOptions:some View {
        NavigationStack{List{
            Section(trackTitle(requestedTrack)) {Text(requestedTrack=="boundary" ? "Подойдите к границе, начните запись и обойдите территорию по периметру. В конце сохраните: последняя точка соединится с первой.":"Начните у начала пути и пройдите до его конца. Дорога и тропинка сохраняются отдельными линиями внутри проекта.")}
            Section {
                SurveyAction(title:"Начать обход по GPS",detail:"Потребуется разрешение на геолокацию. Погрешность будет показана во время записи.",symbol:"location.fill"){showTrackOptions=false;beginTrack(requestedTrack)}.accessibilityIdentifier("track-start-gps")
                SurveyAction(title:"Нарисовать точками на плане",detail:"Для уточнения схемы вручную. Это приблизительный контур, требующий проверки.",symbol:"hand.draw"){showTrackOptions=false;beginTrack(requestedTrack,manual:true)}.accessibilityIdentifier("track-start-manual")
            }
        }.navigationTitle(trackTitle(requestedTrack)).toolbar{Button("Отмена"){showTrackOptions=false}}}
    }
    private var recordsView:some View {
        NavigationStack{List{
            Picker("Показывать",selection:$recordFilter){Text("Всё").tag("all");Text("Карточки").tag("cards");Text("Пути").tag("tracks")}.pickerStyle(.segmented)
            ForEach(records.filter{recordFilter=="all" || (recordFilter=="tracks") == ["boundary","road","path"].contains($0.kind)}){record in
                if record.isSurvey{Button{showList=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.3){reviewingSurvey=record}}label:{HStack{Image(systemName:record.status=="complete" ? "checkmark.seal":"pencil.and.outline");VStack(alignment:.leading,spacing:5){Text(record.title.isEmpty ? trackTitle(record.kind):record.title).font(.headline);Text("\(record.points.count) точек"+(record.isConfirmedBoundary ? String(format:" · ≈ %.0f м²",Geometry.area(record.points)):"")+" · "+(record.status=="complete" ? "Проверено":"Черновик · можно исправить")).font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"chevron.right")}}.accessibilityIdentifier("survey-record-"+record.id)}
                else{Button{showList=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.3){editing=record}}label:{HStack{Image(systemName:SurveyFeature(rawValue:record.kind)?.symbol ?? "rectangle.stack");VStack(alignment:.leading,spacing:4){Text(record.title.isEmpty ? project.type.objectTitle+" · "+record.id.prefix(6):record.title);Text("\(record.photos.count) фото · "+(record.status=="complete" ? "Собрано":"Черновик")).font(.caption).foregroundStyle(.secondary)}}}}
            }
            if records.isEmpty{Text("Пока нет объектов. Создайте карточку или начните обход на карте.")}
        }.navigationTitle("Объекты проекта").toolbar{ToolbarItem(placement:.confirmationAction){Button("Готово"){showList=false}};if project.type == .cemetery{ToolbarItem(placement:.bottomBar){Button("Связи с архивом"){showList=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.3){showArchive=true}}}}}}
    }
    private func afterTools(_ action:@escaping()->Void){showTools=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.3,execute:action)}
    private func openTrack(_ kind:String){requestedTrack=kind;if showTools{afterTools{showTrackOptions=true}}else{showTrackOptions=true}}
    private func createObject(){var value=Observation(projectId:project.id,kind:project.type.objectKind);value.point=location.freshPosition;value.origin=location.origin;value.locationAccuracy=location.accuracy;value.locationMethod=location.freshPosition == nil ? nil:"gps";value.needsReview=location.accuracy.map{$0>5} ?? true;do{try store.save(value);editing=value}catch{notice=error.localizedDescription}}
    private func selectPoint(_ point:[Double]){
        if trackKind != nil{if location.manual{location.addManual(point)};return}
        if var value=pendingPoint{value.point=point;value.origin=store.state.origins[project.id];value.locationAccuracy=nil;value.locationMethod="manual";value.needsReview=true;do{try store.save(value);editing=value;pendingPoint=nil;notice=nil}catch{notice=error.localizedDescription};return}
        if marker != nil{saveMarker(point,gps:false);return}
        let nearest=objects.filter{$0.point != nil}.min{hypot($0.point![0]-point[0],$0.point![1]-point[1])<hypot($1.point![0]-point[0],$1.point![1]-point[1])}
        if let nearest,let p=nearest.point,hypot(p[0]-point[0],p[1]-point[1])<3{editing=nearest}
    }
    private func saveMarker(_ point:[Double],gps:Bool){guard let marker else{return};var value=Observation(projectId:project.id,kind:marker.rawValue);value.point=point;value.origin=store.state.origins[project.id];value.locationAccuracy=gps ? location.accuracy:nil;value.locationMethod=gps ? "gps":"manual";value.needsReview=true;value.title=marker.title;if marker == .anomaly{value.comments="Наблюдаемое углубление. Наличие захоронения не подтверждено."};do{try store.save(value);self.marker=nil;markerGPS=false;location.stop();editing=value;notice=nil}catch{notice=error.localizedDescription}}
    private func saveTrack(){guard let kind=trackKind,!recoveryFailed else{return};do{try store.saveTrack(location.snapshot(kind:kind),projectId:project.id)}catch{notice="Не удалось записать обход на диск: \(error.localizedDescription). Точки пока остаются в памяти.";location.paused=true}}
    private func beginTrack(_ kind:String,manual:Bool=false){
        do{
            if let saved=try store.readTrack(project.id){trackKind=saved.kind;location.restore(saved);notice="Обход восстановлен. Можно сохранить черновик или продолжить.";return}
            recoveryFailed=false;trackKind=kind;notice=nil;location.begin(manual:manual);saveTrack()
        }catch{recoveryFailed=true;notice="Временный обход не читается. Исходный файл сохранён. Карточки доступны; новый обход не затрёт старый."}
    }
    @discardableResult private func prepareWork()->Bool{
        if trackKind != nil,parkTrack()==nil{return false}
        pendingPoint=nil;marker=nil;markerGPS=false;return true
    }
    private func parkTrack()->Observation?{
        guard let kind=trackKind else{return nil}
        location.pauseForWork()
        do{
            let record=try store.archiveTrack(location.snapshot(kind:kind),projectId:project.id,title:trackTitle(kind)+" \(records.filter{$0.kind==kind}.count+1)")
            location.stop();location.points=[];location.segments=[];trackKind=nil
            notice="Обход сохранён черновиком. Его можно исправить через «Список».";return record
        }catch{notice="Не удалось сохранить обход: \(error.localizedDescription). Не закрывайте приложение; точки остаются на экране.";return nil}
    }
    private func finishTrack(){if let record=parkTrack(){notice=nil;reviewingSurvey=record}}
    private func resumeSurvey(_ record:Observation){
        guard trackKind==nil else{return}
        let saved=TrackSnapshot(kind:record.kind,points:record.points,segments:record.segments.isEmpty ? [record.points]:record.segments,needsReview:true,manual:record.locationMethod=="manual",origin:record.origin,id:record.id)
        do{try store.saveTrack(saved,projectId:project.id);trackKind=record.kind;location.origin=record.origin;location.restore(saved);showGeo=record.origin != nil;notice=location.manual ? "Продолжайте добавлять точки на карту":"Продолжение на паузе. Нажмите ▶ у начала следующего участка."}
        catch{notice="Не удалось продолжить обход: \(error.localizedDescription)"}
    }
    private func loadWorkspace(){
        if !hasLoaded{
            hasLoaded=true;maps.load(root:store.root);territory.load(root:store.root);location.origin=store.state.origins[project.id]
            do{if let saved=try store.readTrack(project.id){trackKind=saved.kind;location.restore(saved);if saved.origin==nil && location.origin==nil && !saved.points.isEmpty{showGeo=false}}}
            catch{recoveryFailed=true;notice="Не удалось открыть временный обход. Его файл сохранён; карточки и остальные материалы доступны."}
            location.trackChanged={saveTrack()};location.originChanged={origin in do{try store.setOrigin(origin,projectId:project.id)}catch{notice=error.localizedDescription}}
            #if DEBUG
            installSurveyFixtureIfRequested()
            #endif
        }
        if trackKind != nil{location.recording=true}
        if project.type.outdoor{location.locate();maps.updateContext(location.visiblePosition ?? location.origin)}
    }
    #if DEBUG
    private func installSurveyFixtureIfRequested(){
        guard ProcessInfo.processInfo.environment["FIELD_ATLAS_TEST_SESSION"] != nil,
              let name=ProcessInfo.processInfo.environment["FIELD_ATLAS_TEST_TRACK"],!FileManager.default.fileExists(atPath:store.root.appendingPathComponent("survey-fixture-installed").path) else{return}
        let p=SurveyDebugFixtures.points(name)
        let origin=GeoOrigin(lat:61.0,lon:36.0)
        let split=name=="gaps" ? [Array(p.prefix(2)),Array(p.dropFirst(2))]:[p]
        let saved=TrackSnapshot(kind:name=="gaps" ? "road":"boundary",points:p,segments:split,needsReview:true,manual:false,origin:origin,id:UUID().uuidString)
        do{try store.setOrigin(origin,projectId:project.id);try store.saveTrack(saved,projectId:project.id);try Data("synthetic".utf8).write(to:store.root.appendingPathComponent("survey-fixture-installed"));trackKind=saved.kind;location.restore(saved);notice="Учебный GPS-трек для проверки · не полевые данные"}catch{notice=error.localizedDescription}
    }
    #endif
}
