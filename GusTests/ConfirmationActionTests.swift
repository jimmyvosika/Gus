import XCTest
import SwiftData
@testable import Gus

@MainActor
final class ConfirmationActionTests: XCTestCase {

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

    func testConfirmJunkUpdatesLocalState() async throws {
        let context = try makeContext()
        let accountID = UUID()

        let account = EmailAccount(emailAddress: "test@example.com", provider: .outlook)
        account.id = accountID
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        let junkFolder = EmailFolder(folderID: "junk-folder-id", accountID: accountID, displayName: "Junk Email")
        junkFolder.wellKnownName = "junkemail"
        context.insert(junkFolder)

        let contact = EmailContact(emailAddress: "spammer@example.com")
        contact.averageThreatScore = 0.3
        context.insert(contact)

        let msg = EmailMessage(providerMessageID: "msg-1", accountID: accountID)
        msg.fromAddress = "spammer@example.com"
        msg.gusCategory = .junk
        context.insert(msg)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.confirmJunk(message: msg)

        XCTAssertTrue(msg.userConfirmedCategory)
        XCTAssertTrue(msg.isSpam)
        XCTAssertEqual(msg.gusCategory, .junk)

        let addr = "spammer@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let updatedContact = try context.fetch(descriptor).first
        XCTAssertEqual(updatedContact?.averageThreatScore, 0.8)
    }

    func testConfirmNotJunkWhitelistsSender() async throws {
        let context = try makeContext()
        let accountID = UUID()

        let account = EmailAccount(emailAddress: "test@example.com", provider: .outlook)
        account.id = accountID
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        let inboxFolder = EmailFolder(folderID: "inbox-folder-id", accountID: accountID, displayName: "Inbox")
        inboxFolder.wellKnownName = "inbox"
        context.insert(inboxFolder)

        let msg = EmailMessage(providerMessageID: "msg-2", accountID: accountID)
        msg.fromAddress = "legit@example.com"
        msg.fromName = "Legit Sender"
        msg.gusCategory = .junk
        context.insert(msg)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.confirmNotJunk(message: msg)

        XCTAssertTrue(msg.userConfirmedCategory)
        XCTAssertEqual(msg.gusCategory, .inbox)
        XCTAssertFalse(msg.isSpam)

        let addr = "legit@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let contact = try context.fetch(descriptor).first
        XCTAssertNotNil(contact)
        XCTAssertEqual(contact?.userTrustLevel, .trusted)
        XCTAssertTrue(contact?.isWhitelisted ?? false)
    }

    func testConfirmPhishingBlacklistsAndDeletes() async throws {
        let context = try makeContext()
        let accountID = UUID()

        let account = EmailAccount(emailAddress: "test@example.com", provider: .outlook)
        account.id = accountID
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        let msg = EmailMessage(providerMessageID: "msg-phish", accountID: accountID)
        msg.fromAddress = "phisher@example.com"
        msg.fromName = "Phisher"
        msg.gusCategory = .phishing
        context.insert(msg)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.confirmPhishing(message: msg)

        XCTAssertTrue(msg.userConfirmedCategory)
        XCTAssertEqual(msg.gusCategory, .phishing)

        let addr = "phisher@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let contact = try context.fetch(descriptor).first
        XCTAssertNotNil(contact)
        XCTAssertTrue(contact?.isBlacklisted ?? false)
        XCTAssertEqual(contact?.userTrustLevel, .blocked)
        XCTAssertEqual(contact?.averageThreatScore, 1.0)
    }

    func testBlockSenderBlacklistsAndFlagsAll() async throws {
        let context = try makeContext()
        let accountID = UUID()

        let account = EmailAccount(emailAddress: "test@example.com", provider: .outlook)
        account.id = accountID
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        let msg1 = EmailMessage(providerMessageID: "msg-a", accountID: accountID)
        msg1.fromAddress = "bad@example.com"
        msg1.fromName = "Bad Actor"
        context.insert(msg1)

        let msg2 = EmailMessage(providerMessageID: "msg-b", accountID: accountID)
        msg2.fromAddress = "bad@example.com"
        msg2.gusCategory = .inbox
        context.insert(msg2)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.blockSender(message: msg1)

        let addr = "bad@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let contact = try context.fetch(descriptor).first
        XCTAssertNotNil(contact)
        XCTAssertTrue(contact?.isBlacklisted ?? false)
        XCTAssertEqual(contact?.userTrustLevel, .blocked)

        XCTAssertEqual(msg2.gusCategory, .phishing)
        XCTAssertTrue(msg2.userConfirmedCategory)
    }
}
