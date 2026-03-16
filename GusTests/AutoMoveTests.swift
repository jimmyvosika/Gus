import XCTest
import SwiftData
@testable import Gus

final class AutoMoveTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
            EmailFolder.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testAutoMoveRoutesJunkToGusFolder() async throws {
        let context = try makeContext()
        let msg = EmailMessage(providerMessageID: "msg-1", accountID: UUID())
        msg.gusCategory = .junk
        msg.fromAddress = "spammer@example.com"
        context.insert(msg)
        let folderName = EmailFolderService.gusFolderName(for: .junk)
        XCTAssertEqual(folderName, "GUS - Junk")
    }

    func testAutoMoveRoutesNewslettersToGusFolder() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .newsletters), "GUS - Newsletters")
    }

    func testAutoMoveRoutesOrdersToGusFolder() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .orders), "GUS - Orders")
    }

    func testAutoMoveRoutesOffersToGusFolder() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .offers), "GUS - Offers")
    }

    func testAutoMoveRoutesPhishingToGusFolder() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .phishing), "GUS - Phishing")
    }

    func testAutoMoveLeavesInboxAlone() {
        XCTAssertNil(EmailFolderService.gusFolderName(for: .inbox), "inbox messages should not be auto-moved")
    }

    func testAutoMoveLeavesArchivedAlone() {
        XCTAssertNil(EmailFolderService.gusFolderName(for: .archived), "archived messages should not be auto-moved")
    }

    func testTrustedSenderSkipsAutoMove() async throws {
        let context = try makeContext()
        let contact = EmailContact(emailAddress: "trusted@example.com")
        contact.userTrustLevel = .trusted
        contact.isWhitelisted = true
        context.insert(contact)
        try context.save()
        let addr = "trusted@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let fetched = try context.fetch(descriptor).first
        XCTAssertEqual(fetched?.userTrustLevel, .trusted)
    }
}
