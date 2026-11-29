import XCTest
import CoreLocation
import FieldCore
@testable import FieldAtlas

@MainActor final class SurveyRecoveryTests:XCTestCase {
    override func setUp(){super.setUp();setenv("FIELD_ATLAS_TEST_SESSION",UUID().uuidString,1)}
    private func makeStore()->AppStore{setenv("FIELD_ATLAS_TEST_SESSION",UUID().uuidString,1);return AppStore()}
    override func tearDown(){unsetenv("FIELD_ATLAS_TEST_SESSION");super.tearDown()}
    func test263InvalidFixesCanBeSavedAndGraveCreatedWithoutConfirmedBoundary()throws{
        let store=makeStore(),project=FieldProject(title:"Synthetic field case",type:.cemetery);try store.addProject(project)
        let p=SurveyDebugFixtures.points("jitter"),id=UUID().uuidString
        let snapshot=TrackSnapshot(kind:"boundary",points:p,segments:[p],needsReview:true,manual:false,origin:.init(lat:61,lon:36),id:id)
        XCTAssertFalse(SurveyGeometry.analyze(p,closed:true).canConfirm)
        let saved=try store.archiveTrack(snapshot,projectId:project.id,title:"Граница 1")
        XCTAssertEqual(saved.points.count,263);XCTAssertEqual(saved.id,id);XCTAssertEqual(saved.status,"draft");XCTAssertNil(try store.readTrack(project.id))
        let grave=Observation(projectId:project.id,kind:"grave");try store.save(grave)
        let restarted=AppStore();XCTAssertEqual(restarted.records(project.id).count,2)
        let source=try XCTUnwrap(restarted.surveySource(saved));XCTAssertEqual(source.points,p)
        XCTAssertNotNil(saved.surveySourceID);XCTAssertTrue(saved.sourceAssetIDs!.contains(saved.surveySourceID!))
    }
    func testRetryFinalizationDoesNotDuplicateBoundaryOrSource()throws{
        let store=makeStore(),p=FieldProject(title:"Retry",type:.cemetery);try store.addProject(p)
        let s=TrackSnapshot(kind:"boundary",points:[[0,0],[2,0],[0,2]],segments:[[[0,0],[2,0],[0,2]]],needsReview:true,id:UUID().uuidString)
        let first=try store.archiveTrack(s,projectId:p.id,title:"Граница 1")
        let retry=try store.archiveTrack(s,projectId:p.id,title:"Граница 2")
        XCTAssertEqual(first.id,retry.id);XCTAssertEqual(store.records(p.id).count,1);XCTAssertEqual(store.state.assets.count,1)
    }
    func testCorruptRecoveryFileCannotBeOverwrittenButCardsStillSave()throws{
        let store=makeStore(),p=FieldProject(title:"Corrupt temporary",type:.cemetery);try store.addProject(p)
        let original=Data("{truncated original".utf8);try original.write(to:store.trackURL(p.id))
        XCTAssertThrowsError(try store.readTrack(p.id))
        XCTAssertThrowsError(try store.saveTrack(TrackSnapshot(kind:"boundary",points:[],segments:[],needsReview:false),projectId:p.id))
        XCTAssertEqual(try Data(contentsOf:store.trackURL(p.id)),original)
        XCTAssertNoThrow(try store.save(Observation(projectId:p.id,kind:"grave")))
    }
    func testZeroPointWalkCanBeParkedAndRecovered()throws{
        let store=makeStore(),p=FieldProject(title:"No GPS",type:.land);try store.addProject(p)
        let s=TrackSnapshot(kind:"boundary",points:[],segments:[],needsReview:true,id:UUID().uuidString)
        let saved=try store.archiveTrack(s,projectId:p.id,title:"Граница 1")
        XCTAssertEqual(saved.points,[]);XCTAssertEqual(saved.surveyState,"draft");XCTAssertEqual(try AppStore().surveySource(saved)?.points,[])
    }
    func testMalformedNewSnapshotNeverReplacesValidRecovery()throws{
        let store=makeStore(),p=FieldProject(title:"Incoming validation",type:.land);try store.addProject(p)
        let value=TrackSnapshot(kind:"path",points:[[0,0],[1,0]],segments:[[[0,0],[1,0]]],needsReview:false,id:UUID().uuidString)
        try store.saveTrack(value,projectId:p.id)
        var malformed=value;malformed.segments=[]
        XCTAssertThrowsError(try store.saveTrack(malformed,projectId:p.id));XCTAssertEqual(try store.readTrack(p.id),value)
        var different=value;different.id=UUID().uuidString
        XCTAssertThrowsError(try store.saveTrack(different,projectId:p.id));XCTAssertEqual(try store.readTrack(p.id),value)
    }
    func testExplicitRecoveryPreservesExactCorruptBytesAndAllowsNewWalk()throws{
        let store=makeStore(),p=FieldProject(title:"Recovery",type:.land);try store.addProject(p)
        let bytes=Data("{incomplete original GPS track".utf8);try bytes.write(to:store.trackURL(p.id))
        let recovered=try store.preserveUnreadableTrack(p.id)
        XCTAssertEqual(try Data(contentsOf:recovered),bytes);XCTAssertNil(try store.readTrack(p.id))
        try store.saveTrack(TrackSnapshot(kind:"path",points:[],segments:[],needsReview:false),projectId:p.id)
        XCTAssertThrowsError(try store.preserveUnreadableTrack(p.id));XCTAssertEqual(try Data(contentsOf:recovered),bytes)
    }
    func testStaleGPSExpiresAndCannotPlaceCardAtAnOldFix(){
        let r=LocationRecorder(),now=Date();r.receive(fix(0,time:now),now:now)
        XCTAssertNotNil(r.freshPosition);r.refreshAge(now:now.addingTimeInterval(16));XCTAssertNil(r.freshPosition);XCTAssertNil(r.visiblePosition)
    }
    func testLegacySnapshotGetsStableIDBeforeArchival()throws{
        let store=makeStore(),p=FieldProject(title:"Legacy",type:.land);try store.addProject(p)
        let legacy=Data(#"{"kind":"boundary","points":[[0,0],[1,0],[1,1]],"segments":[[[0,0],[1,0],[1,1]]],"needsReview":false}"#.utf8)
        try legacy.write(to:store.trackURL(p.id));let recorder=LocationRecorder();recorder.restore(try XCTUnwrap(store.readTrack(p.id)))
        let id=recorder.trackID;try store.saveTrack(recorder.snapshot(kind:"boundary"),projectId:p.id)
        XCTAssertEqual(try AppStore().readTrack(p.id)?.id,id)
    }
    func testOutOfOrderOldAndFutureFixesDoNotMovePosition(){
        let r=LocationRecorder(),now=Date();r.receive(fix(0,time:now),now:now)
        r.receive(fix(30,time:now.addingTimeInterval(-1)),now:now)
        r.receive(fix(50,time:now.addingTimeInterval(60)),now:now)
        XCTAssertEqual(r.position?[0] ?? -1,0,accuracy:0.01)
    }
    func testPoorSignalDoesNotAuthorizeOutlierAndRecoveryPreservesGap(){
        let r=LocationRecorder(),now=Date();r.begin()
        r.receive(fix(0,time:now),now:now)
        r.receive(fix(1000,time:now.addingTimeInterval(2),accuracy:80),now:now.addingTimeInterval(2))
        r.receive(fix(1000,time:now.addingTimeInterval(3)),now:now.addingTimeInterval(3))
        XCTAssertEqual(r.points.count,1);XCTAssertNil(r.freshPosition)
        r.receive(fix(6,time:now.addingTimeInterval(5)),now:now.addingTimeInterval(5))
        XCTAssertEqual(r.points.count,2);XCTAssertEqual(r.gapCount,1)
        XCTAssertEqual(r.fixes.map(\.result),["accepted","accuracy","jump","accepted"])
    }
    func testLongMissingSignalCreatesGapInsteadOfFabricatedContinuousPath(){
        let r=LocationRecorder(),now=Date();r.begin()
        r.receive(fix(0,time:now),now:now)
        r.receive(fix(20,time:now.addingTimeInterval(30)),now:now.addingTimeInterval(30))
        XCTAssertEqual(r.gapCount,1);XCTAssertTrue(r.needsReview)
    }
    func testStationaryFreshFixesDoNotInventGapAndSlowMovementAccumulates(){
        let r=LocationRecorder(),now=Date();r.begin()
        for second in 0...25{let time=now.addingTimeInterval(Double(second));r.receive(fix(0,time:time),now:time)}
        XCTAssertEqual(r.points.count,1);XCTAssertEqual(r.gapCount,0)
        for step in 1...4{let time=now.addingTimeInterval(Double(25+step));r.receive(fix(Double(step)*0.4,time:time),now:time)}
        XCTAssertEqual(r.points.count,3);XCTAssertEqual(r.gapCount,0)
    }
    func testUndoDoesNotPermitGPSJump(){
        let r=LocationRecorder(),now=Date();r.begin()
        r.receive(fix(0,time:now),now:now)
        let next=now.addingTimeInterval(2);r.receive(fix(2,time:next),now:next);r.undo()
        let jump=now.addingTimeInterval(3);r.receive(fix(1000,time:jump),now:jump)
        XCTAssertEqual(r.points.count,1);XCTAssertEqual(r.fixes.last?.result,"jump")
    }
    private func fix(_ east:Double,time:Date,accuracy:Double=4)->CLLocation{
        CLLocation(coordinate:.init(latitude:61,longitude:36+east/(111320*cos(61 * .pi/180))),altitude:0,horizontalAccuracy:accuracy,verticalAccuracy:10,timestamp:time)
    }
}
