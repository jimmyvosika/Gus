import XCTest
import SwiftData
@testable import Gus

/// M4 (batch 5) tests: after triage actions that remove the active row,
/// the newly focused message must be deterministically marked as read
/// so the list row indicator and detail pane state stay truthful.
///
/// Covers:
///  - Newly focused message auto-marked read after single removal
///  - Newly focused message auto-marked read when focus wraps to last row
///  - Newly focused message auto-marked read after multi-select removal
///  - Already-read focused message stays read (no redundant mutation)
///  - Empty list after removal clears selection without crash
///  - Read state is set synchronously (optimistic), not deferred
@MainActor
final class EmailSelectedActiveStateClarityTests: XCTestCase {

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

    // MARK: - Auto-read on focus advance: middle row removed

    func testFocusAdvance_marksNextMessageRead_whenMiddleRowRemoved() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: true)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        XCTAssertFalse(msg3.isRead, "Precondition: next message is unread")

        let priorList = viewModel.messages
        viewModel.messages = [msg1, msg3]
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "Focus should advance to next row (C)")
        XCTAssertTrue(msg3.isRead,
                      "Newly focused message must be marked read — detail pane is displaying it")
    }

    // MARK: - Auto-read on focus wrap: last row removed

    func testFocusWrap_marksNewLastMessageRead_whenLastRowRemoved() {
        let msg1 = makeMessage(subject: "A", isRead: false)
        let msg2 = makeMessage(subject: "B", isRead: true)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg2.id]

        XCTAssertFalse(msg1.isRead, "Precondition: wrap-target message is unread")

        let priorList = viewModel.messages
        viewModel.messages = [msg1]
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg1.id],
                       "Focus should wrap to last surviving row (A)")
        XCTAssertTrue(msg1.isRead,
                      "Wrapped-to message must be marked read — detail pane is displaying it")
    }

    // MARK: - Auto-read on focus advance: first row removed

    func testFocusAdvance_marksNextMessageRead_whenFirstRowRemoved() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg1.id]

        XCTAssertFalse(msg2.isRead, "Precondition: next message is unread")

        let priorList = viewModel.messages
        viewModel.messages = [msg2, msg3]
        viewModel.selectedMessageIDs.remove(msg1.id)
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id],
                       "Focus should advance to the new first row (B)")
        XCTAssertTrue(msg2.isRead,
                      "Newly focused message must be marked read")
    }

    // MARK: - Auto-read after multi-select removal

    func testFocusAdvance_marksNextMessageRead_afterMultiSelectRemoval() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: true)
        let msg3 = makeMessage(subject: "C", isRead: true)
        let msg4 = makeMessage(subject: "D", isRead: false)
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg2.id, msg3.id]

        XCTAssertFalse(msg4.isRead, "Precondition: post-removal focus target is unread")

        let priorList = viewModel.messages
        viewModel.messages = [msg1, msg4]
        viewModel.selectedMessageIDs = []
        viewModel.advanceFocusAfterRemoval(of: [msg2.id, msg3.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1)
        XCTAssertTrue(viewModel.selectedMessageIDs.contains(msg4.id),
                      "Focus should land on row D")
        XCTAssertTrue(msg4.isRead,
                      "Newly focused message after multi-select removal must be marked read")
    }

    // MARK: - Already-read message stays read (no redundant mutation)

    func testFocusAdvance_doesNotRedundantlyMutate_alreadyReadMessage() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: true)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg2]
        viewModel.selectedMessageIDs.remove(msg1.id)
        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg2.id])
        XCTAssertTrue(msg2.isRead,
                      "Already-read message stays read after focus advance")
    }

    // MARK: - Empty list clears selection without crash

    func testEmptyList_clearsSelection_noAutoReadAttempt() {
        let msg = makeMessage(subject: "Only", isRead: false)
        viewModel.messages = [msg]
        viewModel.selectedMessageIDs = [msg.id]

        let priorList = viewModel.messages
        viewModel.messages = []
        viewModel.selectedMessageIDs.remove(msg.id)
        viewModel.advanceFocusAfterRemoval(of: [msg.id], priorList: priorList)

        XCTAssertTrue(viewModel.selectedMessageIDs.isEmpty,
                      "Selection must be empty when list is empty")
        XCTAssertNil(viewModel.selectedMessage,
                     "No ghost active message after all removed")
    }

    // MARK: - Regression: stale selection ID must not survive removal

    func testRemovedMessageID_notInSelection_afterAdvance() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorList = viewModel.messages
        let removedID = msg2.id
        viewModel.messages = [msg1, msg3]
        viewModel.selectedMessageIDs.remove(removedID)
        viewModel.advanceFocusAfterRemoval(of: [removedID], priorList: priorList)

        XCTAssertFalse(viewModel.selectedMessageIDs.contains(removedID),
                       "Removed message ID must not appear in post-advance selection")
        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "Only the newly focused message should be selected")
        XCTAssertTrue(msg3.isRead,
                      "Newly focused message must be read (regression guard)")
    }

    // MARK: - Slice 2: Post-command continuity auto-reads focused message

    func testPreserveReadingContinuity_autoReadsNewlyFocusedMessage() {
        let msg1 = makeMessage(providerID: "prov-1", subject: "A", isRead: true)
        let msg2 = makeMessage(providerID: "prov-2", subject: "B", isRead: false)
        let msg3 = makeMessage(providerID: "prov-3", subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorMessages = viewModel.messages

        viewModel.messages = [msg1, msg3]

        viewModel.preserveReadingContinuity(
            affectedProviderMessageIDs: ["prov-2"],
            priorMessages: priorMessages
        )

        XCTAssertEqual(viewModel.selectedMessageIDs, [msg3.id],
                       "Focus must advance to msg3")
        XCTAssertTrue(msg3.isRead,
                      "Newly focused message must be auto-marked read (reading continuity)")
    }

    // MARK: - Read state is synchronous (optimistic)

    func testReadStateIsSetSynchronously() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: false)
        viewModel.messages = [msg1, msg2]
        viewModel.selectedMessageIDs = [msg1.id]

        let priorList = viewModel.messages
        viewModel.messages = [msg2]
        viewModel.selectedMessageIDs.remove(msg1.id)

        XCTAssertFalse(msg2.isRead, "Before advance: msg2 is still unread")

        viewModel.advanceFocusAfterRemoval(of: [msg1.id], priorList: priorList)

        XCTAssertTrue(msg2.isRead,
                      "Read state must be set synchronously (optimistic UI), not deferred to async pipeline")
    }

    // MARK: - M3b: selected vs active consistency immediately after optimistic removal

    func testSelectedActiveConsistency_afterOptimisticSingleRemoval() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: false)
        let msg3 = makeMessage(subject: "C", isRead: false)
        viewModel.messages = [msg1, msg2, msg3]
        viewModel.selectedMessageIDs = [msg2.id]

        let priorList = viewModel.messages
        viewModel.selectedMessageIDs.remove(msg2.id)
        viewModel.messages.removeAll { $0.id == msg2.id }
        viewModel.advanceFocusAfterRemoval(of: [msg2.id], priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "M3b: exactly one message must be selected after removal")
        let activeMsg = viewModel.selectedMessage
        XCTAssertNotNil(activeMsg,
                        "M3b: active message must be non-nil immediately after removal")
        XCTAssertEqual(viewModel.selectedMessageIDs.first, activeMsg?.id,
                       "M3b: selected ID must match active/detail message ID")
        XCTAssertTrue(activeMsg?.isRead == true,
                      "M3b: newly focused message must already be marked read")
    }

    // MARK: - M3b: multi-select removal yields single coherent active state

    func testMultiSelectRemoval_yieldsSingleActiveState() {
        let msg1 = makeMessage(subject: "A", isRead: true)
        let msg2 = makeMessage(subject: "B", isRead: true)
        let msg3 = makeMessage(subject: "C", isRead: false)
        let msg4 = makeMessage(subject: "D", isRead: false)
        viewModel.messages = [msg1, msg2, msg3, msg4]
        viewModel.selectedMessageIDs = [msg1.id, msg2.id, msg3.id]

        let priorList = viewModel.messages
        let removedIDs: Set<UUID> = [msg1.id, msg2.id, msg3.id]
        for id in removedIDs { viewModel.selectedMessageIDs.remove(id) }
        viewModel.messages.removeAll { removedIDs.contains($0.id) }
        viewModel.advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        XCTAssertEqual(viewModel.selectedMessageIDs.count, 1,
                       "M3b: multi-select removal must collapse to single focus")
        XCTAssertEqual(viewModel.selectedMessageIDs.first, msg4.id,
                       "M3b: focus must land on the sole surviving row")
        let detail = viewModel.selectedMessage
        XCTAssertNotNil(detail,
                        "M3b: detail pane must show the surviving message")
        XCTAssertEqual(detail?.id, msg4.id,
                       "M3b: detail message must match the focused selection")
        XCTAssertTrue(detail?.isRead == true,
                      "M3b: newly focused message must be auto-read")
    }
}
