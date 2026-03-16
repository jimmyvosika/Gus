import XCTest
@testable import Gus

final class DeltaSyncTests: XCTestCase {

    // MARK: - DeltaSyncResult

    func testDeltaSyncResultWithMessages() {
        let dto = EmailMessageDTO(
            id: "msg1", threadID: "t1", fromAddress: "a@b.com", fromName: "A",
            toAddresses: ["b@b.com"], ccAddresses: [], subject: "Test",
            bodyText: "body", bodyHTML: "<p>body</p>", snippet: "body",
            isRead: false, isStarred: false, receivedAt: Date(),
            hasUnsubscribeLink: false, unsubscribeURL: nil, parentFolderID: "inbox123"
        )
        let result = DeltaSyncResult(
            messages: [dto], removedIDs: [], deltaLink: "https://delta.link", nextPageLink: nil
        )
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertTrue(result.removedIDs.isEmpty)
        XCTAssertEqual(result.deltaLink, "https://delta.link")
        XCTAssertNil(result.nextPageLink)
    }

    func testDeltaSyncResultWithRemovals() {
        let result = DeltaSyncResult(
            messages: [], removedIDs: ["msg1", "msg2"], deltaLink: "https://delta.link", nextPageLink: nil
        )
        XCTAssertTrue(result.messages.isEmpty)
        XCTAssertEqual(result.removedIDs.count, 2)
    }

    func testDeltaSyncResultWithPagination() {
        let result = DeltaSyncResult(
            messages: [], removedIDs: [], deltaLink: "", nextPageLink: "https://next.page"
        )
        XCTAssertEqual(result.nextPageLink, "https://next.page")
        XCTAssertTrue(result.deltaLink.isEmpty)
    }

    // MARK: - PendingEmailAction

    func testPendingEmailActionCodable() throws {
        let action = PendingEmailAction(
            providerMessageID: "msg123",
            accountID: UUID(),
            action: .markRead
        )
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(PendingEmailAction.self, from: data)
        XCTAssertEqual(decoded.providerMessageID, "msg123")
        XCTAssertEqual(decoded.action, .markRead)
        XCTAssertEqual(decoded.retryCount, 0)
    }

    func testPendingEmailActionWithParameters() throws {
        let action = PendingEmailAction(
            providerMessageID: "msg456",
            accountID: UUID(),
            action: .move,
            parameters: ["destinationFolderID": "folder789"]
        )
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(PendingEmailAction.self, from: data)
        XCTAssertEqual(decoded.action, .move)
        XCTAssertEqual(decoded.parameters["destinationFolderID"], "folder789")
    }

    func testAllActionTypes() {
        let types: [PendingActionType] = [.markRead, .markUnread, .star, .unstar, .delete, .archive, .move]
        for type in types {
            XCTAssertFalse(type.rawValue.isEmpty, "\(type) has no rawValue")
        }
        XCTAssertEqual(types.count, 7)
    }

    // MARK: - Provider Capability

    func testOutlookSupportsDeltaSync() {
        let provider = OutlookProvider()
        XCTAssertTrue(provider.supportsDeltaSync)
    }

    func testGmailDoesNotSupportDeltaSync() {
        let provider = GmailProvider()
        XCTAssertFalse(provider.supportsDeltaSync)
    }
}
