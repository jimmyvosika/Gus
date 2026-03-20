import Foundation
import SwiftData

@MainActor
final class AutomationExecutor {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func persistPendingPlan(
        _ plan: AutomationPlan,
        accountID: UUID,
        ruleID: UUID?,
        triggerMessage: EmailMessage?,
        triggerReason: String
    ) -> UUID {
        let run = AutomationRun()
        run.accountID = accountID
        run.ruleID = ruleID
        run.ruleName = plan.ruleName
        run.triggerProviderMessageID = triggerMessage?.providerMessageID ?? ""
        run.triggerThreadID = triggerMessage?.threadID ?? ""
        run.triggerReason = triggerReason
        run.summary = plan.summary
        run.riskSummary = plan.riskSummary
        run.status = .pending
        run.updatedAt = Date()
        appendTrace("Run created with \(plan.steps.count) step(s)", to: run)
        run.status = .awaitingApproval
        modelContext.insert(run)

        for plannedStep in plan.steps {
            let step = AutomationRunStep()
            step.runID = run.id
            step.accountID = plannedStep.accountID
            step.providerMessageID = plannedStep.providerMessageID
            step.threadID = plannedStep.threadID
            step.actionType = actionTypeName(plannedStep.action)
            if case let .moveToFolder(name) = plannedStep.action {
                step.destinationFolder = name
            }
            step.previousFolderID = plannedStep.previousFolderID
            step.isDestructive = plannedStep.isDestructive
            step.canUndo = plannedStep.canUndo
            step.status = .awaitingApproval
            step.updatedAt = Date()
            modelContext.insert(step)
        }

        try? modelContext.save()
        return run.id
    }

    func approveRun(_ run: AutomationRun) {
        guard run.status == .awaitingApproval || run.status == .pending else { return }
        run.status = .approved
        run.approvedAt = Date()
        run.updatedAt = Date()
        let steps = stepsForRun(run.id)
        for step in steps where step.status == .awaitingApproval || step.status == .pending {
            step.status = .approved
            step.approvedAt = Date()
            step.updatedAt = Date()
        }
        appendTrace("Run approved", to: run)
        try? modelContext.save()
    }

    func rejectRun(_ run: AutomationRun) {
        guard run.status == .awaitingApproval || run.status == .pending || run.status == .approved else { return }
        run.status = .rejected
        run.rejectedAt = Date()
        run.updatedAt = Date()
        let steps = stepsForRun(run.id)
        for step in steps where step.status == .awaitingApproval || step.status == .pending || step.status == .approved {
            step.status = .rejected
            step.rejectedAt = Date()
            step.updatedAt = Date()
        }
        appendTrace("Run rejected", to: run)
        try? modelContext.save()
    }

    func approveStep(_ step: AutomationRunStep) {
        guard step.status == .awaitingApproval || step.status == .pending else { return }
        step.status = .approved
        step.approvedAt = Date()
        step.updatedAt = Date()
        if let run = runForID(step.runID), run.status == .awaitingApproval || run.status == .pending {
            run.status = .approved
            run.approvedAt = Date()
            run.updatedAt = Date()
        }
        try? modelContext.save()
    }

    func rejectStep(_ step: AutomationRunStep) {
        guard step.status == .awaitingApproval || step.status == .pending || step.status == .approved else { return }
        step.status = .rejected
        step.rejectedAt = Date()
        step.updatedAt = Date()
        if let run = runForID(step.runID) {
            run.updatedAt = Date()
            if stepsForRun(run.id).allSatisfy({ $0.status == .rejected }) {
                run.status = .rejected
                run.rejectedAt = Date()
            }
        }
        try? modelContext.save()
    }

