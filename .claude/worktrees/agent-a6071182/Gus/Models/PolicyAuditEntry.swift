import Foundation
import SwiftData

// MARK: - Audit Decision

enum AuditDecision: String, Codable, CaseIterable, Sendable {
    case approved
    case denied
    case asked

    var label: String {
        switch self {
        case .approved: "Approved"
        case .denied: "Denied"
        case .asked: "Asked"
        }
    }

    var icon: String {
        switch self {
        case .approved: "checkmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .asked: "questionmark.circle.fill"
        }
    }
}

// MARK: - PolicyAuditEntry Model

@Model
final class PolicyAuditEntry {
    var id: UUID = UUID()

    /// Agent session identifier for grouping related entries
    var sessionID: String = ""

    /// Which agent made this request
    var agentRaw: String = ""

    /// Tool name that was called
    var tool: String = ""

    /// Truncated argument summary for display
    var argumentsSummary: String = ""

    /// Full arguments JSON (for detailed inspection)
    var fullArgumentsData: Data? = nil

    /// Risk level assigned to this action
    var riskLevelRaw: String = ""

    /// Decision made: "approved", "denied", "asked"
    var decisionRaw: String = ""

    /// The rule that matched (if any)
    var ruleID: UUID? = nil

    /// Associated project (if resolved from cwd)
    var projectID: UUID? = nil

    /// Whether the user manually overrode the automatic decision
    var userOverride: Bool = false

    /// When this decision was made
    var timestamp: Date = Date()

    // MARK: - Computed accessors

    var agent: AgentType {
        get { AgentType(rawValue: agentRaw) ?? .any }
        set { agentRaw = newValue.rawValue }
    }

    var riskLevel: RiskLevel {
        get { RiskLevel(rawValue: riskLevelRaw) ?? .medium }
        set { riskLevelRaw = newValue.rawValue }
    }

    var decision: AuditDecision {
        get { AuditDecision(rawValue: decisionRaw) ?? .asked }
        set { decisionRaw = newValue.rawValue }
    }

    init(
        sessionID: String = "",
        agent: AgentType,
        tool: String,
        argumentsSummary: String = "",
        fullArgumentsData: Data? = nil,
        riskLevel: RiskLevel,
        decision: AuditDecision,
        ruleID: UUID? = nil,
        projectID: UUID? = nil
    ) {
        self.id = UUID()
        self.sessionID = sessionID
        self.agentRaw = agent.rawValue
        self.tool = tool
        self.argumentsSummary = argumentsSummary
        self.fullArgumentsData = fullArgumentsData
        self.riskLevelRaw = riskLevel.rawValue
        self.decisionRaw = decision.rawValue
        self.ruleID = ruleID
        self.projectID = projectID
        self.timestamp = Date()
    }
}
