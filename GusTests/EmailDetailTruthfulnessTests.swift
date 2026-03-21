import XCTest
import SwiftData
@testable import Gus

@MainActor
final class EmailDetailTruthfulnessTests: XCTestCase {

    private var container: ModelContainer!
    private var ctx: ModelContext!
    private let accountID = UUID()

    override func setUpWithError() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(
            for: EmailMessage.self, EmailActionRecord.self, EmailFilterRule.self, WorkItem.self,
            configurations: config
        )
        ctx = ModelContext(container)
    }

    private func makeMessage(subject: String, from: String, threadID: String = "") -> EmailMessage {
        let m = EmailMessage(providerMessageID: UUID().uuidString, accountID: accountID)
        m.subject = subject
        m.fromName = from
        m.fromAddress = "\(from.lowercased())@test.com"
        m.threadID = threadID
        ctx.insert(m)
        return m
    }

    // MARK: - resolveDisplayedMessage

    func testResolveDisplayedMessage_returnsRootWhenNoThreadSelection() throws {
        let root = makeMessage(subject: "Root", from: "Alice")
        let result = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: root, threadMessages: [root], selectedThreadMessageID: nil
        )
        XCTAssertEqual(result.id, root.id, "Should return root message when no thread selection")
    }

    func testResolveDisplayedMessage_returnsSelectedThreadMessage() throws {
        let root = makeMessage(subject: "Root", from: "Alice", threadID: "t1")
        let reply = makeMessage(subject: "Re: Root", from: "Bob", threadID: "t1")
        let result = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: root, threadMessages: [root, reply], selectedThreadMessageID: reply.id
        )
        XCTAssertEqual(result.id, reply.id, "Should return the thread message matching selectedThreadMessageID")
        XCTAssertEqual(result.fromName, "Bob")
    }

    func testResolveDisplayedMessage_fallsBackToRootWhenSelectionInvalid() throws {
        let root = makeMessage(subject: "Root", from: "Alice", threadID: "t1")
        let staleID = UUID()
        let result = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: root, threadMessages: [root], selectedThreadMessageID: staleID
        )
        XCTAssertEqual(result.id, root.id, "Should fall back to root when selectedThreadMessageID is not in thread")
    }

    // MARK: - resolveThreadSelectionOnMessageChange

    func testResolveThreadSelection_alwaysResetsToNewMessage() throws {
        let oldMessage = makeMessage(subject: "Old", from: "Alice", threadID: "t1")
        let newMessage = makeMessage(subject: "New", from: "Bob", threadID: "t1")

        let resolved = EmailMessageDetailView.resolveThreadSelectionOnMessageChange(
            newMessageID: newMessage.id,
            loadedThreadMessages: [oldMessage, newMessage],
            previousSelectedID: oldMessage.id
        )
        XCTAssertEqual(resolved, newMessage.id,
                       "Thread selection must reset to the newly selected inbox message, not carry over stale sub-selection")
    }

    func testResolveThreadSelection_resetsEvenWhenPreviousSelectionExistsInThread() throws {
        let msgA = makeMessage(subject: "Msg A", from: "Alice", threadID: "shared-thread")
        let msgB = makeMessage(subject: "Msg B", from: "Bob", threadID: "shared-thread")
        let subReply = makeMessage(subject: "Re: Msg A", from: "Charlie", threadID: "shared-thread")

        let resolved = EmailMessageDetailView.resolveThreadSelectionOnMessageChange(
            newMessageID: msgB.id,
            loadedThreadMessages: [msgA, msgB, subReply],
            previousSelectedID: subReply.id
        )
        XCTAssertEqual(resolved, msgB.id,
                       "Even when the old sub-selection exists in the same thread, switching inbox message must reset to the new message")
    }

    // MARK: - Header truthfulness contract

    func testDisplayedMessageHeaderFieldsMatchResolvedMessage() throws {
        let root = makeMessage(subject: "Project Update", from: "Alice", threadID: "t1")
        root.fromAddress = "alice@example.com"
        let reply = makeMessage(subject: "Re: Project Update", from: "Bob", threadID: "t1")
        reply.fromAddress = "bob@example.com"

        let displayed = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: root, threadMessages: [root, reply], selectedThreadMessageID: reply.id
        )
        XCTAssertEqual(displayed.subject, "Re: Project Update",
                       "Header subject must match the displayed message, not the list-selected root")
        XCTAssertEqual(displayed.fromName, "Bob",
                       "Header sender name must match the displayed message")
        XCTAssertEqual(displayed.fromAddress, "bob@example.com",
                       "Header sender address must match the displayed message")
    }

    func testDisplayedMessageResetsOnNewInboxSelection() throws {
        let msgA = makeMessage(subject: "Thread A msg", from: "Alice", threadID: "shared")
        let msgB = makeMessage(subject: "Thread B msg", from: "Bob", threadID: "shared")
        let reply = makeMessage(subject: "Re: Thread A msg", from: "Charlie", threadID: "shared")

        let beforeSwitch = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msgA, threadMessages: [msgA, msgB, reply], selectedThreadMessageID: reply.id
        )
        XCTAssertEqual(beforeSwitch.fromName, "Charlie")

        let newSelection = EmailMessageDetailView.resolveThreadSelectionOnMessageChange(
            newMessageID: msgB.id,
            loadedThreadMessages: [msgA, msgB, reply],
            previousSelectedID: reply.id
        )
        let afterSwitch = EmailMessageDetailView.resolveDisplayedMessage(
            primaryMessage: msgB, threadMessages: [msgA, msgB, reply], selectedThreadMessageID: newSelection
        )
        XCTAssertEqual(afterSwitch.id, msgB.id,
                       "After selecting a new inbox message, detail must display that message — not the previous sub-selection")
        XCTAssertEqual(afterSwitch.fromName, "Bob")
    }
}
