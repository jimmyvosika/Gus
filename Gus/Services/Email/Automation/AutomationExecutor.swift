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
                let action = try parseAction(step: step)
                let pipeline = makeMutationPipeline(syncService: syncService)
                let request = EmailMutationRequest(
                    accountID: step.accountID,
                    providerMessageIDs: [step.providerMessageID],
                    action: action,
                    initiator: .automationEngine,
                    routeType: .rule,
                    sourceTag: "automation_executor",
                    automationRunID: run.id,
                    automationStepID: step.id
                )
                step.status = .executing
                step.startedAt = Date()
                step.updatedAt = Date()
                let outcome = await pipeline.execute(request)

                if outcome.succeeded {
                    step.status = .completed
                    step.completedAt = Date()
                    step.updatedAt = Date()
                    step.canUndo = outcome.canRollback
                    if let rollback = outcome.rollbackPayload.first {
                        step.previousFolderID = rollback.previousFolderID
                        if let firstAffected = outcome.affectedMessageIDs.first {
                            step.providerMessageID = firstAffected
                        }
                    }
                    step.traceSummary = outcome.traceLines.joined(separator: " | ")
                    appendTrace("Step completed: \(outcome.validationSummary)", to: run)
                } else {
                    throw AutomationExecutorError.invalidPayload(
                        outcome.errorDetail.isEmpty ? outcome.validationSummary : outcome.errorDetail
                    )
                }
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
        let pipeline = makeMutationPipeline(syncService: syncService)

        for step in rollbackCandidates {
            guard !step.previousFolderID.isEmpty else {
                continue
            }
            let request = EmailMutationRequest(
                accountID: step.accountID,
                providerMessageIDs: [step.providerMessageID],
                action: .move(.folderID(step.previousFolderID)),
                initiator: .automationEngine,
                routeType: .rule,
                sourceTag: "automation_rollback",
                automationRunID: run.id,
                automationStepID: step.id
            )
            let outcome = await pipeline.execute(request)
            if outcome.succeeded {
                step.status = .rolledBack
                step.rolledBackAt = Date()
                step.updatedAt = Date()
                if let firstAffected = outcome.affectedMessageIDs.first {
                    step.providerMessageID = firstAffected
                }
                step.traceSummary = "Rolled back to previous folder."
            } else {
                step.errorDetail = "Rollback failed: \(outcome.errorDetail)"
                step.updatedAt = Date()
                run.status = .failed
                run.failedAt = Date()
                run.updatedAt = Date()
                run.errorDetail = "Rollback failed for step \(step.id.uuidString): \(outcome.errorDetail)"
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

    private func parseAction(step: AutomationRunStep) throws -> EmailMutationRequest.Action {
        switch step.actionType {
        case "archive":
            return .archive
        case "delete":
            return .delete
        case "permanentDelete":
            return .permanentDelete
        case "markRead":
            return .markRead(true)
        case "moveToFolder":
            guard !step.destinationFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AutomationExecutorError.invalidPayload("Move action missing destination folder.")
            }
            return .move(.folderName(step.destinationFolder))
        default:
            throw AutomationExecutorError.invalidPayload("Unsupported action type \(step.actionType).")
        }
    }

    private func runForID(_ runID: UUID) -> AutomationRun? {
        let descriptor = FetchDescriptor<AutomationRun>(
            predicate: #Predicate { $0.id == runID }
        )
        return try? modelContext.fetch(descriptor).first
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

    private func makeMutationPipeline(syncService: EmailSyncService) -> EmailMutationPipeline {
        EmailMutationPipeline(
            modelContext: modelContext,
            folderService: syncService.folderService
        ) { [weak self] accountID in
            guard let self else { return nil }
            let descriptor = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
            guard let account = try? self.modelContext.fetch(descriptor).first,
                  let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
                return nil
            }
            return EmailMutationProviderContext(
                provider: syncService.providerFor(account),
                accessToken: token,
                failureFallback: { [weak syncService] action in
                    syncService?.queueAction(action)
                }
            )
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
