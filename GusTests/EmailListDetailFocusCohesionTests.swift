import XCTest
import SwiftData
@testable import Gus

/// M3 (batch 5) tests: post-action focus must advance predictably when triage
/// actions remove the active row from the visible list.
///
/// Covers (M3a):
///  - Focus advances to next row when active message is archived/deleted
///  - Focus wraps to previous row when active is the last in the list
///  - Focus clears intentionally when the list becomes empty
///  - Multi-select removal advances focus to the correct surviving row
///  - Selection and displayed detail stay aligned after action
///
/// Covers (M3b — deterministic post-triage focus):
///  - Auto-read on focus advance uses refreshList: false (no cascade)
///  - Multi-select triage removal leaves stable active/detail state
///  - Empty-list outcome clears active/detail/selection completely
///  - Selected vs active state consistent immediately after action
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

    // MARK: - M3b: consecutive removals maintain deterministic focus chain

    func testConsecutiveRemovals_focusChainIsDeterministic() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        let msg4 = makeMessage(subject: "D")
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg1.id]

        // Remove first → focus should advance to B
        var priorList = viewModel.messages
        viewModel.messages = [msg2, msg3, msg4]
        viewModel.selectedMessageIDs.remove(msg1.id)
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id],
                       "First removal: focus must land on B")

        // Remove B → focus should advance to C
        priorList = viewModel.messages
        viewModel.messages = [msg3, msg4]
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "Second removal: focus must land on C")

        // Remove C → focus should advance to D
        priorList = viewModel.messages
        viewModel.messages = [msg4]
        viewModel.selectedMessageIDs.remove(msg3.id)
        viewModel.advanceFocusAfterRemoval(of: [msg3.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg4.id],
                       "Third removal: focus must land on D (last remaining)")
        XCTAssertNotNil(viewModel.selectedMessage,
                        "M3b: active/detail must be non-nil when rows remain")
    }

    // MARK: - M3b: optimistic removal pattern (delete-style)

    func testOptimisticRemoval_advancesFocus_singleDelete() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorList = viewModel.messages
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.messages.removeAll { $0.id == msg2.id }
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "M3b: optimistic removal must advance focus to next row")
        XCTAssertEqual(viewModel.selectedMessage?.id, msg3.id,
                       "M3b: active/detail must point to the focused row")
        XCTAssertFalse(viewModel.selectedMessageIDs.contains(msg2.id),
                       "M3b: removed message must not remain in selection")
    }

    // MARK: - M3b: optimistic multi-select removal (bulk delete-style)

    func testOptimisticRemoval_advancesFocus_multiDelete() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        let msg4 = makeMessage(subject: "D")
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg2.id, msg3.id]

        let priorList = viewModel.messages
        let removedIDs: Set<UUID> = [msg2.id, msg3.id]
        for id in removedIDs { viewModel.selectedMessageIDs.remove(id) }
        viewModel.messages.removeAll { removedIDs.contains($0.id) }
        viewModel.advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "M3b: exactly one row must be focused after multi-delete")
        XCTAssertTrue(viewModel.selectedMessageIDs.contains(msg4.id),
                      "M3b: focus should land on row D (position of first removed)")
        XCTAssertNotNil(viewModel.selectedMessage,
                        "M3b: active/detail must be non-nil when rows remain")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == viewModel.selectedMessage?.id }),
                      "M3b: active message must be present in the visible list")
    }

    // MARK: - M3b: optimistic removal empties list

    func testOptimisticRemoval_clearsState_whenListBecomesEmpty() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        let priorList = viewModel.messages
        let removedIDs: Set<UUID> = [msg1.id, msg2.id]
        for id in removedIDs { viewModel.selectedMessageIDs.remove(id) }
        viewModel.messages.removeAll { removedIDs.contains($0.id) }
        viewModel.advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "M3b: selection must be empty when list becomes empty")
        XCTAssertNil(viewModel.selectedMessage,
                     "M3b: active/detail must be nil (no ghost state) when list is empty")
    }

    // MARK: - M3b: auto-read on focus advance does not cascade-remove the row

    func testFocusAdvance_autoReadNoCascade_rowStaysInList() {
        let msg1 = makeMessage(subject: "Removed", isRead: false)
        let msg2 = makeMessage(subject: "Next", isRead: false)
        let msg3 = makeMessage(subject: "After", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id]

        XCTAssertFalse(msg2.isRead, "Precondition: next message is unread")

        let priorList = viewModel.messages
        viewModel.messages = [msg2, msg3]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id],
                       "Focus must advance to msg2")
        XCTAssertTrue(msg2.isRead,
                      "M3b: auto-read must mark the focused message as read")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == msg2.id }),
                      "M3b: auto-read must NOT cascade-remove the row from the list")
        XCTAssertEqual(viewModel.messages.count, 2,
                       "M3b: list count must not shrink from auto-read cascade")
    }

    func testFocusAdvance_autoReadNoCascade_multipleUnreadSurvive() {
        let msg1 = makeMessage(subject: "Removed")
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        let msg4 = makeMessage(subject: "D", isRead: false)
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg2, msg3, msg4]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id],
                       "Focus must advance to msg2")
        XCTAssertTrue(msg2.isRead,
                      "Auto-read applies to newly focused message")
        XCTAssertEqual(viewModel.messages.count, 3,
                       "M3b: remaining unread messages must survive (no cascade)")
        XCTAssertFalse(msg3.isRead, "Non-focused unread message must stay unread")
        XCTAssertFalse(msg4.isRead, "Non-focused unread message must stay unread")
    }

    // MARK: - M3b: selected vs active consistent immediately after triage

    func testSelectedAndActive_consistent_afterSingleTriageRemoval() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg1, msg3]
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        let selectedIDs = viewModel.selectedMessageIDs
        let activeMessage = viewModel.selectedMessage

        XCTAssertEqual(selectedIDs.count, 1, "Exactly one message selected")
        XCTAssertNotNil(activeMessage, "Active message must exist")
        XCTAssertEqual(selectedIDs.first, activeMessage?.id,
                       "M3b: selectedMessageIDs and selectedMessage must agree")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == activeMessage?.id }),
                      "M3b: active message must be in the visible list")
    }

    func testSelectedAndActive_consistent_afterMultiSelectTriageRemoval() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C", isRead: false)
        let msg4 = makeMessage(subject: "D", isRead: false)
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg3, msg4]
        viewModel.selectedMessageIDs = []
        viewModel.advanceFocusAfterRemoval(of: [msg1.id, msg2.id], priorList: priorList)

        let selectedIDs = viewModel.selectedMessageIDs
        let activeMessage = viewModel.selectedMessage

        XCTAssertEqual(selectedIDs.count, 1,
                       "M3b: exactly one message must be focused after multi-select removal")
        XCTAssertNotNil(activeMessage,
                        "M3b: detail pane must show a message when rows exist")
        XCTAssertEqual(selectedIDs.first, activeMessage?.id,
                       "M3b: selection set and active message must be in sync")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == activeMessage?.id }),
                      "M3b: active message must be present in the visible list")
    }

    // MARK: - Slice 2: preserveReadingContinuity after command mutations

    func testPreserveReadingContinuity_advancesFocus_whenActedOnRowDisappears() {
        let msg1 = makeMessage(providerID: "prov-1", subject: "A")
        let msg2 = makeMessage(providerID: "prov-2", subject: "B")
        let msg3 = makeMessage(providerID: "prov-3", subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorMessages = viewModel.messages

        viewModel.messages = [msg1, msg3]

        viewModel.preserveReadingContinuity(
            affectedProviderMessageIDs: ["prov-2"],
            priorMessages: priorMessages
        )

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "Exactly one row should be focused after continuity")
        XCTAssertTrue(viewModel.selectedMessageIDs.contains(msg3.id),
                      "Focus should advance to the next row (C)")
        XCTAssertFalse(viewModel.selectedMessageIDs.contains(msg2.id),
                       "Removed message must not remain in selection")
    }

    func testPreserveReadingContinuity_noOp_whenActedOnRowStillPresent() {
        let msg1 = makeMessage(providerID: "prov-1", subject: "A")
        let msg2 = makeMessage(providerID: "prov-2", subject: "B")
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorMessages = viewModel.messages

        viewModel.preserveReadingContinuity(
            affectedProviderMessageIDs: ["prov-1"],
            priorMessages: priorMessages
        )

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg1.id],
                       "When acted-on row still exists, selection should not change")
    }

    func testPreserveReadingContinuity_emptyAffectedIDs_noOp() {
        let msg1 = makeMessage(providerID: "prov-1", subject: "A")
        viewModel.messages = [msg1]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorMessages = viewModel.messages

        viewModel.preserveReadingContinuity(
            affectedProviderMessageIDs: [],
            priorMessages: priorMessages
        )

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg1.id],
                       "Empty affected IDs should be a no-op")
    }

    func testPreserveReadingContinuity_multipleRemovals_advancesToCorrectRow() {
        let msg1 = makeMessage(providerID: "prov-1", subject: "A")
        let msg2 = makeMessage(providerID: "prov-2", subject: "B")
        let msg3 = makeMessage(providerID: "prov-3", subject: "C")
        let msg4 = makeMessage(providerID: "prov-4", subject: "D")
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorMessages = viewModel.messages

        viewModel.messages = [msg1, msg4]

        viewModel.preserveReadingContinuity(
            affectedProviderMessageIDs: ["prov-2", "prov-3"],
            priorMessages: priorMessages
        )

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1)
        XCTAssertTrue(viewModel.selectedMessageIDs.contains(msg4.id),
                      "Focus should land on the row occupying the position of first removed")
    }

    func testPreserveReadingContinuity_allRemoved_clearsSelection() {
        let msg1 = makeMessage(providerID: "prov-1", subject: "A")
        let msg2 = makeMessage(providerID: "prov-2", subject: "B")
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorMessages = viewModel.messages

        viewModel.messages = []

        viewModel.preserveReadingContinuity(
            affectedProviderMessageIDs: ["prov-1", "prov-2"],
            priorMessages: priorMessages
        )

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "Selection must clear when all messages are removed")
        XCTAssertNil(viewModel.selectedMessage,
                     "No ghost active message when list is empty")
    }

    // MARK: - M3b: multi-select triage empties list — complete state reset

    func testMultiSelectTriage_allRemoved_clearsAllState() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id, msg3.id]

        let priorList = viewModel.messages
        viewModel.messages = []
        viewModel.selectedMessageIDs = []
        viewModel.advanceFocusAfterRemoval(of: [msg1.id, msg2.id, msg3.id], priorList: priorList)

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "M3b: selection must be empty when all messages removed")
        XCTAssertNil(viewModel.selectedMessage,
                     "M3b: no ghost detail after complete removal")
        XCTAssertEqual(viewModel.messages.count, 0,
                       "List must be empty")
    }
}
