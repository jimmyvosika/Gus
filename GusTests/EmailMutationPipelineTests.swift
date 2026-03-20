import XCTest
import SwiftData
@testable import Gus

final class MutationPipelineMockProvider: EmailProviderProtocol, @unchecked Sendable {
    var supportsDeltaSync: Bool { false }
    var supportsMarkRead: Bool = true
    var supportsFlagging: Bool = true
    var supportsFolderMove: Bool = true
    var supportsPermanentDelete: Bool = true

    var archivedIDs: [String] = []
    var flagged: [(String, Bool)] = []
    var moved: [(String, String)] = []
    var permanentDeletedIDs: [String] = []
    /// When set, `archive` throws (exercises offline / failure fallback path).
    var archiveError: Error?

    func archive(accessToken: String, messageID: String) async throws {
        if let archiveError { throw archiveError }
        archivedIDs.append(messageID)
    }
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws { self.flagged.append((messageID, flagged)) }
    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        moved.append((messageID, destinationFolderID))
        return messageID
    }
    func delete(accessToken: String, messageID: String) async throws {}
    func permanentDelete(accessToken: String, messageID: String) async throws {
        permanentDeletedIDs.append(messageID)
    }
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {}
    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult { fatalError() }
    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO { fatalError() }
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
final class EmailMutationPipelineTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([EmailAccount.self, EmailMessage.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testValidatorBlocksUnsupportedCapability() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-1", accountID: accountID)
        context.insert(message)

        let provider = MutationPipelineMockProvider()
        provider.supportsFlagging = false
        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token", failureFallback: nil)
        }

        let outcome = await pipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: ["msg-1"],
                action: .setFlag(true),
                initiator: .ui,
                routeType: .manual,
                sourceTag: "test",
                automationRunID: nil,
                automationStepID: nil
            )
        )
        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(outcome.errorDetail.contains("supportsFlagging"))
    }

    func testArchiveGeneratesRollbackPayload() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-2", accountID: accountID)
        message.serverFolderID = "inbox-folder"
        context.insert(message)

        let provider = MutationPipelineMockProvider()
        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token", failureFallback: nil)
        }

        let outcome = await pipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: ["msg-2"],
                action: .archive,
                initiator: .automationEngine,
                routeType: .rule,
                sourceTag: "test",
                automationRunID: nil,
                automationStepID: nil
            )
        )
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(provider.archivedIDs, ["msg-2"])
        XCTAssertTrue(outcome.canRollback)
        XCTAssertEqual(outcome.rollbackPayload.first?.previousFolderID, "inbox-folder")
    }

    func testAccountScopeValidationRejectsMissingMessage() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let provider = MutationPipelineMockProvider()
        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token", failureFallback: nil)
        }

        let outcome = await pipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: ["does-not-exist"],
                action: .delete,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "test",
                automationRunID: nil,
                automationStepID: nil
            )
        )
        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(outcome.validationSummary.contains("out of scope"))
    }

    /// Integration-style: provider throws → pending action enqueued via `failureFallback` (same path as sync service resolver).
    func testProviderFailureEnqueuesPendingArchiveViaFallback() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-offline", accountID: accountID)
        message.serverFolderID = "inbox-folder"
        context.insert(message)

        var queued: [PendingEmailAction] = []
        let provider = MutationPipelineMockProvider()
        provider.archiveError = NSError(domain: "test", code: -1)

        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token") { pending in
                queued.append(pending)
            }
        }

        let outcome = await pipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: ["msg-offline"],
                action: .archive,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "integration_offline",
                automationRunID: nil,
                automationStepID: nil
            )
        )

        XCTAssertFalse(outcome.succeeded)
        XCTAssertEqual(queued.count, 1)
        XCTAssertEqual(queued[0].action, .archive)
        XCTAssertEqual(queued[0].providerMessageID, "msg-offline")
        XCTAssertEqual(queued[0].accountID, accountID)
        XCTAssertTrue(outcome.errorDetail.contains("msg-offline"))
    }

    // MARK: - Integration: Pending Action Replay

    func testPendingActionConversionToMutationRequest() throws {
        let accountID = UUID()
        let pending = PendingEmailAction(
            providerMessageID: "msg-pending",
            accountID: accountID,
            action: .archive,
            parameters: [:]
        )
        guard let request = pending.toMutationRequest() else {
            XCTFail("Failed to convert pending action")
            return
        }
        XCTAssertEqual(request.accountID, accountID)
        XCTAssertEqual(request.providerMessageIDs, ["msg-pending"])
        if case .archive = request.action {
            // Correct action type
        } else {
            XCTFail("Expected archive action")
        }
        XCTAssertEqual(request.initiator, .automationEngine)
        XCTAssertEqual(request.routeType, .rule)
        XCTAssertTrue(request.sourceTag.contains("pending_action_replay"))
    }

    func testPendingActionMoveConversionIncludesFolderID() throws {
        let accountID = UUID()
        let pending = PendingEmailAction(
            providerMessageID: "msg-move",
            accountID: accountID,
            action: .move,
            parameters: ["destinationFolderID": "target-folder-123"]
        )
        guard let request = pending.toMutationRequest() else {
            XCTFail("Failed to convert pending move action")
            return
        }
        if case .move(let dest) = request.action {
            if case .folderID(let folderID) = dest {
                XCTAssertEqual(folderID, "target-folder-123")
            } else {
                XCTFail("Expected folderID destination")
            }
        } else {
            XCTFail("Expected move action")
        }
    }

    func testPendingActionReplayThroughPipeline() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-replay", accountID: accountID)
        message.serverFolderID = "inbox"
        context.insert(message)

        let provider = MutationPipelineMockProvider()
        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token", failureFallback: nil)
        }

        let pending = PendingEmailAction(
            providerMessageID: "msg-replay",
            accountID: accountID,
            action: .archive,
            parameters: [:]
        )
        guard let request = pending.toMutationRequest() else {
            XCTFail("Conversion failed")
            return
        }

        let outcome = await pipeline.execute(request)
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(provider.archivedIDs, ["msg-replay"])
        XCTAssertTrue(outcome.traceLines.contains { $0.contains("pending_action_replay") })
    }

    // MARK: - Integration: Permanent Delete

    func testPermanentDeleteThroughPipeline() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-destroy", accountID: accountID)
        context.insert(message)

        let provider = MutationPipelineMockProvider()
        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token", failureFallback: nil)
        }

        let outcome = await pipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: ["msg-destroy"],
                action: .permanentDelete,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "test_permanent_delete",
                automationRunID: nil,
                automationStepID: nil
            )
        )

        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(provider.permanentDeletedIDs, ["msg-destroy"])
        XCTAssertTrue(outcome.traceLines.contains { $0.contains("test_permanent_delete") })
    }

    // MARK: - Integration: Delta Sync Auto-Move

    func testDeltaSyncAutoMoveThroughPipeline() async throws {
        let context = try makeContext()
        let accountID = UUID()
        let message = EmailMessage(providerMessageID: "msg-auto", accountID: accountID)
        message.serverFolderID = "inbox"
        context.insert(message)

        let provider = MutationPipelineMockProvider()
        let pipeline = EmailMutationPipeline(modelContext: context, folderService: nil) { _ in
            EmailMutationProviderContext(provider: provider, accessToken: "token", failureFallback: nil)
        }

        let outcome = await pipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: ["msg-auto"],
                action: .move(.folderID("gus-newsletters")),
                initiator: .automationEngine,
                routeType: .rule,
                sourceTag: "delta_sync_auto_move_newsletters_autonomous",
                automationRunID: nil,
                automationStepID: nil
            )
        )

        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(provider.moved.count, 1)
        XCTAssertEqual(provider.moved[0].0, "msg-auto")
        XCTAssertEqual(provider.moved[0].1, "gus-newsletters")
        XCTAssertTrue(outcome.traceLines.contains { $0.contains("delta_sync_auto_move") })
    }

    // MARK: - Trust UX helper tests

    func testConfidenceBandLabels() {
        XCTAssertEqual(EmailCommandBarViewModel.confidenceBandLabel(for: 0.2), "Low")
        XCTAssertEqual(EmailCommandBarViewModel.confidenceBandLabel(for: 0.6), "Medium")
        XCTAssertEqual(EmailCommandBarViewModel.confidenceBandLabel(for: 0.9), "High")
    }

    func testAttributionMapperTreatsSyncTagsAsSyncPolicy() {
        let attr = EmailAttributionMapper.attribution(
            actorType: "automationEngine",
            routeType: "rule",
            sourceTag: "pending_action_replay_archive",
            routingMethod: ""
        )
        XCTAssertEqual(attr.source, .syncPolicy)
        XCTAssertEqual(attr.sourceLabel, "Sync policy")
    }

    func testIntentPreviewLinesMarksDestructiveActions() {
        let intents: [EmailCommandIntent] = [
            .bulkAction(emailIDs: ["m1", "m2"], action: .delete, excludeIDs: []),
            .bulkAction(emailIDs: ["m3"], action: .moveToFolder(name: "Newsletters"), excludeIDs: [])
        ]
        let lines = EmailCommandBarViewModel.previewLines(for: intents)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "Delete")
        XCTAssertTrue(lines[0].isDestructive)
        XCTAssertEqual(lines[1].text, "Move to Newsletters")
        XCTAssertFalse(lines[1].isDestructive)
        XCTAssertEqual(EmailCommandBarViewModel.affectedIDs(for: intents), ["m1", "m2", "m3"])
    }
}
