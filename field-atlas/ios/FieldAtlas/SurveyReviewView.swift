import SwiftUI
import FieldCore

struct SurveyReviewView:View {
    @EnvironmentObject var store:AppStore
    @EnvironmentObject var maps:MapPackageStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let project:FieldProject
    @State private var draft:Observation
    @State private var analysis:SurveyAnalysis
    @State private var source:TrackSnapshot?
    @State private var history:[Observation]=[]
    @State private var selected:Int?
    @State private var mode="select"
    @State private var notice:String?
    @State private var acknowledged=false
    @State private var showDetails=false
    @State private var showProposal=false
    @State private var proposal:[[Double]]=[]
    @State private var proposalParts:[[[Double]]]=[]
    @State private var fit=UUID()
    @State private var zoom=0
    @State private var problemIndex=0
    @State private var focus:GeoOrigin?
    let onResume:(Observation)->Void
    init(project:FieldProject,record:Observation,onResume:@escaping(Observation)->Void){
        self.project=project;self.onResume=onResume
        _draft=State(initialValue:record);_analysis=State(initialValue:SurveyGeometry.analyze(record.points,closed:record.kind=="boundary"))
    }
    private var closed:Bool{draft.kind=="boundary"}
    private var gapCount:Int{draft.surveyGapCount ?? max(0,draft.segments.filter{!$0.isEmpty}.count-1)}
    private var closingDistance:Double{guard closed,draft.points.count>2 else{return 0};return SurveyGeometry.distance(draft.points[0],draft.points.last!)}
    private var requiresAcknowledgment:Bool{gapCount>0 || (closed && draft.locationMethod=="gps" && closingDistance>12)}
    private var canConfirm:Bool{draft.surveySourceID != nil && analysis.canConfirm && (!requiresAcknowledgment || acknowledged)}
    private var parts:[[[Double]]]{draft.segments.isEmpty ? [draft.points]:draft.segments}
    private func reviewParts(_ points:[[Double]])->[[[Double]]]{
        guard closed,points.count>2,let first=points.first,let last=points.last,first.count==2,last.count==2 else{return [points]}
        return [SurveyGeometry.distance(first,last)>0.001 ? points+[first]:points]
    }
    private var preview:Observation{var value=draft;value.status="draft";value.surveyState="draft";if closed{value.segments=reviewParts(draft.points)};return value}
    private var selectedPoint:[Double]?{guard let selected,draft.points.indices.contains(selected) else{return nil};return draft.points[selected]}
    var body:some View {
        NavigationStack {
            GeometryReader { proxy in
                ZStack(alignment:.topTrailing){
                    if draft.origin != nil {
                        MapLibrePlan(records:[preview],origin:draft.origin,accessibilityID:"survey-editor-map",basemapStyleURL:maps.styleURL,
                            focus:focus,focusZoom:19,track:source?.segments ?? [],zoomRequest:zoom,fitRequest:fit,
                            reviewPoints:draft.points,selectedVertex:selected,problemSegments:analysis.highlightedSegments,
                            placing:true,onPick:pickGeographic,onVertex:{index in if mode=="select"{selectVertex(index)}else{pick(draft.points[index])}},onMapError:{maps.mapFailed(style:$0)})
                    }else{
                        LocalPlan(records:[preview],accessibilityID:"survey-editor-map",track:source?.segments ?? [],centerRequest:fit,reviewPoints:draft.points,selectedVertex:selected,problemSegments:analysis.highlightedSegments,controlsTopInset:12,onPick:pick)
                    }
                    if draft.origin != nil {VStack(spacing:6){
                        mapButton("plus","Приблизить"){zoom+=1}
                        mapButton("minus","Отдалить"){zoom-=1}
                        mapButton("arrow.up.left.and.arrow.down.right","Показать весь обход"){focus=nil;fit=UUID()}
                    }.padding(12)}
                }
                .overlay(alignment:.bottomLeading){if draft.origin != nil{MapAttribution().padding(6)}}
                .safeAreaInset(edge:.bottom,spacing:0){panel.frame(maxHeight:verticalSizeClass == .compact ? proxy.size.height*0.5:proxy.size.height*0.48).background(.regularMaterial)}
            }
            .navigationTitle(draft.title.isEmpty ? "Редактор обхода":draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("К проекту"){dismiss()}.accessibilityIdentifier("survey-close")}
                ToolbarItem(placement:.primaryAction){Menu{
                    Button("Продолжить обход / рисование"){onResume(draft)}.accessibilityIdentifier("survey-resume")
                    Button("Добавить точку в конец"){mode="append";notice="Коснитесь карты, чтобы добавить точку."}
                    Button("Вернуть исходный обход"){restoreSource()}.disabled(source==nil)
                    if let id=draft.surveySourceID,let url=store.assetURL(id){ShareLink(item:url){Label("Сохранить исходник JSON",systemImage:"square.and.arrow.up")}}
                    Button("Сведения и разрывы"){showDetails.toggle()}
                }label:{Image(systemName:"ellipsis.circle").frame(width:44,height:44)}.accessibilityLabel("Инструменты редактора").accessibilityIdentifier("survey-more")}
            }
            .onAppear{
                do{source=try store.surveySource(draft)}catch{notice="Не удалось открыть исходник. Текущая геометрия сохранена."}
                // Backfill an immutable original before editing a pre-0.8 saved line.
                if draft.surveySourceID==nil {protectLegacySource()}
            }
            .sheet(isPresented:$showProposal){proposalView}
        }
    }
    private func mapButton(_ symbol:String,_ label:String,action:@escaping()->Void)->some View{
        Button(action:action){Image(systemName:symbol).frame(width:44,height:44).background(.regularMaterial,in:Circle())}.accessibilityLabel(label)
    }
    private var panel:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:10){
                HStack{Label(draft.status=="complete" ? "Проверено":"Черновик сохранён",systemImage:draft.status=="complete" ? "checkmark.seal":"externaldrive.badge.checkmark").font(.subheadline.weight(.semibold));Spacer();Text("\(draft.points.count) точек").font(.caption).monospacedDigit().accessibilityIdentifier("survey-point-count")}
                if let notice{Text(notice).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("survey-notice")}
                if let problem=analysis.problems.first {
                    Button{showProblem()}label:{Label(problem.title,systemImage:"exclamationmark.triangle").font(.subheadline).frame(maxWidth:.infinity,alignment:.leading)}.accessibilityIdentifier("survey-problem")
                }else if let area=analysis.area{Text(String(format:"Площадь ≈ %.0f м² · точность ограничена исходными измерениями",area)).font(.caption)}
                HStack(spacing:8){
                    editorTool("arrow.uturn.backward","Отменить правку","survey-undo",disabled:history.isEmpty){undo()}
                    editorTool("arrow.up.and.down.and.arrow.left.and.right","Переместить точку","survey-move",disabled:selected==nil){mode="move";notice="Коснитесь нового места выбранной точки."}
                    editorTool("plus.circle","Вставить после точки","survey-insert",disabled:selected==nil && !draft.points.isEmpty){mode=selected==nil ? "append":"insert";notice="Коснитесь карты для новой точки."}
                    editorTool("trash","Удалить выбранную точку","survey-delete",disabled:selected==nil){deleteVertex()}
                    editorTool("wand.and.stars","Убрать мелкое дрожание","survey-simplify",disabled:draft.points.count<4){prepareProposal()}
                }
                HStack{
                    Button{if !draft.points.isEmpty{selectVertex(max(0,(selected ?? 1)-1))}}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.accessibilityLabel("Предыдущая точка").accessibilityIdentifier("survey-previous")
                    Text(selected.map{"Точка \($0+1) · "+(mode=="move" ? "укажите новое место":mode=="insert" ? "вставьте следующую":"выбрана")} ?? (draft.points.isEmpty ? "Коснитесь карты: первая точка":"Коснитесь точки для правки")).font(.caption).frame(maxWidth:.infinity).accessibilityIdentifier("survey-selection")
                    Button{if !draft.points.isEmpty{selectVertex(min(draft.points.count-1,(selected ?? -1)+1))}}label:{Image(systemName:"chevron.right").frame(width:44,height:44)}.accessibilityLabel("Следующая точка").accessibilityIdentifier("survey-next")
                }
                if requiresAcknowledgment{
                    Button{acknowledged.toggle()}label:{
                        Label("Проверены разрывы (\(gapCount))\(closed ? " и замыкание \(Int(closingDistance)) м":"")",systemImage:acknowledged ? "checkmark.square.fill":"square")
                            .font(.subheadline).frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("survey-ack-gaps").accessibilityValue(acknowledged ? "Проверено":"Не проверено")
                }
                if showDetails{
                    Text("Зелёным показан исходный обход; оранжевым — редактируемая линия; красным — пересечения. Исходные точки не удаляются при правках.").font(.caption)
                    Text("Разрывы GPS: \(gapCount). Касание карты перемещает только выбранную точку в режиме перемещения.").font(.caption)
                    if !closed && parts.count>1{Button("Соединить разрывы прямыми"){apply(draft.points,segments:[draft.points]);acknowledged=false;notice="Соединения добавлены. Проверьте прямые отрезки на карте."}.accessibilityIdentifier("survey-connect-gaps")}
                }
                Button{confirm()}label:{Label(closed ? "Подтвердить границу":"Подтвердить линию",systemImage:"checkmark").font(.headline).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).disabled(!canConfirm).accessibilityIdentifier("survey-confirm")
                if !canConfirm{Text("Можно вернуться к проекту и создавать карточки. Этот обход уже сохранён.").font(.caption).foregroundStyle(.secondary)}
            }.padding(14)
        }.accessibilityIdentifier("survey-editor-panel")
    }
    private func editorTool(_ symbol:String,_ label:String,_ id:String,disabled:Bool=false,action:@escaping()->Void)->some View{
        Button(action:action){Image(systemName:symbol).font(.title3).frame(maxWidth:.infinity,minHeight:44).background(Palette.green.opacity(0.08),in:RoundedRectangle(cornerRadius:10))}.disabled(disabled).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private func pickGeographic(_ coordinate:[Double]){
        guard let origin=draft.origin,coordinate.count==2 else{return};pick(Geometry.local(lat:coordinate[0],lon:coordinate[1],origin:origin))
    }
    private func selectVertex(_ index:Int){guard draft.points.indices.contains(index) else{return};selected=index;mode="select";notice=nil}
    private func pick(_ point:[Double]){
        guard point.count==2,point.allSatisfy(\.isFinite) else{return}
        if draft.points.isEmpty || mode=="append"{var next=parts;if next.isEmpty{next=[[]]};next[next.count-1].append(point);apply(next.flatMap{$0},segments:next);selected=draft.points.count-1;mode="append";return}
        guard let selected else{if let i=draft.points.indices.min(by:{SurveyGeometry.distance(draft.points[$0],point)<SurveyGeometry.distance(draft.points[$1],point)}){selectVertex(i)};return}
        if mode=="move" || mode=="insert"{
            var next=parts,offset=0
            for i in next.indices{if selected<offset+next[i].count {if mode=="move"{next[i][selected-offset]=point}else{next[i].insert(point,at:selected-offset+1)};break};offset+=next[i].count}
            apply(next.flatMap{$0},segments:next);mode="select"
        }else if let i=draft.points.indices.min(by:{SurveyGeometry.distance(draft.points[$0],point)<SurveyGeometry.distance(draft.points[$1],point)}){selectVertex(i)}
    }
    private func deleteVertex(){
        guard let selected,draft.points.indices.contains(selected) else{return};var next=parts,offset=0
        for i in next.indices{if selected<offset+next[i].count{next[i].remove(at:selected-offset);break};offset+=next[i].count}
        next.removeAll{$0.isEmpty};apply(next.flatMap{$0},segments:next);self.selected=draft.points.isEmpty ? nil:min(selected,draft.points.count-1)
    }
    private func apply(_ points:[[Double]],segments:[[[Double]]],tolerance:Double?=nil){
        guard draft.surveySourceID != nil else{notice="Сначала нужно сохранить исходник. Освободите место и откройте редактор снова.";return}
        guard points.count<=10000 else{notice="В одной части допускается до 10 000 точек.";return}
        var next=draft;next.points=points;next.segments=segments;next.surveyState="draft";next.status="draft";next.needsReview=true;next.surveyTolerance=tolerance
        do{try store.save(next);history.append(draft);if history.count>40{history.removeFirst()};draft=next;analysis=SurveyGeometry.analyze(points,closed:closed);acknowledged=false;notice=nil}
        catch{notice="Правка не сохранена: \(error.localizedDescription). Предыдущая версия остаётся."}
    }
    private func undo(){guard let previous=history.last else{return};do{try store.save(previous);history.removeLast();draft=previous;analysis=SurveyGeometry.analyze(draft.points,closed:closed);selected=nil;acknowledged=false;notice=nil}catch{notice=error.localizedDescription}}
    private func prepareProposal(){
        proposalParts=closed ? [SurveyGeometry.simplified(draft.points,tolerance:2,closed:true,preserveEndpoint:true)]:parts.map{SurveyGeometry.simplified($0,tolerance:2,closed:false)}
        proposal=proposalParts.flatMap{$0};showProposal=true
    }
    private var proposalView:some View {
        NavigationStack{VStack(spacing:12){
            let proposed=SurveyGeometry.analyze(proposal,closed:closed)
            var record:Observation{var r=preview;r.points=proposal;r.segments=closed ? reviewParts(proposal):proposalParts;return r}
            if let origin=draft.origin{MapLibrePlan(records:[record],origin:origin,accessibilityID:"survey-proposal-map",basemapStyleURL:maps.styleURL,track:[draft.points],problemSegments:proposed.highlightedSegments,onMapError:{maps.mapFailed(style:$0)}).overlay(alignment:.bottomLeading){MapAttribution().padding(6)}}
            else{LocalPlan(records:[record],track:[draft.points],controlsTopInset:12,onPick:{_ in})}
            VStack(alignment:.leading,spacing:10){Text("\(draft.points.count) → \(proposal.count) точек · допуск 2 м").font(.headline);Text("Это предложение для мелкого дрожания. Большие петли и пропуски не исправляются автоматически. Сравните оранжевую линию с исходной зелёной.").font(.subheadline)
                if !proposed.canConfirm{Text("После упрощения ещё нужны правки: \(proposed.problems.first?.title ?? "")").foregroundStyle(.orange).font(.caption)}
                Button("Применить предложение"){apply(proposal,segments:proposalParts,tolerance:2);selected=nil;showProposal=false}.buttonStyle(.borderedProminent).accessibilityIdentifier("survey-apply-simplification")
            }.padding()
        }.navigationTitle("Предпросмотр").navigationBarTitleDisplayMode(.inline).toolbar{Button("Отмена"){showProposal=false}}}
    }
    private func showProblem(){
        let problems=analysis.problems.filter{!$0.edges.isEmpty};guard !problems.isEmpty else{mode="append";return}
        let problem=problems[problemIndex%problems.count];problemIndex+=1
        // Analysis omits exact duplicate vertices and a repeated closing point.
        // Select the matching raw vertex instead of treating a normalized index
        // as an index into the original, still editable measurement.
        if let i=problem.edges.first,analysis.points.indices.contains(i){
            let point=analysis.points[i]
            selected=draft.points.indices.first{draft.points[$0].count==2 && SurveyGeometry.distance(draft.points[$0],point)<=0.001}
            if let coordinate=SurveyGeography.coordinate(point,origin:draft.origin){focus=GeoOrigin(lat:coordinate.latitude,lon:coordinate.longitude)}
        }
        notice=problem.title
    }
    private func restoreSource(){guard let source else{return};apply(source.points,segments:source.segments);selected=nil;mode="select"}
    private func protectLegacySource(){
        do{let saved=TrackSnapshot(kind:draft.kind,points:draft.points,segments:parts,needsReview:draft.needsReview,manual:draft.locationMethod=="manual",origin:draft.origin,id:draft.id)
            let asset=try store.saveAsset(store.encoder.encode(saved),projectId:project.id,mime:"application/json",extension:"json")
            var next=draft;next.surveySourceID=asset.id;next.sourceAssetIDs=Array(Set((next.sourceAssetIDs ?? [])+[asset.id])).sorted();try store.save(next);draft=next;source=saved
        }catch{notice="Не удалось защитить исходник: \(error.localizedDescription)."}
    }
    private func confirm(){
        guard canConfirm else{return};var next=draft
        // Keep line vertices aligned with their segments, including equal
        // coordinates on either side of a pause. A gap is not a duplicate fix.
        if closed{next.points=analysis.points;next.segments=[next.points]}
        next.status="complete";next.surveyState="confirmed";next.needsReview = next.locationMethod=="gps" || next.locationMethod=="manual"
        do{try store.save(next);draft=next;dismiss()}catch{notice="Не удалось подтвердить: \(error.localizedDescription). Черновик сохранён."}
    }
}
