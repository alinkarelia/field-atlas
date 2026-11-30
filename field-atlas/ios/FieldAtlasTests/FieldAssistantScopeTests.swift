import XCTest
@testable import FieldAtlas

final class FieldAssistantScopeTests:XCTestCase {
    func testPersonalProjectDoesNotCarryAnAssignment()throws{
        let id=UUID().uuidString
        let fields=try FieldAssistantScope.personal.fields(projectID:id,taskID:"unrelated-task",personalAllowed:true)
        XCTAssertEqual(fields,["project_id":id]);XCTAssertNil(fields["task_id"])
    }
    func testOldServerDoesNotEnableAnUnsupportedPersonalRequest()throws{
        let old=try JSONDecoder().decode(StaffAccountPermissions.self,from:Data(#"{"location_required":true}"#.utf8))
        XCTAssertNil(old.personalAssistant)
        XCTAssertThrowsError(try FieldAssistantScope.personal.fields(projectID:UUID().uuidString,taskID:"",personalAllowed:old.personalAssistant==true))
        let current=try JSONDecoder().decode(StaffAccountPermissions.self,from:Data(#"{"location_required":true,"personal_assistant":true}"#.utf8))
        XCTAssertEqual(current.personalAssistant,true)
    }
    func testAssignmentRequiresItsOwnIdentifierAndKeepsLegacyPayload()throws{
        XCTAssertThrowsError(try FieldAssistantScope.assignment.fields(projectID:UUID().uuidString,taskID:"",personalAllowed:true))
        let fields=try FieldAssistantScope.assignment.fields(projectID:UUID().uuidString,taskID:"assigned-task",personalAllowed:false)
        XCTAssertEqual(fields,["task_id":"assigned-task"]);XCTAssertNil(fields["project_id"])
    }
    func testPersonalScopeRejectsInvalidLocalProjectIdentity(){
        for id in ["","../../other","not-a-uuid"]{
            XCTAssertThrowsError(try FieldAssistantScope.personal.fields(projectID:id,taskID:"",personalAllowed:true))
        }
    }
}
