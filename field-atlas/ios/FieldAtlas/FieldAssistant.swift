import SwiftUI
import FieldCore

enum FieldAssistantScope:String,CaseIterable {
    case personal,assignment
    func fields(projectID:String,taskID:String,personalAllowed:Bool)throws->[String:String]{
        switch self{
        case .personal:
            guard personalAllowed else{throw SiteTransferError.message("Личный режим x0 ещё не включён на сайте. Обновите подключение после обновления сервера.")}
            guard UUID(uuidString:projectID) != nil else{throw StaffAccountError.invalidResponse}
            return ["project_id":projectID]
        case .assignment:
            guard !taskID.isEmpty,taskID.count<=180 else{throw SiteTransferError.message("Выберите доступное вам задание.")}
            return ["task_id":taskID]
        }
    }
}

struct FieldAssistantResult: Codable {
    let id: String
    let text: String
    let mode: String
    let verified: Bool
    let notice: String
    let source_sha256: String?
    var original_source_sha256:String? = nil
}

@MainActor final class FieldAssistant: ObservableObject {
    @Published var busy = false
    @Published var message = "Выберите, с чем помочь."
    @Published var result: FieldAssistantResult?
    private var requestID = UUID().uuidString
    private var fingerprint = ""
    private var operation: Task<Void, Never>?
    func cancel() { operation?.cancel() }
    func ask(question: String, context: String, taskID: String, scope:FieldAssistantScope = .assignment, photo: PhotoAttachment?,
             project: FieldProject, store: AppStore, account: WebsiteAccount) {
        guard !busy else { return }
        busy = true; result = nil; message = photo == nil ? "x0 готовит подсказку…" : "x0 читает выбранную надпись…"
        operation = Task {
            defer { busy = false; operation = nil }
            do {
                let token = try account.accountToken()
                var payload: [String: Any] = ["mode": photo == nil ? "advice" : "ocr",
                    "question": question, "context": context, "consent": true]
                for (name,value) in try scope.fields(projectID:project.id,taskID:taskID,personalAllowed:account.context?.permissions?.personalAssistant==true){payload[name]=value}
                if let photo {
                    guard let file = store.assetURL(photo.id) else { throw CocoaError(.fileReadNoSuchFile) }
                    let raw = try Data(contentsOf: file)
                    let prepared=try AssistantImage.prepare(raw,hash:photo.sha256)
                    if prepared.transformed{_ = try store.saveAsset(prepared.data,projectId:project.id,mime:"image/jpeg",extension:"jpg")}
                    payload["image_base64"] = prepared.data.base64EncodedString();payload["source_sha256"] = prepared.sourceHash
                }
                let digest = SiteTransfer.digest(try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
                if digest != fingerprint { requestID = UUID().uuidString; fingerprint = digest }
                payload["id"] = requestID
                var request = URLRequest(url: try StaffIdentityPolicy.nativeURL(relativePath: "atlas/assistant"))
                request.httpMethod = "POST"; request.timeoutInterval = 170
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
                let (body, response) = try await TeamHTTP.session.data(for: request)
                try Task.checkCancellation()
                guard (try? account.accountToken()) == token else { throw StaffAccountError.accountExpired }
                guard let http = response as? HTTPURLResponse, body.count <= 128 * 1024 else { throw StaffAccountError.invalidResponse }
                guard http.statusCode == 200 else {
                    if http.statusCode == 409 { throw SiteTransferError.message("Предыдущий запрос ещё выполняется или прерван. Попробуйте проверить ответ позже; повторная обработка не запускается автоматически.") }
                    if http.statusCode == 404 { throw SiteTransferError.message("Запрос недоступен этой учётной записи. Обновите вход и проверьте выбранный режим работы.") }
                    if http.statusCode == 422 { throw SiteTransferError.message("Сайт не принял вопрос или снимок. Проверьте выбранный режим и размер фото.") }
                    throw StaffAccountError.http(http.statusCode)
                }
                var answer = try JSONDecoder().decode(FieldAssistantResult.self, from: body)
                guard answer.id == requestID, !answer.verified, answer.text.count <= 32000,
                      answer.mode == (photo == nil ? "advice" : "ocr"),
                      answer.source_sha256 == (payload["source_sha256"] as? String) else { throw StaffAccountError.invalidResponse }
                answer.original_source_sha256=photo?.sha256
                _ = try store.saveAsset(store.encoder.encode(answer), projectId: project.id, mime: "application/json", extension: "json")
                result = answer; message = "Ответ сохранён на устройстве."
            } catch is CancellationError { message = "Ожидание остановлено. Сервер мог уже получить запрос." }
            catch { message = error.localizedDescription }
        }
    }
    func newAttempt() { if !busy { requestID = UUID().uuidString; result = nil; message = "Можно отправить новый запрос." } }
}

struct FieldAssistantView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var account: WebsiteAccount
    @Environment(\.dismiss) private var dismiss
    @StateObject private var assistant = FieldAssistant()
    @State private var taskID = ""
    @State private var scope:FieldAssistantScope = .personal
    @State private var question = ""
    @State private var consent = false
    @State private var showAccount = false
    let project: FieldProject
    var context = ""
    var photo: PhotoAttachment? = nil
    var onReading: ((String, String) -> Void)? = nil
    private var personalAvailable:Bool{account.context?.permissions?.personalAssistant==true}
    private var nextStep:(title:String,question:String){
        switch project.type{
        case .cemetery:return ("Как продолжить учёт захоронений?","Объясни следующий шаг работы на кладбище по контексту: граница, пути, метки, карточка захоронения и фотографии.")
        case .interior:return ("Как составить план помещения?","Подскажи следующий шаг съёмки помещения: стены, пол, потолок, двери, окна и проёмы; как проверить размеры и переход между комнатами и этажами?")
        case .exterior:return ("Как снять здание снаружи?","Подскажи следующий шаг съёмки фасада: границы секторов, перекрытие, входы, окна, детали и контроль пропущенных поверхностей.")
        case .land:return ("Как обследовать участок?","Подскажи следующий шаг обследования участка: граница, дороги, тропинки, деревья, строения и фотографии. Учитывай точность GPS и сохранённый контекст.")
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(photo == nil ? "x0 · помощник в поле" : "x0 · чтение надписи", systemImage: "sparkles")
                        .font(.headline)
                    Text(photo == nil ? "Вопрос по съёмке, качеству данных или следующему действию." : "Будет отправлен выбранный снимок или его копия до 6 МБ для чтения. Оригинал остаётся в карточке. Результат нужно сверить с плитой.").font(.footnote)
                    if let photo, let url = store.assetURL(photo.id), let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 200)
                    }
                    if !context.isEmpty { DisclosureGroup("Контекст для x0") { Text(context).font(.caption) } }
                }
                Section("1 · Подключить ответ x0") {
                    Text("Войдите в учётную запись сайта. Для помощи по личному проекту задание не требуется. Передаются только выбранный вопрос, контекст и фотография.").font(.footnote).foregroundStyle(.secondary)
                    Button(account.context?.user.displayName ?? "Войти через сайт") { showAccount = true }
                    if let tasks = account.context?.tasks,!tasks.isEmpty{
                        Picker("Режим помощи",selection:$scope){Text("Мой проект").tag(FieldAssistantScope.personal);Text("Задание").tag(FieldAssistantScope.assignment)}.pickerStyle(.segmented).accessibilityIdentifier("field-assistant-scope")
                    }
                    if scope == .personal{
                        Label(project.title,systemImage:project.type.symbol).font(.subheadline)
                        if account.context != nil && !personalAvailable{Text("Сайт ещё не сообщил о поддержке личного режима x0. Локальное чтение фотографий и сохранение карточек доступны.").font(.footnote).foregroundStyle(Palette.warning);Button("Проверить подключение"){Task{await account.refresh()}}}
                    }else if let tasks = account.context?.tasks {
                        Picker("Задание", selection: $taskID) {
                            Text("Выберите задание").tag("")
                            ForEach(tasks) { Text($0.title).tag($0.id) }
                        }
                    }
                }.disabled(assistant.busy)
                if scope == .assignment{WebsiteWorkLocationSection()}
                Section("2 · Вопрос и выбранные материалы") {
                    TextField("Что нужно проверить?", text: $question, axis: .vertical).lineLimit(3...7)
                    if photo == nil {
                        Button(nextStep.title) { question = nextStep.question }
                        Button("Как доснять пропущенный участок?") { question = "Как доснять пропущенный участок и обеспечить перекрытие с соседним сектором?" }
                        if project.type == .cemetery{
                            Button("Как прочитать стёртую надпись?") { question = "Как безопасно снять плохо читаемую могильную плиту, не повреждая её?" }
                        }else{
                            Button("Как улучшить снимки деталей?") { question = "Как снять мелкие детали и надписи для проекта «\(project.type.title)»: свет, резкость, масштаб и дополнительные ракурсы?" }
                        }
                    }
                    Toggle("Отправить выбранный вопрос и материалы x0", isOn: $consent)
                    Button("Спросить x0") { assistant.ask(question: question, context: context, taskID: taskID, scope:scope, photo: photo, project: project, store: store, account: account) }
                        .disabled(assistant.busy || account.context == nil || !consent || (scope == .personal ? !personalAvailable:taskID.isEmpty) || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || question.count > 4000)
                        .accessibilityIdentifier("field-assistant-send")
                }.disabled(assistant.busy)
                Section {
                    Text(assistant.message).font(.footnote)
                    if assistant.busy { ProgressView("Обработка на сервере"); Button("Прекратить ожидание") { assistant.cancel() } }
                    if let result = assistant.result {
                        Text(result.notice).font(.caption).foregroundStyle(.orange)
                        Text(result.text).textSelection(.enabled)
                        if let source = result.source_sha256, let onReading {
                            Button("Вставить как непроверенное чтение") { onReading(result.text, result.original_source_sha256 ?? source); dismiss() }
                        }
                    } else if !assistant.busy {
                        Button("Подготовить новый запрос") { assistant.newAttempt() }.font(.footnote)
                    }
                }
            }.navigationTitle("Помощник x0").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("К работе") { dismiss() } } }
                .task { if photo != nil { question = "Прочитай видимый текст. Нечитаемые места не дополняй." }; await account.refresh(); if taskID.isEmpty,let tasks=account.context?.tasks,tasks.count==1 {taskID=tasks[0].id} }
                .onChange(of:scope){_,_ in assistant.newAttempt()}
                .onChange(of:taskID){_,_ in assistant.newAttempt()}
                .sheet(isPresented: $showAccount) { WebsiteAccountView() }
        }
    }
}