    func stepsForRun(_ runID: UUID) -> [AutomationRunStep] {
        let descriptor = FetchDescriptor<AutomationRunStep>(
            predicate: #Predicate { $0.runID == runID },
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func executeApprovedRun(_ run: AutomationRun, syncService: EmailSyncService) async {
        let allSteps = stepsForRun(run.id)
        let approvedSteps = allSteps.filter { $0.status == .approved }
        guard !approvedSteps.isEmpty else {
            run.status = .failed
            run.failedAt = Date()
            run.updatedAt = Date()
            run.errorDetail = "No approved steps to execute."
            appendTrace("Execution blocked: no approved steps", to: run)
            try? modelContext.save()
            return
        }

        run.status = .executing
        run.startedAt = Date()
        run.updatedAt = Date()
        appendTrace("Executing \(approvedSteps.count) approved step(s)", to: run)
        try? modelContext.save()

        for step in approvedSteps {
            do {
                let validated = try validate(step: step, run: run, syncService: syncService)
                step.status = .executing
                step.startedAt = Date()
                step.updatedAt = Date()

                let trace = try await executeValidatedStep(validated, syncService: syncService)
                step.status = .completed
                step.completedAt = Date()
                step.updatedAt = Date()
                step.traceSummary = trace
                appendTrace("Step completed: \(trace)", to: run)
            } catch {
                step.status = .failed
                step.failedAt = Date()
                step.updatedAt = Date()
                step.errorDetail = error.localizedDescription
                run.status = .failed
                run.failedAt = Date()
                run.updatedAt = Date()
                run.errorDetail = error.localizedDescription
                appendTrace("Step failed: \(error.localizedDescription)", to: run)
                try? modelContext.save()
                return
            }
        }

        run.status = .completed
        run.completedAt = Date()
        run.updatedAt = Date()
        appendTrace("Run completed", to: run)
        try? modelContext.save()
    }

    func rollbackRun(_ run: AutomationRun, syncService: EmailSyncService) async {
        guard run.status == .completed else { return }
        let rollbackCandidates = stepsForRun(run.id).reversed().filter { $0.status == .completed && $0.canUndo }
        guard !rollbackCandidates.isEmpty else { return }

        for step in rollbackCandidates {
            do {
                try await rollback(step: step, syncService: syncService)
                step.status = .rolledBack
                step.rolledBackAt = Date()
                step.updatedAt = Date()
                step.traceSummary = "Rolled back to previous folder."
            } catch {
                step.errorDetail = "Rollback failed: \(error.localizedDescription)"
                step.updatedAt = Date()
                run.status = .failed
                run.failedAt = Date()
                run.updatedAt = Date()
                run.errorDetail = "Rollback failed for step \(step.id.uuidString): \(error.localizedDescription)"
                appendTrace(run.errorDetail, to: run)
                try? modelContext.save()
                return
            }
        }
        run.status = .rolledBack
        run.rolledBackAt = Date()
        run.updatedAt = Date()
        appendTrace("Run rolled back", to: run)
        try? modelContext.save()
    }

    private struct ValidatedStepContext {
        let step: AutomationRunStep
        let message: EmailMessage
        let account: EmailAccount
        let action: BulkEmailAction
    }

    private func validate(step: AutomationRunStep, run: AutomationRun, syncService: EmailSyncService) throws -> ValidatedStepContext {
        guard step.accountID == run.accountID else {
            throw AutomationExecutorError.invalidPayload("Step account does not match run account.")
        }
        guard !step.providerMessageID.isEmpty else {
            throw AutomationExecutorError.invalidPayload("Step is missing provider message ID.")
        }
        guard let message = fetchMessage(accountID: step.accountID, providerMessageID: step.providerMessageID) else {
            throw AutomationExecutorError.invalidPayload("Message not found for provider ID \(step.providerMessageID).")
        }
        let action = try parseAction(step: step)
        let accountID = step.accountID
        let accountDesc = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
        guard let account = try? modelContext.fetch(accountDesc).first else {
            throw AutomationExecutorError.invalidPayload("Account not found for automation step.")
        }
        let provider = syncService.providerFor(account)
        if case .markRead = action, !provider.supportsMarkRead {
            throw AutomationExecutorError.unsupportedAction("Provider does not support markRead.")
        }
        if case .moveToFolder = action, !provider.supportsFolderMove {
            throw AutomationExecutorError.unsupportedAction("Provider does not support folder moves.")
        }
        if case .permanentDelete = action, !provider.supportsPermanentDelete {
            throw AutomationExecutorError.unsupportedAction("Provider does not support permanent delete.")
        }
        return ValidatedStepContext(step: step, message: message, account: account, action: action)
    }

    private func parseAction(step: AutomationRunStep) throws -> BulkEmailAction {
        switch step.actionType {
        case "archive":
            return .archive
        case "delete":
            return .delete
        case "permanentDelete":
            return .permanentDelete
        case "markRead":
            return .markRead
        case "moveToFolder":
            guard !step.destinationFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AutomationExecutorError.invalidPayload("Move action missing destination folder.")
            }
            return .moveToFolder(name: step.destinationFolder)
        default:
            throw AutomationExecutorError.invalidPayload("Unsupported action type \(step.actionType).")
        }
    }

    private func executeValidatedStep(_ context: ValidatedStepContext, syncService: EmailSyncService) async throws -> String {
        guard let token = context.account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw AutomationExecutorError.invalidPayload("Missing access token for automation execution.")
        }
        let provider = syncService.providerFor(context.account)

        switch context.action {
        case .archive:
            try await provider.archive(accessToken: token, messageID: context.message.providerMessageID)
            return "Archived message \(context.message.providerMessageID)"
        case .delete:
            try await provider.delete(accessToken: token, messageID: context.message.providerMessageID)
            return "Deleted message \(context.message.providerMessageID)"
        case .permanentDelete:
            try await provider.permanentDelete(accessToken: token, messageID: context.message.providerMessageID)
            return "Permanently deleted message \(context.message.providerMessageID)"
        case .markRead:
            try await provider.markRead(accessToken: token, messageID: context.message.providerMessageID, isRead: true)
            context.message.isRead = true
            return "Marked message \(context.message.providerMessageID) as read"
        case .moveToFolder(let destination):
            guard let folderService = syncService.folderService,
                  let destinationFolderID = resolveFolderID(name: destination, accountID: context.account.id, folderService: folderService) else {
                throw AutomationExecutorError.invalidPayload("Could not resolve destination folder '\(destination)'.")
            }
            let oldID = context.message.providerMessageID
            let newID = try await provider.moveMessage(
                accessToken: token,
                messageID: oldID,
                destinationFolderID: destinationFolderID
            )
            context.step.previousFolderID = context.message.serverFolderID
            context.message.serverFolderID = destinationFolderID
            if newID != oldID {
                context.message.providerMessageID = newID
                context.step.providerMessageID = newID
            }
            return "Moved message \(oldID) to \(destination)"
        }
    }

