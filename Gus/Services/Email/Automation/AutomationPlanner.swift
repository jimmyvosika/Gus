import Foundation
import SwiftData

struct AutomationPlannedStep: Sendable {
    let ruleID: UUID
    let accountID: UUID
    let providerMessageID: String
    let threadID: String
    let action: BulkEmailAction
    let canUndo: Bool
    let isDestructive: Bool
    let previousFolderID: String
}

struct AutomationPlan: Sendable {
    let ruleName: String
    let summary: String
    let riskSummary: String
    let steps: [AutomationPlannedStep]
}

@MainActor
final class AutomationPlanner {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func planForRule(_ rule: EmailFilterRule, accountID: UUID, limit: Int = 50) -> AutomationPlan {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { $0.accountID == accountID && !$0.isArchived },
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        let messages = (try? modelContext.fetch(descriptor)) ?? []
        let matched = messages.filter { message in
            rule.matches(from: message.fromAddress, subject: message.subject, body: message.bodyText)
        }
        let limited = Array(matched.prefix(limit))
        let plannedAction: BulkEmailAction = switch rule.action {
        case .archive: .archive
        case .delete: .delete
        case .markRead: .markRead
        case .move: .moveToFolder(name: rule.targetLabel.isEmpty ? "archive" : rule.targetLabel)
        case .label, .star: .archive
        }
        let steps: [AutomationPlannedStep] = limited.map {
            let isDestructive = Self.isDestructiveAction(plannedAction)
            return AutomationPlannedStep(
                ruleID: rule.id,
                accountID: $0.accountID,
                providerMessageID: $0.providerMessageID,
                threadID: $0.threadID,
                action: plannedAction,
                canUndo: Self.isReversibleAction(plannedAction),
                isDestructive: isDestructive,
                previousFolderID: $0.serverFolderID
            )
        }
        let riskSummary = steps.contains(where: \.isDestructive) ? "Contains destructive actions" : "Low risk"
        return AutomationPlan(
            ruleName: rule.name,
            summary: "Plan includes \(steps.count) email action(s)",
            riskSummary: riskSummary,
            steps: steps
        )
    }

    func planForMessage(_ message: EmailMessage, rule: EmailFilterRule) -> AutomationPlan? {
        guard message.accountID == (rule.accountID ?? message.accountID),
              rule.isActive,
              rule.matches(from: message.fromAddress, subject: message.subject, body: message.bodyText) else {
            return nil
        }

        let plannedAction: BulkEmailAction = switch rule.action {
        case .archive: .archive
        case .delete: .delete
        case .markRead: .markRead
        case .move: .moveToFolder(name: rule.targetLabel.isEmpty ? "archive" : rule.targetLabel)
        case .label, .star: .archive
        }

        let plannedStep = AutomationPlannedStep(
            ruleID: rule.id,
            accountID: message.accountID,
            providerMessageID: message.providerMessageID,
            threadID: message.threadID,
            action: plannedAction,
            canUndo: Self.isReversibleAction(plannedAction),
            isDestructive: Self.isDestructiveAction(plannedAction),
            previousFolderID: message.serverFolderID
        )
        return AutomationPlan(
            ruleName: rule.name,
            summary: "Triggered by \(message.fromName.isEmpty ? message.fromAddress : message.fromName): \(message.subject)",
            riskSummary: plannedStep.isDestructive ? "Contains destructive actions" : "Low risk",
            steps: [plannedStep]
        )
    }

    private static func isDestructiveAction(_ action: BulkEmailAction) -> Bool {
        switch action {
        case .delete, .permanentDelete, .archive:
            return true
        case .moveToFolder, .markRead:
            return false
        }
    }

    private static func isReversibleAction(_ action: BulkEmailAction) -> Bool {
        switch action {
        case .moveToFolder:
            return true
        case .archive, .delete, .permanentDelete, .markRead:
            return false
        }
    }
}
