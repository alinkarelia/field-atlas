import Foundation
import FieldCore

enum MapTransferMessage {
    static func describe(_ error:Error)->String {
        if let error=error as? MapPackageError{return error.localizedDescription}
        let ns=error as NSError
        if ns.domain==NSURLErrorDomain {
            switch URLError.Code(rawValue:ns.code) {
            case .timedOut:return "Сайт не ответил вовремя. Повторите позже или откройте файл карты."
            case .notConnectedToInternet:return "Нет связи. Подключитесь к сети или откройте файл карты."
            case .networkConnectionLost:return "Связь прервалась. Повторите загрузку после подключения."
            case .cancelled:return "Загрузка приостановлена. Можно продолжить позже."
            default:return "Сайт карты недоступен. Повторите позже или откройте файл карты."
            }
        }
        return "Не удалось загрузить карту. Сохранённые карты и съёмки остались на устройстве."
    }
}
