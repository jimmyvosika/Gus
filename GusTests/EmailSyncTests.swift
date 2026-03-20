import XCTest
import SwiftData
@testable import Gus

// MARK: - Mock Provider

final class MockEmailProvider: EmailProviderProtocol, @unchecked Sendable {
    var fetchMessagesResult: EmailFetchResult = EmailFetchResult(messages: [], nextPageToken: nil)
    var fetchDetailResult: EmailMessageDTO?
    var markReadCalled = false
    var markReadIsRead: Bool?
    var setFlagCalled = false
    var setFlagValue: Bool?
    var fetchDeltaResult: DeltaSyncResult?
    var archiveCalled = false
    var deleteCalled = false
    var starCalled = false
    var sendCalled = false
    var replyCalled = false
    var profileResult = EmailUserProfile(emailAddress: "test@example.com", displayName: "Test User")
    var shouldThrow: Error?

    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult {
        if let error = shouldThrow { throw error }
        return fetchMessagesResult
    }

    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO {
        if let error = shouldThrow { throw error }
        guard let result = fetchDetailResult else { throw EmailProviderError.invalidResponse }
        return result
    }

    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {
        if let error = shouldThrow { throw error }
        markReadCalled = true
        markReadIsRead = isRead
    }

    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {
        if let error = shouldThrow { throw error }
        setFlagCalled = true
        setFlagValue = flagged
    }

    var supportsDeltaSync: Bool { fetchDeltaResult != nil }

    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult {
        if let error = shouldThrow { throw error }
        guard let result = fetchDeltaResult else {
            throw EmailProviderError.apiError(501, "Delta sync not supported")
        }
        return result
    }

    func archive(accessToken: String, messageID: String) async throws {
        if let error = shouldThrow { throw error }
        archiveCalled = true
    }

    func delete(accessToken: String, messageID: String) async throws {
        if let error = shouldThrow { throw error }
        deleteCalled = true
    }

    func star(accessToken: String, messageID: String) async throws {
        if let error = shouldThrow { throw error }
        starCalled = true
    }

    func send(accessToken: String, data: EmailComposeData) async throws {
        if let error = shouldThrow { throw error }
        sendCalled = true
    }

    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {
        if let error = shouldThrow { throw error }
        replyCalled = true
    }

    func getUserProfile(accessToken: String) async throws -> EmailUserProfile {
        if let error = shouldThrow { throw error }
        return profileResult
    }

    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] {
        if let error = shouldThrow { throw error }
        return [:]
    }

    var listFoldersResult: [EmailFolderDTO] = []
    var moveMessageResult: String = ""
    var createFolderResult: EmailFolderDTO?
    var createFolderHandler: ((String, String?) -> EmailFolderDTO)?
    var createFolderCalledWith: [(displayName: String, parentFolderID: String?)] = []
    var permanentDeleteCalledWith: [String] = []
    var moveMessageCalledWith: [(messageID: String, destinationFolderID: String)] = []

    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] {
        if let error = shouldThrow { throw error }
        return listFoldersResult
    }

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        if let error = shouldThrow { throw error }
        moveMessageCalledWith.append((messageID: messageID, destinationFolderID: destinationFolderID))
        return moveMessageResult.isEmpty ? messageID : moveMessageResult
    }

    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {
        if let error = shouldThrow { throw error }
    }

    func permanentDelete(accessToken: String, messageID: String) async throws {
        if let error = shouldThrow { throw error }
        permanentDeleteCalledWith.append(messageID)
    }

    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
        if let error = shouldThrow { throw error }
        createFolderCalledWith.append((displayName: displayName, parentFolderID: parentFolderID))
        if let handler = createFolderHandler {
            return handler(displayName, parentFolderID)
        }
        guard let result = createFolderResult else { throw EmailProviderError.invalidResponse }
        return result
    }

    var fetchAttachmentMetadataResult: [AttachmentDTO] = []
    var downloadAttachmentResult: Data = Data()

    func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO] {
        if let error = shouldThrow { throw error }
        return fetchAttachmentMetadataResult
    }

    func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data {
        if let error = shouldThrow { throw error }
        return downloadAttachmentResult
    }
}

