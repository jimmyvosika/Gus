import Foundation
import SwiftData

@MainActor
final class AutomationTriggerService {
    private let modelContext: ModelContext
    private let ruleEngine: AutomationRuleEngine

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.ruleEngine = AutomationRuleEngine(modelContext: modelContext)
    }

    @discardableResult
    func evaluateNewMessage(_ message: EmailMessage, triggerPhase: String) -> Int {
        let rules = activeRules(for: message.accountID)
        guard !rules.isEmpty else { return 0 }

        var createdCount = 0
        for rule in rules {
            if hasReceipt(
                accountID: message.accountID,
                providerMessageID: message.providerMessageID,
                ruleID: rule.id,
                triggerPhase: triggerPhase
            ) {
                continue
            }
            guard rule.matches(from: message.fromAddress, subject: message.subject, body: message.bodyText) else {
                continue
            }
            guard let runID = ruleEngine.createPendingRun(for: message, rule: rule, triggerPhase: triggerPhase) else {
                continue
            }
            persistReceipt(
                accountID: message.accountID,
                providerMessageID: message.providerMessageID,
                ruleID: rule.id,
                triggerPhase: triggerPhase,
                runID: runID
            )
            createdCount += 1
        }

        if createdCount > 0 {
            try? modelContext.save()
            NotificationCenter.default.post(name: .automationRunsDidChange, object: nil)
        }
        return createdCount
    }

    private func activeRules(for accountID: UUID) -> [EmailFilterRule] {
        let descriptor = FetchDescriptor<EmailFilterRule>(
            sortBy: [SortDescriptor(\.priority, order: .forward)]
        )
        let allRules = (try? modelContext.fetch(descriptor)) ?? []
        return allRules.filter { rule in
            rule.isActive && (rule.accountID == nil || rule.accountID == accountID)
        }
    }

    private func hasReceipt(
        accountID: UUID,
        providerMessageID: String,
        ruleID: UUID,
        triggerPhase: String
    ) -> Bool {
        let descriptor = FetchDescriptor<AutomationTriggerReceipt>()
        let receipts = (try? modelContext.fetch(descriptor)) ?? []
        return receipts.contains {
            $0.accountID == accountID &&
            $0.providerMessageID == providerMessageID &&
            $0.ruleID == ruleID &&
            $0.triggerPhase == triggerPhase
        }
    }

    private func persistReceipt(
        accountID: UUID,
        providerMessageID: String,
        ruleID: UUID,
        triggerPhase: String,
        runID: UUID
    ) {
        let receipt = AutomationTriggerReceipt()
        receipt.accountID = accountID
        receipt.providerMessageID = providerMessageID
        receipt.ruleID = ruleID
        receipt.triggerPhase = triggerPhase
        receipt.runID = runID
        receipt.createdAt = Date()
        modelContext.insert(receipt)
    }
}
