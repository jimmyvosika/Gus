import XCTest
@testable import Gus

final class EmailFolderModelTests: XCTestCase {

    func testEmailFolderDefaults() {
        let folder = EmailFolder()
        XCTAssertEqual(folder.folderID, "") // Empty until set from server
        XCTAssertEqual(folder.displayName, "")
        XCTAssertEqual(folder.parentFolderID, "")
        XCTAssertEqual(folder.wellKnownName, "")
        XCTAssertFalse(folder.isGusManaged)
        XCTAssertEqual(folder.messageCount, 0)
        XCTAssertEqual(folder.unreadCount, 0)
        XCTAssertNil(folder.lastSyncAt)
    }

    func testEmailFolderInitWithValues() {
        let folder = EmailFolder(folderID: "AAMk123", accountID: UUID(), displayName: "Inbox")
        XCTAssertEqual(folder.folderID, "AAMk123")
        XCTAssertEqual(folder.displayName, "Inbox")
    }

    func testIsWellKnown() {
        let inbox = EmailFolder(folderID: "f1", accountID: UUID(), displayName: "Inbox")
        inbox.wellKnownName = "inbox"
        XCTAssertTrue(inbox.isWellKnown)

        let custom = EmailFolder(folderID: "f2", accountID: UUID(), displayName: "My Folder")
        XCTAssertFalse(custom.isWellKnown)
    }
}
