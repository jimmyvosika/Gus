import Foundation
import SwiftData

// MARK: - Policy Enums

enum PolicyScope: String, Codable, CaseIterable, Sendable {
    case global
    case project
    case session
    case time
}

enum AgentType: String, Codable, CaseIterable, Sendable {
    case any = "any"
    case claudeCode = "claude-code"
    case desktopCommander = "desktop-commander"
    case codex = "codex"
    case custom = "custom"

    var label: String {
        switch self {
        case .any: "Any Agent"
        case .claudeCode: "Claude Code"
        case .desktopCommander: "Desktop Commander"
        case .codex: "Codex"
        case .custom: "Custom"
        }
    }
}

enum RiskLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case low
    case medium
    case high
    case critical

    var sortOrder: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        case .critical: 3
        }
    }

    static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    var label: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .critical: "Critical"
        }
    }

    var color: String {
        switch self {
        case .low: "#29C07F"
        case .medium: "#F6B73C"
        case .high: "#FF6B35"
        case .critical: "#E44B4B"
        }
    }
}

enum PolicyAction: String, Codable, CaseIterable, Sendable {
    case approve
    case deny
    case ask
    case bundle
    case sandbox

    var label: String {
        switch self {
        case .approve: "Auto-Approve"
        case .deny: "Deny"
        case .ask: "Ask User"
        case .bundle: "Bundle"
        case .sandbox: "Sandbox"
        }
    }
}

// MARK: - PolicyRule Model

@Model
final class PolicyRule {
    var id: UUID = UUID()
    var name: String = ""

    /// Scope: "global", "project", "session", "time"
    var scopeRaw: String = "global"

    /// Optional project association (when scope == "project")
    var projectID: UUID? = nil

    /// Which agent this rule applies to: "any", "claude-code", "desktop-commander", "codex", "custom"
    var agentRaw: String = "any"

    /// Glob pattern matching tool name: "Write", "Bash", "Read", "*"
    var toolPattern: String = "*"

    /// Regex pattern for Bash commands: "rm.*", "sudo.*"
    var commandPattern: String = ""

    /// Glob pattern for file paths: "/tmp/**", "*.swift"
    var pathPattern: String = ""

    /// Risk classification: "low", "medium", "high", "critical"
    var riskLevelRaw: String = "medium"

    /// Decision action: "approve", "deny", "ask", "bundle", "sandbox"
    var actionRaw: String = "ask"

    /// Whether this rule is active
    var isEnabled: Bool = true

    /// Higher priority rules are evaluated first
    var priority: Int = 0

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    // MARK: - Computed accessors

    var scope: PolicyScope {
        get { PolicyScope(rawValue: scopeRaw) ?? .global }
        set { scopeRaw = newValue.rawValue }
    }

    var agent: AgentType {
        get { AgentType(rawValue: agentRaw) ?? .any }
        set { agentRaw = newValue.rawValue }
    }

    var riskLevel: RiskLevel {
        get { RiskLevel(rawValue: riskLevelRaw) ?? .medium }
        set { riskLevelRaw = newValue.rawValue }
    }

    var action: PolicyAction {
        get { PolicyAction(rawValue: actionRaw) ?? .ask }
        set { actionRaw = newValue.rawValue }
    }

    init(
        name: String,
        scope: PolicyScope = .global,
        agent: AgentType = .any,
        toolPattern: String = "*",
        commandPattern: String = "",
        pathPattern: String = "",
        riskLevel: RiskLevel = .medium,
        action: PolicyAction = .ask,
        priority: Int = 0
    ) {
        self.id = UUID()
        self.name = name
        self.scopeRaw = scope.rawValue
        self.agentRaw = agent.rawValue
        self.toolPattern = toolPattern
        self.commandPattern = commandPattern
        self.pathPattern = pathPattern
        self.riskLevelRaw = riskLevel.rawValue
        self.actionRaw = action.rawValue
        self.priority = priority
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
