import XCTest
@testable import Gus

final class EmailFolderServiceTests: XCTestCase {

    func testWellKnownFolderMapping() {
        let wellKnown = ["inbox", "junkemail", "deleteditems", "sentitems", "drafts", "archive"]
        for name in wellKnown {
            XCTAssertTrue(EmailFolderService.isWellKnownFolder(name), "\(name) should be well-known")
        }
        XCTAssertFalse(EmailFolderService.isWellKnownFolder("Custom Folder"))
    }

    func testGusFolderPrefix() {
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Newsletters"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Offers"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Junk"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Phishing"))
        XCTAssertFalse(EmailFolderService.isGusFolder("GUS-Newsletters"))
        XCTAssertFalse(EmailFolderService.isGusFolder("Inbox"))
        XCTAssertFalse(EmailFolderService.isGusFolder("My Custom Folder"))
    }

    func testGusFolderDisplayName() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .newsletters), "GUS - Newsletters")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .offers), "GUS - Offers")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .orders), "GUS - Orders")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .junk), "GUS - Junk")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .phishing), "GUS - Phishing")
        XCTAssertNil(EmailFolderService.gusFolderName(for: .inbox))
        XCTAssertNil(EmailFolderService.gusFolderName(for: .archived))
    }
}
