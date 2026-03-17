import XCTest
import SwiftData
@testable import Gus

final class BatchConfirmTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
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
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testSenderGroupsGroupsByDomain() throws {
        let context = try makeContext()
        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let viewModel = EmailInboxViewModel(modelContext: context, syncService: syncService)

        let accountID = UUID()

        // Create 3 messages from 2 domains
        let msg1 = EmailMessage(providerMessageID: "m1", accountID: accountID)
        msg1.fromAddress = "noreply@store.com"
        msg1.gusCategory = .junk
        msg1.userConfirmedCategory = false
        context.insert(msg1)

        let msg2 = EmailMessage(providerMessageID: "m2", accountID: accountID)
        msg2.fromAddress = "promos@store.com"
        msg2.gusCategory = .junk
        msg2.userConfirmedCategory = false
        context.insert(msg2)

        let msg3 = EmailMessage(providerMessageID: "m3", accountID: accountID)
        msg3.fromAddress = "spam@evil.com"
        msg3.gusCategory = .junk
        msg3.userConfirmedCategory = false
        context.insert(msg3)

        // Already confirmed — should be excluded
        let msg4 = EmailMessage(providerMessageID: "m4", accountID: accountID)
        msg4.fromAddress = "old@store.com"
        msg4.gusCategory = .junk
        msg4.userConfirmedCategory = true
        context.insert(msg4)

        try context.save()

        let groups = viewModel.senderGroups(for: .junk)
        XCTAssertEqual(groups.count, 2) // store.com and evil.com
        let storeDomain = groups.first(where: { $0.domain == "store.com" })
        XCTAssertNotNil(storeDomain)
        XCTAssertEqual(storeDomain?.count, 2)
        let evilDomain = groups.first(where: { $0.domain == "evil.com" })
        XCTAssertNotNil(evilDomain)
        XCTAssertEqual(evilDomain?.count, 1)
    }

    func testBatchConfirmExcludesPhishing() throws {
        // Verify that the batchEligibleCategories does not include .phishing
        let eligible = EmailInboxViewModel.batchEligibleCategories
        XCTAssertTrue(eligible.contains(.junk))
        XCTAssertTrue(eligible.contains(.newsletters))
        XCTAssertTrue(eligible.contains(.orders))
        XCTAssertTrue(eligible.contains(.offers))
        XCTAssertFalse(eligible.contains(.phishing))
    }
}
