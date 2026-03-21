import XCTest
import SwiftData
@testable import Gus

/// M3 (batch 5) tests: post-action focus must advance predictably when triage
/// actions remove the active row from the visible list.
///
/// Covers:
///  - Focus advances to next row when active message is archived/deleted
///  - Focus wraps to previous row when active is the last in the list
///  - Focus clears intentionally when the list becomes empty
///  - Multi-select removal advances focus to the correct surviving row
///  - Selection and displayed detail stay aligned after action
@MainActor
final class EmailListDetailFocusCohesionTests: XCTestCase {

    private var container: ModelContainer!
    private var ctx: ModelContext!
    private var viewModel: EmailInboxViewModel!
    private let accountID = UUID()

    @MainActor
    override func setUp() async throws {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailContact.self,
            EmailFilterRule.self,
            ConfirmationPattern.self,
            EmailAutoRule.self,
            AutoActDigestEntry.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [config])
        ctx = ModelContext(container)
        let syncService = EmailSyncService(modelContext: ctx, oauthService: OAuthService())
        viewModel = EmailInboxViewModel(modelContext: ctx, syncService: syncService)
    }

    private func makeMessage(
        providerID: String = UUID().uuidString,
        subject: String = "",
        isRead: Bool = false
    ) -> EmailMessage {
        let m = EmailMessage(providerMessageID: providerID, accountID: accountID)
        m.subject = subject
        m.isRead = isRead
        ctx.insert(m)
        return m
    }

    // MARK: - advanceFocusAfterRemoval: single removal, middle of list

    func testFocusAdvancesToNextRow_whenMiddleRowRemoved() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg1, msg3]
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "After removing the middle row, focus should advance to the next row (C)")
        XCTAssertEqual(viewModel.selectedMessage?.subject, "C")
    }

    // MARK: - advanceFocusAfterRemoval: removal at end of list

    func testFocusWrapsToLastRow_whenLastRowRemoved() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg3.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs.remove(msg3.id)
        viewModel.advanceFocusAfterRemoval(of: [msg3.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id],
                       "After removing the last row, focus should wrap to the new last row (B)")
        XCTAssertEqual(viewModel.selectedMessage?.subject, "B")
    }

    // MARK: - advanceFocusAfterRemoval: removal at start of list

    func testFocusAdvancesToFirstRow_whenFirstRowRemoved() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg2, msg3]
        viewModel.selectedMessageIDs.remove(msg1.id)
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id],
                       "After removing the first row, focus should advance to the new first row (B)")
        XCTAssertEqual(viewModel.selectedMessage?.subject, "B")
    }

    // MARK: - advanceFocusAfterRemoval: empty list clears active detail

    func testFocusClears_whenListBecomesEmpty() {
        let msg = makeMessage(subject: "Only")
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        let priorList = viewModel.messages
        viewModel.messages = []
        viewModel.selectedMessageIDs.remove(msg.id)
        viewModel.advanceFocusAfterRemoval(of: [msg.id], priorList: priorList)

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "When list is empty after removal, selection must be explicitly cleared")
        XCTAssertNil(viewModel.selectedMessage,
                     "Active detail state must be nil (not stale) when no rows remain")
    }

    // MARK: - advanceFocusAfterRemoval: multi-select removal

    func testFocusAdvances_afterMultiSelectRemoval() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        let msg4 = makeMessage(subject: "D")
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg2.id, msg3.id]

        let priorList = viewModel.messages
        let removedIDs: Set<UUID> = [msg2.id, msg3.id]
        viewModel.messages = [msg1, msg4]
        viewModel.selectedMessageIDs = []
        viewModel.advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "After multi-select removal, exactly one row should be focused")
        let focusedID = viewModel.selectedMessageIDs.first
        XCTAssertTrue(focusedID == msg4.id,
                      "Focus should land on the row that now occupies the position of the first removed row")
    }

    // MARK: - advanceFocusAfterRemoval: multi-select removes tail of list

    func testFocusWraps_afterMultiSelectRemovesTail() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id, msg3.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg1]
        viewModel.selectedMessageIDs = []
        viewModel.advanceFocusAfterRemoval(of: [msg2.id, msg3.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg1.id],
                       "When multi-select removes the tail, focus should wrap to the last surviving row")
    }

    // MARK: - Selection and detail alignment after single action

    func testSelectedMessage_alignsWithDetail_afterRemoval() {
        let msg1 = makeMessage(subject: "First")
        let msg2 = makeMessage(subject: "Second")
        let msg3 = makeMessage(subject: "Third")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        XCTAssertEqual(viewModel.selectedMessage?.id, msg2.id,
                       "Precondition: detail shows the selected message")

        let priorList = viewModel.messages
        viewModel.messages = [msg1, msg3]
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertNotNil(viewModel.selectedMessage,
                        "After removal, detail must not be nil when rows still exist")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == viewModel.selectedMessage?.id }),
                      "The selected message must be present in the current message list (no ghost)")
    }

    // MARK: - No ghost active message after all removed

    func testNoGhostActiveMessage_afterAllRemoved() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        let priorList = viewModel.messages
        viewModel.messages = []
        viewModel.selectedMessageIDs = []
        viewModel.advanceFocusAfterRemoval(of: [msg1.id, msg2.id], priorList: priorList)

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "Selection must be empty when all rows removed")
        XCTAssertNil(viewModel.selectedMessage,
                     "No ghost active message should exist after clearing all rows")
    }
}
