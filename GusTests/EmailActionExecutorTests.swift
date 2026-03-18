// GusTests/EmailActionExecutorTests.swift
import XCTest
import SwiftData
@testable import Gus

// Minimal mock provider for executor tests — distinct from MockEmailProvider in EmailSyncTests
final class ExecutorMockEmailProvider: EmailProviderProtocol, @unchecked Sendable {
    var supportsDeltaSync: Bool { false }
    var movedMessages: [(id: String, folderID: String)] = []
    var deletedMessages: [String] = []
    var archivedMessages: [String] = []

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        movedMessages.append((id: messageID, folderID: destinationFolderID))
        return messageID
    }
    func delete(accessToken: String, messageID: String) async throws { deletedMessages.append(messageID) }
    func archive(accessToken: String, messageID: String) async throws { archivedMessages.append(messageID) }
    func permanentDelete(accessToken: String, messageID: String) async throws { deletedMessages.append(messageID) }
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {}
    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult { fatalError() }
    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO { fatalError() }
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {}
    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult { fatalError() }
    func star(accessToken: String, messageID: String) async throws {}
    func send(accessToken: String, data: EmailComposeData) async throws {}
    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {}
    func getUserProfile(accessToken: String) async throws -> EmailUserProfile { fatalError() }
    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] { [:] }
    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] { [] }
    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {}
    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO { fatalError() }
}

@MainActor
final class EmailActionExecutorTests: XCTestCase {

    private func makeExecutor() throws -> (EmailActionExecutor, ExecutorMockEmailProvider, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, EmailFilterRule.self, configurations: config)
        let ctx = ModelContext(container)
        let provider = ExecutorMockEmailProvider()
        let executor = EmailActionExecutor(
            modelContext: ctx,
            provider: provider,
            accessToken: "test-token",
            accountID: UUID(),
            folderService: nil as EmailFolderService?
        )
        return (executor, provider, ctx)
    }

    func testBulkDeleteExecutes() async throws {
        let (executor, provider, _): (EmailActionExecutor, ExecutorMockEmailProvider, ModelContext) = try makeExecutor()
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1", "msg2"], action: .delete, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertEqual(provider.deletedMessages, ["msg1", "msg2"])
        XCTAssertEqual(result.affectedEmailIDs, ["msg1", "msg2"])
        XCTAssertTrue(result.canUndo)
    }

    func testBulkArchiveExecutes() async throws {
        let (executor, provider, _): (EmailActionExecutor, ExecutorMockEmailProvider, ModelContext) = try makeExecutor()
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1"], action: .archive, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertEqual(provider.archivedMessages, ["msg1"])
        XCTAssertTrue(result.canUndo)
    }

    func testCreateRuleInsertsEmailFilterRule() async throws {
        let (executor, _, ctx) = try makeExecutor()
        let spec = EmailRuleSpec(
            fromPattern: "%amazon.com%",
            senderDomain: "amazon.com",
            subjectPattern: "%sign in%",
            actionType: .move,
            targetLabel: "Junk",
            humanDescription: "Amazon sign-in → Junk"
        )
        let intent = EmailCommandIntent.createRule(spec: spec)
        let result = await executor.execute(intent, folderContext: "Inbox")
        let rules = try ctx.fetch(FetchDescriptor<EmailFilterRule>())
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0].senderDomain, "amazon.com")
        XCTAssertNotNil(result.ruleID)
        XCTAssertTrue(result.canUndo)
    }

    func testPermanentDeleteCannotUndo() async throws {
        let (executor, _, _) = try makeExecutor()
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1"], action: .permanentDelete, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertFalse(result.canUndo)
    }
}
