import XCTest
@testable import Gus

@MainActor
final class EmailSkillRouterTests: XCTestCase {
    private func makeRouter() -> EmailSkillRouter {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("email-skill-router-tests")
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("email-skills.json")
        return EmailSkillRouter(skillsFileURL: fileURL)
    }

    func testBuiltInUnsubscribeAndJunkResolvesTwoIntents() {
        let router = makeRouter()
        let result = router.routeWithDetails(
            command: "unsubscribe and mark as junk",
            selectedEmailID: "msg-1",
            visibleEmailIDs: ["msg-1", "msg-2"]
        )
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.intents.count, 2)
    }

    func testLearnDedupesExactCommandSkill() {
        let router = makeRouter()
        let intents: [EmailCommandIntent] = [
            .bulkAction(emailIDs: ["m1"], action: .archive, excludeIDs: [])
        ]
        let before = router.skills.count
        router.learn(command: "archive this", intents: intents)
        router.learn(command: "archive this", intents: intents)
        XCTAssertLessThanOrEqual(router.skills.count, before + 1)
    }

    func testLegacyTemplateStillRoutesDeterministically() {
        let router = makeRouter()
        let result = router.routeWithDetails(
            command: "not junk",
            selectedEmailID: "msg-1",
            visibleEmailIDs: ["msg-1"]
        )
        XCTAssertNotNil(result)
        guard case .bulkAction(_, let action, _) = result?.intents.first else {
            XCTFail("Expected a bulk action for not junk")
            return
        }
        if case .moveToFolder(let folderName) = action {
            XCTAssertEqual(folderName, "inbox")
        } else {
            XCTFail("Expected moveToFolder action")
        }
    }
}
