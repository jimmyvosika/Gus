import Foundation
import SwiftData

enum AutomationRunStepStatus: String, Codable {
    case pending = "pending"
    case awaitingApproval = "awaiting_approval"
    case approved
    case executing
    case completed
    case failed
    case rejected
    case rolledBack = "rolled_back"
}

@Model
final class AutomationRunStep {
    var id: UUID = UUID()
    var runID: UUID = UUID()
    var accountID: UUID = UUID()
    var providerMessageID: String = ""
    var threadID: String = ""
    var actionType: String = ""
    var destinationFolder: String = ""
    var previousFolderID: String = ""
    var isDestructive: Bool = false
    var canUndo: Bool = false
    var statusRaw: String = AutomationRunStepStatus.pending.rawValue
    var errorDetail: String = ""
    var traceSummary: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var approvedAt: Date?
    var startedAt: Date?
    var completedAt: Date?
    var rejectedAt: Date?
    var failedAt: Date?
    var rolledBackAt: Date?

    var status: AutomationRunStepStatus {
        get { AutomationRunStepStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    init() {}
}
