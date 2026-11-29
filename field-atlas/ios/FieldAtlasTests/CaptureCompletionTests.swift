import XCTest
@testable import FieldAtlas

@MainActor final class CaptureCompletionTests:XCTestCase {
    func testMissingFrameworkCallbackTimesOutAndLateResultIsIgnored()async{
        let deadline=CaptureCompletionDeadline(),expired=expectation(description:"Completion cannot wait forever")
        let token=deadline.begin(seconds:0.02){expired.fulfill()}
        await fulfillment(of:[expired],timeout:2)
        XCTAssertFalse(deadline.complete(token))
    }
    func testSuccessfulCallbackCancelsTimeoutAndCannotCompleteTwice()async{
        let deadline=CaptureCompletionDeadline(),expired=expectation(description:"No false timeout after save");expired.isInverted=true
        let token=deadline.begin(seconds:0.02){expired.fulfill()}
        XCTAssertTrue(deadline.complete(token));XCTAssertFalse(deadline.complete(token))
        await fulfillment(of:[expired],timeout:0.08)
    }
    func testPreviousSessionCallbackCannotFinishNewSession()async{
        let deadline=CaptureCompletionDeadline(),old=expectation(description:"Old timeout cancelled");old.isInverted=true
        let previous=deadline.begin(seconds:0.02){old.fulfill()}
        let current=deadline.begin(seconds:1){XCTFail("New request should already be complete")}
        XCTAssertFalse(deadline.complete(previous));XCTAssertTrue(deadline.complete(current))
        await fulfillment(of:[old],timeout:0.08)
    }
}
