import SwiftUI
import FieldCore

enum Palette {
    static let green=Color(red:0.04,green:0.36,blue:0.29)
    static let paper=Color(red:0.97,green:0.97,blue:0.94)
    static let ink=Color(red:0.08,green:0.17,blue:0.18)
    static let blue=Color(red:0.08,green:0.35,blue:0.62)
    static let warning=Color(red:0.58,green:0.29,blue:0.03)
    static let line=Color(red:0.84,green:0.88,blue:0.86)
}
@main struct FieldAtlasApp:App {
    @StateObject private var store=AppStore()
    @StateObject private var maps=MapPackageStore()
    @StateObject private var sync=SyncClient()
    @StateObject private var account=WebsiteAccount()
    @StateObject private var siteTransfer=SiteTransfer()
    @StateObject private var personalTransfer=PersonalFieldTransfer()
    @StateObject private var workLocation=WebsiteWorkLocation()
    @StateObject private var missions=FieldMissionRecorder()
    @Environment(\.scenePhase) private var phase
    var body:some Scene{WindowGroup{launchContent.environmentObject(store).environmentObject(sync).environmentObject(account).environmentObject(siteTransfer).environmentObject(personalTransfer).environmentObject(workLocation).environmentObject(missions).environmentObject(maps).tint(Palette.green).preferredColorScheme(.light)
        .onAppear{missions.configure(store);maps.load(root:store.root)}
        .onChange(of:phase){_,value in if value == .background{workLocation.stop(reason:"background");siteTransfer.cancel();personalTransfer.cancel()}}
        .onChange(of:account.hasSavedLogin){_,value in if !value{workLocation.stop(reason:"logout");siteTransfer.cancel();personalTransfer.cancel()}}
    }}
    @ViewBuilder private var launchContent:some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FIELD_ATLAS_UI_HARNESS"] == "camera",ProcessInfo.processInfo.environment["FIELD_ATLAS_TEST_SESSION"] != nil{CaptureLayoutHarness()}else{ProjectHome()}
        #else
        ProjectHome()
        #endif
    }
}
struct ProjectHome:View {
    @EnvironmentObject var store:AppStore
    @EnvironmentObject var maps:MapPackageStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var selected:FieldProject?
    @State private var creating:ProjectKind?
    @State private var title=""
    @State private var showTransfer=false
    @State private var showAccount=false
    @State private var showMaps=false
    @State private var query=""
    @State private var filter:ProjectKind?
    private var projects:[FieldProject]{store.state.projects.filter{(filter==nil || $0.type==filter) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))}.sorted{$0.createdAt>$1.createdAt}}
    var body:some View {
        Group{
            if let selected{WorkspaceView(project:selected,onBack:{self.selected=nil})}
            else{
                NavigationStack{
                    ScrollView{
                        VStack(alignment:.leading,spacing:22){
                            Button{showMaps=true}label:{
                                HStack(spacing:14){Image(systemName:"map.fill").font(.system(size:26)).frame(width:52,height:52).background(.white.opacity(0.15),in:RoundedRectangle(cornerRadius:15))
                                    VStack(alignment:.leading,spacing:5){Text("Карта для работы").font(.title3.weight(.semibold));Text("Онлайн · регионы без сети · открыть файл").font(.caption)};Spacer(minLength:0);Image(systemName:"chevron.right")
                                }.foregroundStyle(.white).padding(18).frame(maxWidth:.infinity,alignment:.leading).background(Palette.green,in:RoundedRectangle(cornerRadius:20))
                            }.buttonStyle(.plain).accessibilityIdentifier("home-maps")
                            VStack(alignment:.leading,spacing:12){
                                Text("Что будем исследовать?").font(.title2.weight(.bold)).foregroundStyle(Palette.ink)
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12,alignment:.top),count:textSize.isAccessibilitySize ? 1:sizeClass == .regular ? 4:2),spacing:12){ForEach(ProjectKind.allCases){kind in
                                    Button{title="";creating=kind}label:{
                                        VStack(alignment:.leading,spacing:12){
                                            HStack{Image(systemName:kind.symbol).font(.title3).foregroundStyle(kind.fieldColor).frame(width:40,height:40).background(kind.fieldColor.opacity(0.10),in:Circle());Spacer();Image(systemName:"plus").font(.caption.weight(.bold)).foregroundStyle(kind.fieldColor)}
                                            Text(kind.title).font(.headline).foregroundStyle(Palette.ink).lineLimit(2,reservesSpace:true).frame(maxWidth:.infinity,alignment:.leading)
                                            Text(kind.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2,reservesSpace:true).frame(maxWidth:.infinity,alignment:.leading)
                                        }.frame(maxWidth:.infinity,minHeight:120,alignment:.topLeading).padding(16).background(.white,in:RoundedRectangle(cornerRadius:18)).overlay(alignment:.bottom){kind.fieldColor.frame(height:3).padding(.horizontal,18)}.clipShape(RoundedRectangle(cornerRadius:18)).overlay(RoundedRectangle(cornerRadius:18).stroke(Palette.line,lineWidth:0.7))
                                    }.buttonStyle(.plain).accessibilityIdentifier("project-kind-"+kind.rawValue)
                                }}
                                Label("Можно работать самостоятельно, без задания и входа",systemImage:"externaldrive.badge.checkmark").font(.caption).foregroundStyle(.secondary)
                            }
                            VStack(alignment:.leading,spacing:12){
                                HStack{Text("Мои проекты").font(.title2.weight(.bold));Spacer();Text("\(store.state.projects.count)").font(.headline.monospacedDigit()).foregroundStyle(Palette.green)}
                                if !store.state.projects.isEmpty{
                                    HStack{Image(systemName:"magnifyingglass").foregroundStyle(.secondary);TextField("Найти проект",text:$query).accessibilityIdentifier("home-project-search");if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("Очистить поиск")}}
                                        .padding(12).background(.white,in:RoundedRectangle(cornerRadius:12))
                                    ViewThatFits(in:.horizontal){
                                        HStack(spacing:8){projectFilter(nil);ForEach(ProjectKind.allCases){projectFilter($0)}}.fixedSize(horizontal:true,vertical:false)
                                        Menu{
                                            projectFilterOption(nil)
                                            ForEach(ProjectKind.allCases){projectFilterOption($0)}
                                        }label:{
                                            HStack{Label(filter?.title ?? "Все проекты",systemImage:"line.3.horizontal.decrease.circle");Spacer();Image(systemName:"chevron.down")}
                                                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.green)
                                                .padding(.horizontal,14).frame(minHeight:44).background(.white,in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                                        }.accessibilityIdentifier("home-filter-menu").accessibilityLabel("Тип проектов").accessibilityValue(filter?.title ?? "Все проекты")
                                    }
                                }
                                if store.state.projects.isEmpty{Text("Выберите вид работы выше. Сначала создаётся проект, затем в него добавляются обходы, карточки и съёмки.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical,8)}
                                else if projects.isEmpty{ContentUnavailableView.search(text:query)}
                                ForEach(projects){project in projectRow(project)}
                            }
                        }.padding(20).frame(maxWidth:900)
                    }.accessibilityIdentifier("home-scroll").scrollDismissesKeyboard(.interactively).background(Palette.paper).navigationTitle("Полевой атлас").navigationBarTitleDisplayMode(.inline)
                    .toolbar{
                        ToolbarItem(placement:.topBarLeading){Button{showAccount=true}label:{Image(systemName:"person.crop.circle")}.accessibilityLabel("Учётная запись сайта").accessibilityIdentifier("website-account")}
                        ToolbarItem(placement:.topBarTrailing){Button{showTransfer=true}label:{Image(systemName:"icloud.and.arrow.up")}.accessibilityLabel("Передача материалов")}
                    }
                }
            }
        }
        .sheet(item:$creating){kind in NavigationStack{Form{Section(kind.title){TextField("Название проекта",text:$title).accessibilityIdentifier("project-title");Text(kind.subtitle).foregroundStyle(.secondary)};Section{Text("Материалы этого проекта будут храниться отдельно.").font(.footnote)}}.navigationTitle("Новый проект").toolbar{ToolbarItem(placement:.cancellationAction){Button("Отмена"){creating=nil}};ToolbarItem(placement:.confirmationAction){Button("Создать"){do{let p=FieldProject(title:title.trimmingCharacters(in:.whitespacesAndNewlines),type:kind);try store.addProject(p);selected=p;creating=nil}catch{store.error=error.localizedDescription}}.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).accessibilityIdentifier("project-create")}}}}
        .sheet(isPresented:$showTransfer){TransferView(project:nil)}
        .sheet(isPresented:$showAccount){WebsiteAccountView()}
        .fullScreenCover(isPresented:$showMaps){MapLibraryView()}
        .alert("Не удалось выполнить операцию",isPresented:Binding(get:{store.error != nil},set:{if !$0{store.error=nil}})){Button("Понятно"){store.error=nil}}message:{Text(store.error ?? "")}
    }
    private func projectFilter(_ kind:ProjectKind?)->some View {
        Button{filter=kind}label:{Text(kind?.title ?? "Все").font(.caption.weight(.semibold)).padding(.horizontal,13).frame(minHeight:44).foregroundStyle(filter==kind ? .white:Palette.ink).background(filter==kind ? Palette.green:.white,in:Capsule()).overlay(Capsule().stroke(Palette.line,lineWidth:filter==kind ? 0:1))}.buttonStyle(.plain).accessibilityIdentifier("home-filter-"+(kind?.rawValue ?? "all")).accessibilityValue(filter==kind ? "Выбран":"Не выбран")
    }
    private func projectFilterOption(_ kind:ProjectKind?)->some View {
        Button{filter=kind}label:{Label(kind?.title ?? "Все проекты",systemImage:filter==kind ? "checkmark":kind?.symbol ?? "square.grid.2x2")}.accessibilityIdentifier("home-filter-option-"+(kind?.rawValue ?? "all"))
    }
    private func projectRow(_ project:FieldProject)->some View {
        let records=store.records(project.id)
        let scans=store.state.scans.filter{$0.projectId==project.id}.count
        return Button{selected=project}label:{
            HStack(spacing:13){Image(systemName:project.type.symbol).font(.title3).foregroundStyle(project.type.fieldColor).frame(width:44,height:44).background(project.type.fieldColor.opacity(0.1),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:5){Text(project.title).font(.headline).foregroundStyle(Palette.ink);Text("\(records.count) записей · \(scans) секторов").font(.caption).foregroundStyle(.secondary)}
                Spacer(minLength:4);Image(systemName:"chevron.right").font(.caption.weight(.bold)).foregroundStyle(Palette.green)
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(.white,in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(Palette.line,lineWidth:0.7))
        }.buttonStyle(.plain).accessibilityIdentifier("home-project-"+project.id)
    }
}

