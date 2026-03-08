import Foundation
import SwiftData

@Model
final class TrustPattern {
    var id: UUID = UUID()

    /// Optional project association
    var projectID: UUID? = nil

    /// Which agent this pattern applies to
    var agentRaw: String = ""

    /// Signature identifying the tool+context pattern: "Write:*.swift", "Bash(npm test)"
    var toolSignature: String = ""

    /// How many times the user has manually approved this pattern
    var approvalCount: Int = 0

    /// When the user last approved this pattern
    var lastApprovedAt: Date? = nil

    /// Number of manual approvals required before auto-approving
    var autoApproveThreshold: Int = 3

    /// Whether this pattern has graduated to auto-approved
    var isAutoApproved: Bool = false

    var createdAt: Date = Date()

    // MARK: - Computed accessors

    var agent: AgentType {
        get { AgentType(rawValue: agentRaw) ?? .any }
        set { agentRaw = newValue.rawValue }
    }

    init(
        agent: AgentType,
        toolSignature: String,
        projectID: UUID? = nil,
        autoApproveThreshold: Int = 3
    ) {
        self.id = UUID()
        self.agentRaw = agent.rawValue
        self.toolSignature = toolSignature
        self.projectID = projectID
        self.autoApproveThreshold = autoApproveThreshold
        self.createdAt = Date()
    }

    /// Record a user approval and check if threshold is met
    func recordApproval() {
        approvalCount += 1
        lastApprovedAt = Date()
        if approvalCount >= autoApproveThreshold {
            isAutoApproved = true
        }
    }
}
