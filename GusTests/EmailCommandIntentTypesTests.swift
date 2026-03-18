import XCTest
@testable import Gus

final class EmailCommandIntentTypesTests: XCTestCase {

    func testBulkActionCase() {
        let intent = EmailCommandIntent.bulkAction(
            emailIDs: ["id1", "id2"],
            action: .moveToFolder(name: "Archive"),
            excludeIDs: []
        )
        if case .bulkAction(let ids, let action, _) = intent {
            XCTAssertEqual(ids, ["id1", "id2"])
            if case .moveToFolder(let name) = action {
                XCTAssertEqual(name, "Archive")
            } else { XCTFail("Expected moveToFolder") }
        } else { XCTFail("Expected bulkAction") }
    }

    func testClarifyCase() {
        let intent = EmailCommandIntent.clarify(
            question: "Keep in inbox or archive?",
            options: ["Keep in inbox", "Archive"]
        )
        if case .clarify(let q, let opts) = intent {
            XCTAssertEqual(opts.count, 2)
            XCTAssertTrue(q.contains("inbox"))
        } else { XCTFail("Expected clarify") }
    }

    func testEmailCommandContextBuilds() {
        let ctx = EmailCommandContext(
            folderName: "Inbox",
            folderEmailCount: 14,
            selectedEmailID: "msg123",
            selectedEmailSender: "Emily Chen",
            selectedEmailSubject: "Company docs",
            visibleEmails: [EmailSummaryItem(id: "msg123", sender: "Emily Chen", subject: "Company docs")],
            recentLedgerEntries: []
        )
        XCTAssertEqual(ctx.folderName, "Inbox")
        XCTAssertEqual(ctx.visibleEmails.count, 1)
    }

    func testEmailRuleSpecBuilds() {
        let spec = EmailRuleSpec(
            fromPattern: "%amazon.com%",
            senderDomain: "amazon.com",
            subjectPattern: "%sign in%",
            actionType: .move,
            targetLabel: "Junk",
            humanDescription: "Amazon sign-in emails → Junk"
        )
        XCTAssertEqual(spec.senderDomain, "amazon.com")
        XCTAssertEqual(spec.targetLabel, "Junk")
    }
}
