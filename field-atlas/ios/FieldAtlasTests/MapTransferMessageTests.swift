import XCTest
import FieldCore
@testable import FieldAtlas

final class MapTransferMessageTests:XCTestCase {
    func testNetworkFailuresGiveRussianRecoveryActions(){
        XCTAssertTrue(MapTransferMessage.describe(URLError(.timedOut)).contains("не ответил"))
        XCTAssertTrue(MapTransferMessage.describe(URLError(.notConnectedToInternet)).contains("Подключитесь"))
        XCTAssertTrue(MapTransferMessage.describe(URLError(.networkConnectionLost)).contains("прервалась"))
        XCTAssertTrue(MapTransferMessage.describe(URLError(.cancelled)).contains("приостановлена"))
        XCTAssertTrue(MapTransferMessage.describe(URLError(.cannotFindHost)).contains("недоступен"))
    }
    func testIntegrityAndDiskErrorsKeepTheirSpecificExplanation(){
        XCTAssertEqual(MapTransferMessage.describe(MapPackageError.damagedFile),MapPackageError.damagedFile.localizedDescription)
        XCTAssertEqual(MapTransferMessage.describe(MapPackageError.noSpace),MapPackageError.noSpace.localizedDescription)
    }
    func testUnknownFailureDoesNotExposeRawDiagnosticDetails(){
        let error=NSError(domain:"test",code:1,userInfo:[NSLocalizedDescriptionKey:"private diagnostic URL"])
        let text=MapTransferMessage.describe(error)
        XCTAssertFalse(text.contains("private"));XCTAssertTrue(text.contains("остались на устройстве"))
    }
}
