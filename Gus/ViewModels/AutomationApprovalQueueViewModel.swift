import Foundation
import SwiftData

@Observable
@MainActor
final class AutomationApprovalQueueViewModel {
    private let modelContext: ModelContext
    private let executor: AutomationExecutor
    private let syncService: EmailSyncService

    var runs: [AutomationRun] = []
    var selectedAccountID: UUID? = nil
    var isProcessing = false

    init(modelContext: ModelContext, syncService: EmailSyncService) {
        self.modelContext = modelContext
        self.executor = AutomationExecutor(modelContext: modelContext)
        self.syncService = syncService
    }

    func refresh() {
        let descriptor = FetchDescriptor<AutomationRun>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let filtered = all.filter { run in
            if let selectedAccountID, run.accountID != selectedAccountID {
                return false
            }
            return true
        }
        runs = filtered
    }

    var pendingRuns: [AutomationRun] {
        runs.filter { $0.status == .awaitingApproval || $0.status == .approved }
    }

    var recentRuns: [AutomationRun] {
        runs.filter { $0.status == .executing || $0.status == .completed || $0.status == .failed || $0.status == .rolledBack || $0.status == .rejected }
    }

    var pendingApprovalCount: Int {
        pendingRuns.count
    }

    func steps(for run: AutomationRun) -> [AutomationRunStep] {
        executor.stepsForRun(run.id)
    }

    func accountLabel(for accountID: UUID) -> String {
        let descriptor = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
        if let account = try? modelContext.fetch(descriptor).first {
            return account.emailAddress
        }
        return "Account \(String(accountID.uuidString.prefix(6)))"
    }

    func approve(_ run: AutomationRun) async {
        guard !isProcessing else { return }
        isProcessing = true
        executor.approveRun(run)
        await executor.executeApprovedRun(run, syncService: syncService)
        isProcessing = false
        NotificationCenter.default.post(name: .automationRunsDidChange, object: nil)
        refresh()
    }

    func reject(_ run: AutomationRun) {
        executor.rejectRun(run)
        NotificationCenter.default.post(name: .automationRunsDidChange, object: nil)
        refresh()
    }

    func approveStep(_ step: AutomationRunStep, in run: AutomationRun) async {
        guard !isProcessing else { return }
        executor.approveStep(step)
        if run.status == .approved {
            isProcessing = true
            await executor.executeApprovedRun(run, syncService: syncService)
            isProcessing = false
        }
        NotificationCenter.default.post(name: .automationRunsDidChange, object: nil)
        refresh()
    }

    func rejectStep(_ step: AutomationRunStep) {
        executor.rejectStep(step)
        NotificationCenter.default.post(name: .automationRunsDidChange, object: nil)
        refresh()
    }

    func rollback(_ run: AutomationRun) async {
        guard !isProcessing else { return }
        isProcessing = true
        await executor.rollbackRun(run, syncService: syncService)
        isProcessing = false
        NotificationCenter.default.post(name: .automationRunsDidChange, object: nil)
        refresh()
    }
}
