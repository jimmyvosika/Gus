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

    private func makeExecutor() throws -> (EmailActionExecutor, ExecutorMockEmailProvider, ModelContext, UUID) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, EmailFilterRule.self, EmailMessage.self, configurations: config)
        let ctx = ModelContext(container)
        let provider = ExecutorMockEmailProvider()
        let accountID = UUID()
        let executor = EmailActionExecutor(
            modelContext: ctx,
            provider: provider,
            accessToken: "test-token",
            accountID: accountID,
            folderService: nil as EmailFolderService?
        )
        return (executor, provider, ctx, accountID)
    }

    func testBulkDeleteExecutes() async throws {
        let (executor, provider, context, accountID): (EmailActionExecutor, ExecutorMockEmailProvider, ModelContext, UUID) = try makeExecutor()
        let m1 = EmailMessage(providerMessageID: "msg1", accountID: accountID)
        let m2 = EmailMessage(providerMessageID: "msg2", accountID: accountID)
        m1.serverFolderID = "inbox"
        m2.serverFolderID = "inbox"
        context.insert(m1)
        context.insert(m2)
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1", "msg2"], action: .delete, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertEqual(provider.deletedMessages, ["msg1", "msg2"])
        XCTAssertEqual(result.affectedEmailIDs, ["msg1", "msg2"])
        XCTAssertTrue(result.canUndo)
    }

    func testBulkArchiveExecutes() async throws {
        let (executor, provider, context, accountID): (EmailActionExecutor, ExecutorMockEmailProvider, ModelContext, UUID) = try makeExecutor()
        let message = EmailMessage(providerMessageID: "msg1", accountID: accountID)
        message.serverFolderID = "inbox"
        context.insert(message)
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1"], action: .archive, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertEqual(provider.archivedMessages, ["msg1"])
        XCTAssertTrue(result.canUndo)
    }

    func testCreateRuleInsertsEmailFilterRule() async throws {
        let (executor, _, ctx, _) = try makeExecutor()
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
        let (executor, _, context, accountID) = try makeExecutor()
        context.insert(EmailMessage(providerMessageID: "msg1", accountID: accountID))
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1"], action: .permanentDelete, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertFalse(result.canUndo)
    }
}

@MainActor
final class AutomationExecutorLifecycleTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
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
        return ModelContext(container)
    }

    private func makeSyncService(context: ModelContext) -> EmailSyncService {
        EmailSyncService(modelContext: context, oauthService: OAuthService())
    }

    func testPersistedLifecycleTransitions() throws {
        let context = try makeContext()
        let executor = AutomationExecutor(modelContext: context)
        let accountID = UUID()

        let plan = AutomationPlan(
            ruleName: "Archive Notifications",
            summary: "1 action",
            riskSummary: "Low risk",
            steps: [
                AutomationPlannedStep(
                    ruleID: UUID(),
                    accountID: accountID,
                    providerMessageID: "msg-1",
                    threadID: "thread-1",
                    action: .archive,
                    canUndo: false,
                    isDestructive: true,
                    previousFolderID: "inbox"
                )
            ]
        )

        let runID = executor.persistPendingPlan(
            plan,
            accountID: accountID,
            ruleID: nil,
            triggerMessage: nil,
            triggerReason: "test"
        )
        let run = try XCTUnwrap(try context.fetch(FetchDescriptor<AutomationRun>()).first(where: { $0.id == runID }))
        XCTAssertEqual(run.status, .awaitingApproval)

        executor.approveRun(run)
        XCTAssertEqual(run.status, .approved)

        executor.rejectRun(run)
        XCTAssertEqual(run.status, .rejected)
    }

    func testExecuteApprovedRunBlocksMalformedStepPayload() async throws {
        let context = try makeContext()
        let executor = AutomationExecutor(modelContext: context)
        let syncService = makeSyncService(context: context)
        let accountID = UUID()

        let account = EmailAccount(emailAddress: "user@outlook.com", provider: .outlook)
        account.id = accountID
        account.accessTokenData = "token".data(using: .utf8)
        context.insert(account)

        let message = EmailMessage(providerMessageID: "msg-malformed", accountID: accountID)
        context.insert(message)

        let run = AutomationRun()
        run.accountID = accountID
        run.status = .approved
        context.insert(run)

        let step = AutomationRunStep()
        step.runID = run.id
        step.accountID = accountID
        step.providerMessageID = message.providerMessageID
        step.actionType = "moveToFolder" // destination missing => invalid payload
        step.status = .approved
        context.insert(step)
        try context.save()

        await executor.executeApprovedRun(run, syncService: syncService)
        XCTAssertEqual(run.status, .failed)
        XCTAssertEqual(step.status, .failed)
        XCTAssertFalse(step.errorDetail.isEmpty)
    }

    func testRollbackOnlyRunsWhenUndoSupported() async throws {
        let context = try makeContext()
        let executor = AutomationExecutor(modelContext: context)
        let syncService = makeSyncService(context: context)
        let accountID = UUID()

        let run = AutomationRun()
        run.accountID = accountID
        run.status = .completed
        context.insert(run)

        let step = AutomationRunStep()
        step.runID = run.id
        step.accountID = accountID
        step.providerMessageID = "msg-rollback"
        step.status = .completed
        step.canUndo = false
        context.insert(step)
        try context.save()

        await executor.rollbackRun(run, syncService: syncService)
        XCTAssertEqual(run.status, .completed)
        XCTAssertEqual(step.status, .completed)
    }
}
