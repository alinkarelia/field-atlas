import XCTest
@testable import FieldCore

final class SurveyGeometryTests:XCTestCase {
    func testExactClosingFixAndConsecutiveDuplicatesAreRepresentationNotInvalidity(){
        let p=[[0.0,0],[10,0],[10,0],[10,10],[0,10],[0,0]]
        let result=SurveyGeometry.analyze(p,closed:true)
        XCTAssertTrue(result.canConfirm);XCTAssertEqual(result.points.count,4);XCTAssertEqual(result.area,100)
        XCTAssertEqual(p.count,6,"Validation must not mutate evidence")
    }
    func testCrossingReportsActualEdgesInsteadOfDeletingTheTail(){
        let p=[[0.0,0],[20,20],[0,20],[20,0]]
        let r=SurveyGeometry.analyze(p,closed:true)
        XCTAssertFalse(r.canConfirm);XCTAssertNil(r.area);XCTAssertTrue(r.problems.contains{$0.edges==[0,2]})
        XCTAssertTrue(r.highlightedSegments.contains([p[0],p[1]]));XCTAssertEqual(r.points,p)
    }
    func testSmallAndMalformedTracksAreRecoverableButNotConfirmed(){
        for p in [[],[[0.0,0]],[[0.0,0],[1,1]],[[0.0,0],[1,1],[2,2]],[[0.0,0],[Double.nan,1],[2,0]],[[0.0],[1,1],[2,0]]] {
            XCTAssertFalse(SurveyGeometry.analyze(p,closed:true).canConfirm)
        }
        XCTAssertTrue(SurveyGeometry.analyze([[0.0,0],[10,10]],closed:false).canConfirm)
    }
    func testNonAdjacentTouchAndCollinearOverlapAreDetected(){
        XCTAssertFalse(SurveyGeometry.analyze([[0,0],[20,0],[20,20],[10,0],[0,20]],closed:true).canConfirm)
        XCTAssertFalse(SurveyGeometry.analyze([[0,0],[20,0],[20,20],[5,0],[15,0],[0,20]],closed:true).canConfirm)
    }
    func test263FixJitterProposalKeepsOriginalAndCorrectArea(){
        var raw:[[Double]]=[[0,0],[0.8,0.8],[0,0]]
        for i in 1...65{raw.append([Double(i)*2,0.3*sin(Double(i))])}
        for i in 1...65{raw.append([130+0.3*sin(Double(i)),Double(i)*2])}
        for i in 1...65{raw.append([130-Double(i)*2,130+0.3*sin(Double(i))])}
        for i in 1...64{raw.append([0.3*sin(Double(i)),130-Double(i)*2])}
        raw.append([0,0]);let original=raw
        XCTAssertEqual(raw.count,263);XCTAssertFalse(SurveyGeometry.analyze(raw,closed:true).canConfirm)
        let proposal=SurveyGeometry.simplified(raw,tolerance:2,closed:true),result=SurveyGeometry.analyze(proposal,closed:true)
        XCTAssertTrue(result.canConfirm);XCTAssertEqual(result.area ?? 0,16900,accuracy:100)
        XCTAssertLessThan(proposal.count,12);XCTAssertEqual(raw,original)
    }
    func testSimplificationNeverHidesLargeBowTieOrFillsConcavity(){
        let crossing=[[0.0,0],[50,50],[0,50],[50,0]]
        XCTAssertFalse(SurveyGeometry.analyze(SurveyGeometry.simplified(crossing,tolerance:2,closed:true),closed:true).canConfirm)
        let concave=[[0.0,0],[50,0],[50,50],[30,50],[30,20],[20,20],[20,50],[0,50]]
        let p=SurveyGeometry.simplified(concave,tolerance:2,closed:true)
        XCTAssertEqual(Geometry.area(p),2200);XCTAssertTrue(SurveyGeometry.analyze(p,closed:true).canConfirm)
    }
    func testDraftBoundaryIsAlwaysOpenLineworkUntilConfirmed(){
        var r=Observation(projectId:"p",kind:"boundary");r.points=[[0,0],[1,1],[3,4]];r.segments=[[[0,0],[1,1]],[[3,4]]]
        r.surveyState="draft";XCTAssertFalse(r.isConfirmedBoundary);XCTAssertEqual(r.surveyDisplayParts.count,2)
        r.status="complete";XCTAssertFalse(r.isConfirmedBoundary)
        r.surveyState="confirmed";XCTAssertTrue(r.isConfirmedBoundary);XCTAssertEqual(r.surveyDisplayParts.count,1)
    }
    func testNewOptionalSurveyFieldsDoNotBreakLegacyRecordDecoding()throws{
        let r=Observation(projectId:"p",kind:"boundary"),data=try JSONEncoder().encode(r)
        let restored=try JSONDecoder().decode(Observation.self,from:data)
        XCTAssertNil(restored.surveyState);XCTAssertNil(restored.surveySourceID)
    }
}
