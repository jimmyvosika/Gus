import Foundation
import SwiftData

enum AutomationRunStatus: String, Codable {
    case pending = "pending"
    case awaitingApproval = "awaiting_approval"
    case approved
    case executing
    case rolledBack = "rolled_back"
    case rejected
    case completed
    case failed
}

@Model
final class AutomationRun {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var ruleID: UUID?
    var ruleName: String = ""
    var triggerProviderMessageID: String = ""
    var triggerThreadID: String = ""
    var triggerReason: String = ""
    var statusRaw: String = AutomationRunStatus.pending.rawValue
    var summary: String = ""
    var riskSummary: String = ""
    var errorDetail: String = ""
    var traceData: Data? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var approvedAt: Date?
    var startedAt: Date?
    var completedAt: Date?
    var rejectedAt: Date?
    var failedAt: Date?
    var rolledBackAt: Date?

    var status: AutomationRunStatus {
        get { AutomationRunStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var traceLines: [String] {
        get {
            guard let traceData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: traceData)) ?? []
        }
        set {
            traceData = try? JSONEncoder().encode(newValue)
        }
    }

    init() {}
}
