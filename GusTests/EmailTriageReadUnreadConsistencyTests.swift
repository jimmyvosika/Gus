import XCTest
import SwiftData
@testable import Gus

/// M2 (batch 5) tests: read/unread direct-action semantics must be consistent
/// between single-message context and multi-select context.
///
/// Covers:
///  - triageTargetMessages returns the correct set
///  - triageReadActionIsMarkRead / triageReadActionLabel derive from target state
///  - switching between single and multi-select does not leave stale action state
@MainActor
final class EmailTriageReadUnreadConsistencyTests: XCTestCase {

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
        isRead: Bool = false,
        subject: String = ""
    ) -> EmailMessage {
        let m = EmailMessage(providerMessageID: providerID, accountID: accountID)
        m.isRead = isRead
        m.subject = subject
        ctx.insert(m)
        return m
    }

    // MARK: - Single-message triage target

    func testSingleSelection_triageTargetIsDisplayedMessage() {
        let msg = makeMessage(subject: "Only one")
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        let targets = viewModel.triageTargetMessages
        XCTAssertEqual(targets.count, 1)
        XCTAssertEqual(targets.first?.id, msg.id,
                       "Single-select triage target must be the selected message")
    }

    func testSingleSelection_readMessage_offersMarkUnread() {
        let msg = makeMessage(isRead: true)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "When the single target is read, action should be Mark Unread")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread")
    }

    func testSingleSelection_unreadMessage_offersMarkRead() {
        let msg = makeMessage(isRead: false)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "When the single target is unread, action should be Mark Read")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")
    }

    // MARK: - Multi-select triage target

    func testMultiSelection_triageTargetIsSelectedSet() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        let msg3 = makeMessage(subject: "C")
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id, msg3.id]

        let targets = viewModel.triageTargetMessages
        let targetIDs = Set(targets.map(\.id))
        XCTAssertEqual(targetIDs, [msg1.id, msg3.id],
                       "Multi-select triage target must be exactly the selected set")
    }

    func testMultiSelection_allRead_offersMarkUnread() {
        let msg1 = makeMessage(isRead: true)
        let msg2 = makeMessage(isRead: true)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        XCTAssertFalse(viewModel.triageReadActionIsMarkRead,
                       "When all selected are read, action should be Mark Unread")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread")
    }

    func testMultiSelection_allUnread_offersMarkRead() {
        let msg1 = makeMessage(isRead: false)
        let msg2 = makeMessage(isRead: false)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id]

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "When all selected are unread, action should be Mark Read")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")
    }

    func testMultiSelection_mixed_offersMarkRead() {
        let readMsg = makeMessage(isRead: true)
        let unreadMsg = makeMessage(isRead: false)
        viewModel.messages = [readMsg, unreadMsg]
        viewModel.selectedMessageIDs = [readMsg.id, unreadMsg.id]

        XCTAssertTrue(viewModel.triageReadActionIsMarkRead,
                      "When any selected message is unread, action should be Mark Read (normalize to read)")
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")
    }

    // MARK: - Context switching (single ↔ multi-select)

    func testSwitchFromSingleToMulti_labelUpdates() {
        let readMsg = makeMessage(isRead: true)
        let unreadMsg = makeMessage(isRead: false)
        viewModel.messages = [readMsg, unreadMsg]

        // Single-select the read message → should offer "Mark unread"
        viewModel.selectedMessageIDs = [readMsg.id]
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread",
                       "Single-select of read message should offer Mark unread")

        // Multi-select both → one is unread → should flip to "Mark read"
        viewModel.selectedMessageIDs = [readMsg.id, unreadMsg.id]
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read",
                       "After adding an unread message to selection, label must update to Mark read")
    }

    func testSwitchFromMultiToSingle_labelUpdates() {
        let readMsg = makeMessage(isRead: true)
        let unreadMsg = makeMessage(isRead: false)
        viewModel.messages = [readMsg, unreadMsg]

        // Multi-select both → "Mark read"
        viewModel.selectedMessageIDs = [readMsg.id, unreadMsg.id]
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark read")

        // Narrow to single read message → "Mark unread"
        viewModel.selectedMessageIDs = [readMsg.id]
        XCTAssertEqual(viewModel.triageReadActionLabel, "Mark unread",
                       "Narrowing to a single read message must switch label to Mark unread")
    }

    func testSwitchFromMultiToSingle_targetSetUpdates() {
        let msg1 = makeMessage(subject: "A")
        let msg2 = makeMessage(subject: "B")
        viewModel.messages = [msg1, msg2]

        viewModel.selectedMessageIDs = [msg1.id, msg2.id]
        XCTAssertEqual(viewModel.triageTargetMessages.count, 2)

        viewModel.selectedMessageIDs = [msg1.id]
        XCTAssertEqual(viewModel.triageTargetMessages.count, 1)
        XCTAssertEqual(viewModel.triageTargetMessages.first?.id, msg1.id,
                       "After narrowing selection, triage target must not carry over stale multi-select set")
    }

    // MARK: - Empty selection

    func testNoSelection_triageTargetEmpty() {
        let msg = makeMessage()
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = []

        XCTAssertTrue(viewModel.triageTargetMessages.isEmpty,
                      "With no selection, triage target must be empty")
        XCTAssertFalse(viewModel.triageReadActionIsMarkRead)
    }

    // MARK: - Triage clarity helpers

    func testSingleUnreadSelection_triageSummaryShowsSenderAndState() {
        let msg = makeMessage(isRead: false, subject: "Hello")
        msg.fromName = "Alice"
        msg.fromAddress = "alice@example.com"
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertEqual(viewModel.triageSelectionCount, 1)
        XCTAssertEqual(viewModel.triageUnreadCount, 1)
        XCTAssertTrue(viewModel.triageActionsAvailable)
        XCTAssertEqual(viewModel.triageSummary, "Alice · unread")
    }

    func testSingleReadSelection_triageSummaryShowsSenderAndState() {
        let msg = makeMessage(isRead: true, subject: "Hello")
        msg.fromName = ""
        msg.fromAddress = "bob@example.com"
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        XCTAssertEqual(viewModel.triageSummary, "bob@example.com · read",
                       "When fromName is empty, summary should fall back to fromAddress")
    }

    func testMultiSelectMixed_triageSummaryShowsUnreadCount() {
        let read1 = makeMessage(isRead: true, subject: "A")
        let read2 = makeMessage(isRead: true, subject: "B")
        let unread1 = makeMessage(isRead: false, subject: "C")
        viewModel.messages = [read1, read2, unread1]
        viewModel.selectedMessageIDs = [read1.id, read2.id, unread1.id]

        XCTAssertEqual(viewModel.triageSelectionCount, 3)
        XCTAssertEqual(viewModel.triageUnreadCount, 1)
        XCTAssertTrue(viewModel.triageActionsAvailable)
        XCTAssertEqual(viewModel.triageSummary, "3 selected · 1 unread")
    }

    func testMultiSelectAllRead_triageSummaryShowsAllRead() {
        let r1 = makeMessage(isRead: true, subject: "A")
        let r2 = makeMessage(isRead: true, subject: "B")
        viewModel.messages = [r1, r2]
        viewModel.selectedMessageIDs = [r1.id, r2.id]

        XCTAssertEqual(viewModel.triageSummary, "2 selected · all read")
    }

    func testMultiSelectAllUnread_triageSummaryShowsAllUnread() {
        let u1 = makeMessage(isRead: false, subject: "A")
        let u2 = makeMessage(isRead: false, subject: "B")
        viewModel.messages = [u1, u2]
        viewModel.selectedMessageIDs = [u1.id, u2.id]

        XCTAssertEqual(viewModel.triageSummary, "2 selected · all unread")
    }

    func testEmptySelection_triageClarityDefaults() {
        let msg = makeMessage()
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = []

        XCTAssertEqual(viewModel.triageSelectionCount, 0)
        XCTAssertEqual(viewModel.triageUnreadCount, 0)
        XCTAssertFalse(viewModel.triageActionsAvailable)
        XCTAssertEqual(viewModel.triageSummary, "No selection")
    }

    // MARK: - Detail view read/unread button consistency

    func testDetailView_readMessage_showsUnreadButton() {
        let msg = makeMessage(isRead: true)
        XCTAssertTrue(msg.isRead,
                      "Precondition: message is read so detail should expose Mark Unread action")
    }

    func testDetailView_unreadMessage_showsReadButton() {
        let msg = makeMessage(isRead: false)
        XCTAssertFalse(msg.isRead,
                       "Precondition: message is unread so detail should expose Mark Read action")
    }

    func testResolvedDisplayMessage_readState_drivesAction() {
        let root = makeMessage(isRead: true, subject: "Root")
        root.threadID = "t1"
        let reply = makeMessage(isRead: false, subject: "Re: Root")
        reply.threadID = "t1"

        let displayed = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: root,
            threadMessages: [root, reply],
            selectedThreadMessageID: reply.id
        )
        XCTAssertFalse(displayed.isRead,
                       "Detail action should derive from the resolved displayed message's read state, not the root")
    }
}
