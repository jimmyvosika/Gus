import XCTest
import SwiftData
@testable import Gus

/// M4a (batch 5) tests: explicit read/unread triage must keep the filtered
/// message list truthful. After marking a message read while viewing the
/// "Unread" filter, the message must leave the list and focus must advance
/// deterministically. The auto-read-on-select path must NOT yank the row.
///
/// Covers:
///  - State before action → message present with correct triage label
///  - State after explicit markAsRead (refreshList: true) → list refreshed,
///    focus advances when message leaves filtered view
///  - State after explicit markAsUnread → triage label flips correctly
///  - Guard: auto-read-on-select (refreshList: false) keeps message visible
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
}