final class EmailSyncTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    // MARK: - Deduplication

    func testSyncDeduplicatesByProviderMessageID() throws {
        let context = try makeContext()
        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)

        let accountID = UUID()
        let account = EmailAccount(emailAddress: "user@gmail.com", provider: .gmail)
        account.id = accountID
        account.accessTokenData = "fake-token".data(using: .utf8)
        account.tokenExpiresAt = Date().addingTimeInterval(3600) // Not expired
        context.insert(account)
        try context.save()

        // Insert an existing message
        let existing = EmailMessage(providerMessageID: "msg-existing", accountID: accountID)
        context.insert(existing)
        try context.save()

        // Verify dedup check
        XCTAssertTrue(syncService.messageExists(providerMessageID: "msg-existing", accountID: accountID))
        XCTAssertFalse(syncService.messageExists(providerMessageID: "msg-new", accountID: accountID))
    }

    // MARK: - Account State

    func testAccountSyncStatusTransitions() throws {
        let context = try makeContext()
        let account = EmailAccount(emailAddress: "test@gmail.com", provider: .gmail)
        XCTAssertEqual(account.syncStatus, .idle)

        account.syncStatus = .syncing
        XCTAssertEqual(account.syncStatusRaw, "syncing")

        account.syncStatus = .error
        XCTAssertEqual(account.syncStatusRaw, "error")

        account.syncStatus = .idle
        XCTAssertEqual(account.syncStatusRaw, "idle")
    }

    func testConsecutiveErrorTracking() throws {
        let account = EmailAccount(emailAddress: "test@gmail.com", provider: .gmail)
        XCTAssertEqual(account.consecutiveErrors, 0)

        account.consecutiveErrors += 1
        XCTAssertEqual(account.consecutiveErrors, 1)

        // After max errors, should be marked as error
        account.consecutiveErrors = EmailSyncService.maxConsecutiveErrors
        XCTAssertEqual(account.consecutiveErrors, 3)
    }

    // MARK: - Provider Selection

    func testProviderSelection() throws {
        let context = try makeContext()
        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)

        let gmailAccount = EmailAccount(emailAddress: "user@gmail.com", provider: .gmail)
        let outlookAccount = EmailAccount(emailAddress: "user@outlook.com", provider: .outlook)

        let gmailProvider = syncService.providerFor(gmailAccount)
        let outlookProvider = syncService.providerFor(outlookAccount)

        XCTAssertTrue(gmailProvider is GmailProvider)
        XCTAssertTrue(outlookProvider is OutlookProvider)
    }

    // MARK: - DTO Mapping

    func testEmailMessageDTOFields() {
        let dto = EmailMessageDTO(
            id: "msg-1",
            threadID: "thread-1",
            fromAddress: "sender@example.com",
            fromName: "Sender Name",
            toAddresses: ["to@example.com"],
            ccAddresses: ["cc@example.com"],
            subject: "Test Subject",
            bodyText: "Hello world",
            bodyHTML: "<p>Hello world</p>",
            snippet: "Hello wor...",
            isRead: false,
            isStarred: true,
            receivedAt: Date(),
            hasUnsubscribeLink: true,
            unsubscribeURL: "https://example.com/unsub",
            parentFolderID: ""
        )

        XCTAssertEqual(dto.id, "msg-1")
        XCTAssertEqual(dto.threadID, "thread-1")
        XCTAssertEqual(dto.fromAddress, "sender@example.com")
        XCTAssertEqual(dto.toAddresses.count, 1)
        XCTAssertTrue(dto.hasUnsubscribeLink)
    }

    // MARK: - Mock Provider Tests

    func testMockProviderFetchMessages() async throws {
        let mock = MockEmailProvider()
        let dto = EmailMessageDTO(
            id: "m1", threadID: "t1", fromAddress: "a@b.com", fromName: "A",
            toAddresses: ["c@d.com"], ccAddresses: [], subject: "Hi",
            bodyText: "Hello", bodyHTML: "", snippet: "Hello",
            isRead: false, isStarred: false, receivedAt: Date(),
            hasUnsubscribeLink: false, unsubscribeURL: nil,
            parentFolderID: ""
        )
        mock.fetchMessagesResult = EmailFetchResult(messages: [dto], nextPageToken: "page2")

        let result = try await mock.fetchMessages(accessToken: "token", since: nil, pageToken: nil)
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertEqual(result.nextPageToken, "page2")
    }

    func testMockProviderActions() async throws {
        let mock = MockEmailProvider()
        try await mock.markRead(accessToken: "token", messageID: "m1", isRead: true)
        XCTAssertTrue(mock.markReadCalled)
        XCTAssertEqual(mock.markReadIsRead, true)

        try await mock.archive(accessToken: "token", messageID: "m1")
        XCTAssertTrue(mock.archiveCalled)

        try await mock.star(accessToken: "token", messageID: "m1")
        XCTAssertTrue(mock.starCalled)
    }

    func testMockProviderSendReply() async throws {
        let mock = MockEmailProvider()
        let data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Re: Hi", bodyText: "Reply", bodyHTML: ""
        )

        try await mock.send(accessToken: "token", data: data)
        XCTAssertTrue(mock.sendCalled)

        try await mock.reply(accessToken: "token", messageID: "m1", data: data)
        XCTAssertTrue(mock.replyCalled)
    }

    func testMockProviderThrowsOnError() async {
        let mock = MockEmailProvider()
        mock.shouldThrow = EmailProviderError.unauthorized

        do {
            _ = try await mock.fetchMessages(accessToken: "token", since: nil, pageToken: nil)
            XCTFail("Expected error")
        } catch {
            XCTAssertTrue(error is EmailProviderError)
        }
    }

    func testEmailProviderErrorDescriptions() {
        let unauthorized = EmailProviderError.unauthorized
        XCTAssertTrue(unauthorized.localizedDescription.contains("Authentication"))

        let apiError = EmailProviderError.apiError(404, "Not found")
        XCTAssertTrue(apiError.localizedDescription.contains("404"))

        let invalid = EmailProviderError.invalidResponse
        XCTAssertTrue(invalid.localizedDescription.contains("Invalid"))
    }

    @MainActor
    func testAutomationTriggerDedupePreventsDuplicateRuns() throws {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            AutomationRun.self,
            AutomationRunStep.self,
            AutomationTriggerReceipt.self
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)

        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-1", accountID: accountID)
        message.fromAddress = "alerts@acme.com"
        message.subject = "Security update"
        message.bodyText = "Important update"
        context.insert(message)

        let rule = EmailFilterRule(name: "Acme Alerts", action: .archive)
        rule.accountID = accountID
        rule.fromPattern = "%acme.com%"
        rule.isActive = true
        context.insert(rule)
        try context.save()

        let triggerService = AutomationTriggerService(modelContext: context)
        let firstCount = triggerService.evaluateNewMessage(message, triggerPhase: "delta_inbox_new")
        let secondCount = triggerService.evaluateNewMessage(message, triggerPhase: "delta_inbox_new")

        let runs = try context.fetch(FetchDescriptor<AutomationRun>())
        let receipts = try context.fetch(FetchDescriptor<AutomationTriggerReceipt>())
        XCTAssertEqual(firstCount, 1)
        XCTAssertEqual(secondCount, 0)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(receipts.count, 1)
    }

    @MainActor
    func testAutomationTriggerHonorsAccountScope() throws {
        let schema = Schema([
            EmailMessage.self,
            EmailFilterRule.self,
            AutomationRun.self,
            AutomationRunStep.self,
            AutomationTriggerReceipt.self
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)

        let accountA = UUID()
        let accountB = UUID()
        let message = EmailMessage(providerMessageID: "msg-2", accountID: accountA)
        message.fromAddress = "billing@vendor.com"
        message.subject = "Invoice"
        message.bodyText = "Invoice attached"
        context.insert(message)

        let matchingRule = EmailFilterRule(name: "Vendor Billing", action: .archive)
        matchingRule.accountID = accountA
        matchingRule.fromPattern = "%vendor.com%"
        matchingRule.isActive = true
        context.insert(matchingRule)

        let wrongAccountRule = EmailFilterRule(name: "Wrong Account Rule", action: .delete)
        wrongAccountRule.accountID = accountB
        wrongAccountRule.fromPattern = "%vendor.com%"
        wrongAccountRule.isActive = true
        context.insert(wrongAccountRule)
        try context.save()

        let triggerService = AutomationTriggerService(modelContext: context)
        _ = triggerService.evaluateNewMessage(message, triggerPhase: "legacy_sync")

        let runs = try context.fetch(FetchDescriptor<AutomationRun>())
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs.first?.accountID, accountA)
        XCTAssertEqual(runs.first?.ruleName, "Vendor Billing")
    }
}
