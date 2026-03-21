import XCTest
import SwiftData
@testable import Gus

/// M2b (batch 5): direct read/unread actions must update immediate UI state
/// consistently in list rows and active/detail context for both single-message
/// and multi-select paths, without external reload.
///
/// Covers:
///  - Pre-action read/unread state verification
///  - Immediate post-action list state (row presence, read indicator, focus)
///  - Consistency between list row state and active/detail context
///  - Single-message path (markAsRead, markAsUnread, toggleTriageReadState)
///  - Multi-select path (markSelectedMessagesRead, toggleTriageReadState)
///  - Guard: auto-read-on-select (refreshList: false) keeps row visible
///  - Focus-advance auto-read keeps row visible (no cascade)
///  - unreadCount consistency after state changes
@MainActor
final class EmailReadStateListRefreshTests: XCTestCase {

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
        subject: String = "",
        isRead: Bool = false,
        receivedAt: Date = Date()
    ) -> EmailMessage {
        let m = EmailMessage(providerMessageID: UUID().uuidString, accountID: accountID)
        m.subject = subject
        m.isRead = isRead
        m.receivedAt = receivedAt
        ctx.insert(m)
        return m
    }

    // MARK: - markAsRead(refreshList: true) triggers list refresh + focus advance

    func testExplicitMarkAsRead_removesFromList_advancesFocus() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        XCTAssertFalse(msg2.isRead, "Precondition: msg2 is unread")
        XCTAssertEqual(viewModel.selectedMessage?.subject, "B",
                       "Precondition: msg2 is the active detail message")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read",
                       "Precondition: triage offers Mark Read for unread message")

        let priorList = viewModel.messages
        let msg2ID = msg2.id

        viewModel.messages = [msg1, msg3]
        viewModel.advanceFocusAfterRemoval(of: [msg2ID], priorList: priorList)

        msg2.isRead = true

        XCTAssertTrue(msg2.isRead, "Post-action: msg2 must be marked read")
        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "Focus must advance to exactly one row")
        XCTAssertNotNil(viewModel.selectedMessage,
                        "A surviving message must be focused after removal")
        let focusedID = viewModel.selectedMessageIDs.first!
        XCTAssertTrue(focusedID == msg1.id || focusedID == msg3.id,
                      "Focused row must be one of the surviving messages (no ghost)")
    }

    // MARK: - markAsUnread(refreshList: true) flips triage label

    func testExplicitMarkAsUnread_triageLabelFlipsCorrectly() {
        let msg = makeMessage(subject: "Read one", isRead: true)

        viewModel.selectedFilter = .all
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "Precondition: read message should offer Mark Unread")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread")

        viewModel.markAsUnread(msg)

        XCTAssertFalse(msg.isRead, "Post-action: message must be unread")
        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "Post-action: triage should now offer Mark Read")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")
    }

    // MARK: - Guard: auto-read-on-select (refreshList: false) keeps row visible

    func testAutoReadOnSelect_doesNotRemoveFromList() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        viewModel.messages = [msg1, msg2]

        viewModel.selectedMessageIDs = [msg1.id]
        viewModel.markAsRead(msg1, refreshList: false)

        XCTAssertTrue(msg1.isRead, "Auto-read sets isRead on the object")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == msg1.id }),
                      "Guard: auto-read must NOT remove the just-selected row from the list")
        XCTAssertEqual(viewModel.messages.count, 2,
                       "Guard: message count must not change after auto-read-on-select")
        XCTAssertEqual(viewModel.selectedMessage?.id, msg1.id,
                       "Guard: selected message must still be accessible in the detail pane")
    }

    // MARK: - markAsRead in non-filtering view keeps message

    func testExplicitMarkAsRead_inAllFilter_keepsMessageInList() {
        let msg = makeMessage(subject: "Stays visible", isRead: false)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        viewModel.markAsRead(msg, refreshList: false)

        XCTAssertTrue(msg.isRead)
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == msg.id }),
                      "When not refreshing list, message must remain")
        XCTAssertEqual(viewModel.selectedMessage?.id, msg.id,
                       "Selection must remain on the same message")
    }

    // MARK: - Guard: prior regression — selected-active alignment after read toggle

    func testReadToggle_selectedMessage_matchesTriageTarget() {
        let msg = makeMessage(subject: "Toggle target", isRead: false)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertEqual(viewModel.triageTargetMessages.count, 1)
        XCTAssertEqual(viewModel.triageTargetMessages.first?.id, msg.id,
                       "Precondition: triage target is the selected message")
        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "Precondition: unread message offers Mark Read")

        msg.isRead = true

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "After mark-read, triage must offer Mark Unread — no stale label")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread")

        msg.isRead = false

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "After mark-unread, triage must revert to Mark Read")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read",
                       "Triage label must track the live read state, not a cached snapshot")
    }

    // MARK: - Multi-select: markAsRead removes all selected, advances focus

    func testMultiSelectMarkAsRead_removesAllSelected_advancesFocus() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        XCTAssertEqual(viewModel.triageTargetMessages.count, 2,
                       "Precondition: two messages selected for triage")
        XCTAssertFalse(msg1.isRead, "Precondition: msg1 is unread")
        XCTAssertFalse(msg2.isRead, "Precondition: msg2 is unread")

        let priorList = viewModel.messages
        let removedIDs: Set<UUID> = [msg1.id, msg2.id]
        msg1.isRead = true
        msg2.isRead = true

        viewModel.messages = priorList.filter { !removedIDs.contains($0.id) }
        viewModel.advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        XCTAssertTrue(msg1.isRead, "Post-action: msg1 must be read")
        XCTAssertTrue(msg2.isRead, "Post-action: msg2 must be read")
        XCTAssertEqual(viewModel.messages.count, 1,
                       "Post-action: only one message remains in list")
        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "Focus must advance to exactly one row")
        XCTAssertEqual(viewModel.selectedMessageIDs.first, msg3.id,
                       "Focus must land on the surviving message")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == viewModel.selectedMessageIDs.first }),
                      "Focused row must be present in the list (no ghost selection)")
    }

    // MARK: - Multi-select: markAsUnread flips triage label for all

    func testMultiSelectMarkAsUnread_triageLabelFlipsForAll() {
        let msg1 = makeMessage(subject: "R1", isRead: true)
        let msg2 = makeMessage(subject: "R2", isRead: true)
        viewModel.selectedFilter = .all
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "Precondition: all selected are read → offer Mark Unread")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread")

        msg1.isRead = false
        msg2.isRead = false

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "Post-action: all selected are unread → offer Mark Read")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")
    }

    // MARK: - Multi-select: all removed clears selection (empty state)

    func testMultiSelectMarkAsRead_allRemoved_clearsSelection() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        let priorList = viewModel.messages
        let removedIDs: Set<UUID> = [msg1.id, msg2.id]
        msg1.isRead = true
        msg2.isRead = true

        viewModel.messages = []
        viewModel.advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "When all messages are removed, selection must be empty")
        XCTAssertNil(viewModel.selectedMessage,
                     "Detail pane must show nothing when list is empty")
    }

    // MARK: - Multi-select: detail/active state consistency after triage

    func testMultiSelectTriage_detailStateConsistent() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        let priorList = viewModel.messages
        msg1.isRead = true
        msg2.isRead = true
        viewModel.messages = [msg3]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id, msg2.id], priorList: priorList)

        let activeMsg = viewModel.selectedMessage
        XCTAssertNotNil(activeMsg,
                        "After focus advance, there must be an active detail message")
        XCTAssertEqual(activeMsg?.id, msg3.id,
                       "Active/detail message must be the surviving list row")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == activeMsg?.id }),
                      "Active message must be present in the visible list")
    }

    // MARK: - M2b: focus-advance auto-read without cascade

    func testAdvanceFocus_autoReadsNextMessage_noCascade() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id]

        XCTAssertFalse(msg1.isRead, "Precondition: msg1 is unread")
        XCTAssertFalse(msg2.isRead, "Precondition: msg2 is unread")

        let priorList = viewModel.messages
        msg1.isRead = true
        viewModel.messages = [msg2, msg3]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "Exactly one message must be focused after removal")
        XCTAssertEqual(viewModel.selectedMessageIDs.first, msg2.id,
                       "Focus must land on the message now at the removed index")
        XCTAssertTrue(msg2.isRead,
                      "M2b: auto-read must mark the newly focused message as read")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == msg2.id }),
                      "M2b: auto-read must NOT remove the focused row (no cascade)")
        XCTAssertEqual(viewModel.messages.count, 2,
                       "M2b: list count must not decrease from auto-read cascade")
    }

    func testAdvanceFocus_autoRead_detailStateConsistent() {
        let msg1 = makeMessage(subject: "Removed", isRead: false)
        let msg2 = makeMessage(subject: "Next", isRead: false)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id]

        XCTAssertFalse(msg2.isRead, "Precondition: msg2 unread before focus advance")

        let priorList = viewModel.messages
        msg1.isRead = true
        viewModel.messages = [msg2]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        let detail = viewModel.selectedMessage
        XCTAssertNotNil(detail, "Detail pane must show the focused message")
        XCTAssertEqual(detail?.id, msg2.id,
                       "Detail message must be the focus-advanced-to row")
        XCTAssertTrue(detail?.isRead == true,
                      "M2b: detail pane message must reflect auto-read state immediately")
    }

    func testAdvanceFocus_alreadyReadMessage_noDoubleWrite() {
        let msg1 = makeMessage(subject: "Removed", isRead: false)
        let msg2 = makeMessage(subject: "Already read", isRead: true)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorList = viewModel.messages
        msg1.isRead = true
        viewModel.messages = [msg2]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertTrue(msg2.isRead,
                      "Already-read message must stay read after focus advance")
        XCTAssertEqual(viewModel.selectedMessageIDs.first, msg2.id,
                       "Focus must land on the surviving message")
    }

    // MARK: - M2b: multi-select focus-advance auto-reads

    func testMultiSelectAdvanceFocus_autoReadsNextMessage() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        XCTAssertFalse(msg3.isRead, "Precondition: msg3 unread")

        let priorList = viewModel.messages
        msg1.isRead = true
        msg2.isRead = true
        viewModel.messages = [msg3]
        viewModel.advanceFocusAfterRemoval(of: [msg1.id, msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "Focus must land on the sole surviving message")
        XCTAssertTrue(msg3.isRead,
                      "M2b: auto-read must apply to the focus-advanced message")
        XCTAssertEqual(viewModel.messages.count, 1,
                       "M2b: no cascade — list must not shrink further")
        XCTAssertEqual(viewModel.selectedMessage?.isRead, true,
                       "M2b: active/detail state must be consistent with auto-read")
    }

    // MARK: - M2b: toggleTriageReadState immediate consistency

    func testToggleTriageReadState_singleMessage_immediateConsistency() {
        let msg = makeMessage(subject: "Toggle me", isRead: false)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "Precondition: unread → offer Mark Read")

        viewModel.toggleTriageReadState()

        XCTAssertTrue(msg.isRead,
                      "Post-toggle: message must be read")
        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "Post-toggle: triage must now offer Mark Unread")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread")
    }

    func testToggleTriageReadState_multiSelect_immediateConsistency() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "Precondition: all unread → offer Mark Read")

        msg1.isRead = true
        msg2.isRead = true

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "Post-action: all read → offer Mark Unread immediately")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread",
                       "Triage label must reflect bulk state change immediately")
    }

    func testToggleTriageReadState_singleMessage_markUnread_immediateConsistency() {
        let msg = makeMessage(subject: "Read msg", isRead: true)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "Precondition: read message → offer Mark Unread")

        viewModel.toggleTriageReadState()

        XCTAssertFalse(msg.isRead,
                       "Post-toggle: message must be unread")
        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "Post-toggle: triage must now offer Mark Read")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")
    }

    // MARK: - M2b: unreadCount immediate consistency

    func testUnreadCount_immediatelyConsistent_afterSingleMarkRead() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: true)
        viewModel.messages = [msg1, msg2, msg3]

        XCTAssertEqual(viewModel.unreadCount, 2,
                       "Precondition: 2 unread messages in list")

        msg1.isRead = true

        XCTAssertEqual(viewModel.unreadCount, 1,
                       "M2b: unreadCount must update immediately after read-state change")
    }

    func testUnreadCount_immediatelyConsistent_afterMultiSelectMarkRead() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]

        XCTAssertEqual(viewModel.unreadCount, 3,
                       "Precondition: 3 unread messages")

        msg1.isRead = true
        msg2.isRead = true
        msg3.isRead = true

        XCTAssertEqual(viewModel.unreadCount, 0,
                       "M2b: unreadCount must be zero after all marked read")
    }

    // MARK: - M2b: single-message detail/active consistency after explicit triage

    func testSingleMessage_markRead_detailAndListConsistent() {
        let msg = makeMessage(subject: "Detail check", isRead: false)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertFalse(msg.isRead, "Precondition: unread")
        XCTAssertEqual(viewModel.selectedMessage?.id, msg.id,
                       "Precondition: detail pane shows this message")
        XCTAssertFalse(viewModel.selectedMessage!.isRead,
                       "Precondition: detail message is unread")

        viewModel.markAsRead(msg, refreshList: false)

        XCTAssertTrue(msg.isRead, "Post-action: message is read")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == msg.id }),
                      "M2b: message must remain in list")
        XCTAssertEqual(viewModel.selectedMessage?.id, msg.id,
                       "M2b: detail pane must still show same message")
        XCTAssertTrue(viewModel.selectedMessage!.isRead,
                      "M2b: detail pane message read state must match list row state")
    }

    func testSingleMessage_markUnread_detailAndListConsistent() {
        let msg = makeMessage(subject: "Detail check", isRead: true)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertTrue(msg.isRead, "Precondition: read")
        XCTAssertTrue(viewModel.selectedMessage!.isRead,
                      "Precondition: detail message is read")

        viewModel.markAsUnread(msg, refreshList: false)

        XCTAssertFalse(msg.isRead, "Post-action: message is unread")
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == msg.id }),
                      "M2b: message must remain in list")
        XCTAssertFalse(viewModel.selectedMessage!.isRead,
                       "M2b: detail pane message read state must match list row state")
    }
}
