import Foundation
import SwiftData

@MainActor
final class AutomationRuleEngine {
    private let modelContext: ModelContext
    private let planner: AutomationPlanner
    private let executor: AutomationExecutor

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.planner = AutomationPlanner(modelContext: modelContext)
        self.executor = AutomationExecutor(modelContext: modelContext)
    }

    @discardableResult
    func createPendingRun(for rule: EmailFilterRule, accountID: UUID) -> UUID {
        let plan = planner.planForRule(rule, accountID: accountID)
        return executor.persistPendingPlan(
            plan,
            accountID: accountID,
            ruleID: rule.id,
            triggerMessage: nil,
            triggerReason: "Manual rule run"
        )
    }

    @discardableResult
    func createPendingRun(for message: EmailMessage, rule: EmailFilterRule, triggerPhase: String) -> UUID? {
        guard let plan = planner.planForMessage(message, rule: rule) else { return nil }
        return executor.persistPendingPlan(
            plan,
            accountID: message.accountID,
            ruleID: rule.id,
            triggerMessage: message,
            triggerReason: "Triggered during \(triggerPhase)"
        )
    }
}