extension ProjectKind {
    var fieldColor:Color{switch self{case .interior:return Palette.blue;case .exterior:return Palette.warning;case .land:return Color(red:0.3,green:0.4,blue:0.12);case .cemetery:return Palette.green}}
}

struct TransferView:View {
    @EnvironmentObject var store:AppStore
    @EnvironmentObject var sync:SyncClient
    @Environment(\.dismiss) var dismiss
    @AppStorage("serverURL") private var serverURL=""
    @State private var showAccount=false
    let project:FieldProject?
    var body:some View{
        NavigationStack{Form{
            Section("Семейный архив"){Button("Учётная запись сайта"){showAccount=true}}
            WebsiteWorkLocationSection()
            PersonalFieldTransferSection(project:project)
            SiteTransferSection(project:project)
            #if DEBUG
            Section("Локальная песочница · дополнительно"){TextField("https://…",text:$serverURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL);Text("Для разработки и испытаний собственного сервера. Передача на сайт находится выше и не требует ввода адреса.").font(.footnote)}
            Section("На устройстве"){LabeledContent("Изменений карточек",value:String(store.state.outbox.count));LabeledContent("Файлов к отправке",value:String(store.state.assets.filter{!$0.uploaded}.count));Text(sync.message).font(.footnote);if sync.busy{ProgressView(value:sync.progress)}}
            Section{Button("Передать в песочницу"){Task{await sync.synchronize(store)}}.disabled(sync.busy||serverURL.isEmpty);if let project{Button("Собрать фрагменты в песочнице"){Task{await sync.assemble(project:project,store:store)}}.disabled(sync.busy||serverURL.isEmpty)}}
            if let job=sync.assemblyJob,["queued","running","cancelling"].contains(job.state),job.projectId==project?.id{Section{Button("Остановить сборку"){Task{await sync.cancelAssembly()}}.disabled(job.state=="cancelling")}}
            if let a=sync.assembly,a.projectId==project?.id{Section("Результат сборки"){LabeledContent("Совмещено",value:String(a.registered.count));ForEach(a.pending,id:\.id){item in Text(item.reason).foregroundStyle(.orange)}}}
            if store.state.outbox.contains(where:{$0.state=="conflict"}){Section("Требуют проверки"){ForEach(store.state.outbox.filter{$0.state=="conflict"}){m in VStack(alignment:.leading){Text(m.record.title);Text(m.error ?? "Конфликт версии").font(.caption).foregroundStyle(.secondary)}}}}
            #endif
            Section{Text("Если связь пропала, повторно нажмите передачу нужного проекта. Исходные файлы остаются на устройстве и доступны в приложении «Файлы».").font(.footnote)}
        }.navigationTitle("Передача").task{
            #if DEBUG
            if let project{await sync.resumeAssembly(project:project)}
            #endif
        }.toolbar{ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}}.sheet(isPresented:$showAccount){WebsiteAccountView()}}
    }
}
