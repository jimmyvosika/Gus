import XCTest
@testable import Gus

/// Regression tests for M1 (batch 5): detail header/context must always
/// reflect the message actually rendered in the detail pane.
/// Uses EmailMessageDetailView.resolveDisplayedMessage (the same algorithm
/// the view calls) so behaviour stays in sync.
@MainActor
final class EmailDetailHeaderConsistencyTests: XCTestCase {

    private let accountID = UUID()

    private func makeMessage(
        providerID: String,
        subject: String = "",
        fromName: String = "",
        threadID: String = ""
    ) -> EmailMessage {
        let msg = EmailMessage(providerMessageID: providerID, accountID: accountID)
        msg.subject = subject
        msg.fromName = fromName
        msg.threadID = threadID
        return msg
    }

    // MARK: - displayed detail message identity drives header/context text

    func testPrimaryMessageShownWhenNoThreadSelection() {
        let msg = makeMessage(providerID: "m1", subject: "Hello", fromName: "Alice", threadID: "t1")

        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msg,
            threadMessages: [msg],
            selectedThreadMessageID: nil
        )

        XCTAssertEqual(resolved.id, msg.id)
        XCTAssertEqual(resolved.subject, "Hello")
        XCTAssertEqual(resolved.fromName, "Alice")
    }

    func testPrimaryMessageShownWhenSelectedIDMatchesPrimary() {
        let msg = makeMessage(providerID: "m1", subject: "Subject A", threadID: "t1")

        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msg,
            threadMessages: [msg],
            selectedThreadMessageID: msg.id
        )

        XCTAssertEqual(resolved.id, msg.id)
        XCTAssertEqual(resolved.subject, "Subject A")
    }

    func testThreadSelectedMessageShownWhenValidSameThread() {
        let msg1 = makeMessage(providerID: "m1", subject: "Original", fromName: "Alice", threadID: "t1")
        let msg2 = makeMessage(providerID: "m2", subject: "Reply", fromName: "Bob", threadID: "t1")

        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msg1,
            threadMessages: [msg1, msg2],
            selectedThreadMessageID: msg2.id
        )

        XCTAssertEqual(resolved.id, msg2.id, "Header should reflect the thread-bar-selected message")
        XCTAssertEqual(resolved.subject, "Reply")
        XCTAssertEqual(resolved.fromName, "Bob")
    }

    // MARK: - selection changes do not leave stale/misleading header state

    func testCrossThreadStaleSelectionFallsBackToPrimary() {
        let msgOldThread = makeMessage(providerID: "m-old", subject: "Old Thread Msg", threadID: "t1")
        let msgNewPrimary = makeMessage(providerID: "m-new", subject: "New Primary", threadID: "t2")

        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msgNewPrimary,
            threadMessages: [msgOldThread],
            selectedThreadMessageID: msgOldThread.id
        )

        XCTAssertEqual(resolved.id, msgNewPrimary.id,
                        "Stale selection from a different thread must not leak into the header")
        XCTAssertEqual(resolved.subject, "New Primary")
    }

    func testSameThreadSelectionResetShowsNewPrimary() {
        let msg1 = makeMessage(providerID: "m1", subject: "First", threadID: "t1")
        let msg2 = makeMessage(providerID: "m2", subject: "Second", threadID: "t1")
        let msg3 = makeMessage(providerID: "m3", subject: "Third", threadID: "t1")

        // Simulates loadThreadMessages always resetting selectedThreadMessageID = primary.id
        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msg3,
            threadMessages: [msg1, msg2, msg3],
            selectedThreadMessageID: msg3.id
        )

        XCTAssertEqual(resolved.id, msg3.id,
                        "After list selection change within the same thread, header must show the newly selected message")
        XCTAssertEqual(resolved.subject, "Third")
    }

    func testNonexistentSelectionIDFallsBackToPrimary() {
        let msg = makeMessage(providerID: "m1", subject: "Primary", threadID: "t1")
        let bogusID = UUID()

        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msg,
            threadMessages: [msg],
            selectedThreadMessageID: bogusID
        )

        XCTAssertEqual(resolved.id, msg.id,
                        "A selectedThreadMessageID that matches no loaded message must not prevent the primary from showing")
    }

    func testEmptyThreadIDTreatedAsSingleMessage() {
        let msg = makeMessage(providerID: "m1", subject: "No Thread", threadID: "")

        let resolved = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msg,
            threadMessages: [msg],
            selectedThreadMessageID: msg.id
        )

        XCTAssertEqual(resolved.id, msg.id)
    }
}