    private func rollback(step: AutomationRunStep, syncService: EmailSyncService) async throws {
        guard !step.previousFolderID.isEmpty else {
            throw AutomationExecutorError.rollbackUnavailable("Step has no reversible folder context.")
        }
        let accountID = step.accountID
        let accountDesc = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
        guard let account = try? modelContext.fetch(accountDesc).first,
              let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }),
              let message = fetchMessage(accountID: accountID, providerMessageID: step.providerMessageID) else {
            throw AutomationExecutorError.rollbackUnavailable("Rollback context is missing account or message state.")
        }
        let provider = syncService.providerFor(account)
        let currentID = message.providerMessageID
        let newID = try await provider.moveMessage(
            accessToken: token,
            messageID: currentID,
            destinationFolderID: step.previousFolderID
        )
        message.serverFolderID = step.previousFolderID
        if newID != currentID {
            message.providerMessageID = newID
            step.providerMessageID = newID
        }
    }

    private func fetchMessage(accountID: UUID, providerMessageID: String) -> EmailMessage? {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.accountID == accountID && $0.providerMessageID == providerMessageID
            }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func runForID(_ runID: UUID) -> AutomationRun? {
        let descriptor = FetchDescriptor<AutomationRun>(
            predicate: #Predicate { $0.id == runID }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func resolveFolderID(name: String, accountID: UUID, folderService: EmailFolderService) -> String? {
        let normalized = name.lowercased()
        let folders = folderService.foldersForAccount(accountID)
        if let direct = folders.first(where: { $0.displayName.lowercased() == normalized }) {
            return direct.folderID
        }
        if let byWellKnown = folders.first(where: { !$0.wellKnownName.isEmpty && $0.wellKnownName.lowercased() == normalized }) {
            return byWellKnown.folderID
        }
        return nil
    }

    private func appendTrace(_ line: String, to run: AutomationRun) {
        var lines = run.traceLines
        lines.append("\(Date().formatted(.iso8601)) \(line)")
        run.traceLines = lines
    }

    private func actionTypeName(_ action: BulkEmailAction) -> String {
        switch action {
        case .archive: return "archive"
        case .delete: return "delete"
        case .permanentDelete: return "permanentDelete"
        case .markRead: return "markRead"
        case .moveToFolder: return "moveToFolder"
        }
    }
}

enum AutomationExecutorError: LocalizedError {
    case invalidPayload(String)
    case unsupportedAction(String)
    case rollbackUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .invalidPayload(let message),
             .unsupportedAction(let message),
             .rollbackUnavailable(let message):
            return message
        }
    }
}
