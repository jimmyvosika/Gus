import Foundation
import SwiftData

@Observable
final class AutopilotViewModel {
    private let modelContext: ModelContext
    let policyEngine: PolicyEngine

    // Data
    private(set) var rules: [PolicyRule] = []
    private(set) var auditEntries: [PolicyAuditEntry] = []
    private(set) var trustPatterns: [TrustPattern] = []

    // Filters
    var auditAgentFilter: AgentType? = nil
    var auditRiskFilter: RiskLevel? = nil

    // Rule editor state
    var editingRule: PolicyRule? = nil
    var showingRuleEditor: Bool = false

    init(modelContext: ModelContext, policyEngine: PolicyEngine) {
        self.modelContext = modelContext
        self.policyEngine = policyEngine
    }

    // MARK: - Computed

    var filteredAuditEntries: [PolicyAuditEntry] {
        var entries = auditEntries
        if let agent = auditAgentFilter {
            entries = entries.filter { $0.agent == agent }
        }
        if let risk = auditRiskFilter {
            entries = entries.filter { $0.riskLevel == risk }
        }
        return entries
    }

    var rulesByRisk: [RiskLevel: [PolicyRule]] {
        Dictionary(grouping: rules, by: { $0.riskLevel })
    }

    var connectedAgentsCount: Int {
        let cutoff = Calendar.current.date(byAdding: .hour, value: -24, to: Date()) ?? Date()
        let recentAgents = auditEntries.filter { $0.timestamp > cutoff }
            .map { $0.agentRaw }
        return Set(recentAgents).count
    }

    // MARK: - Actions

    func refresh() {
        rules = policyEngine.allRules()
        auditEntries = policyEngine.recentAuditEntries(limit: 200)
        trustPatterns = policyEngine.allTrustPatterns()
    }

    func deleteRule(_ rule: PolicyRule) {
        modelContext.delete(rule)
        try? modelContext.save()
        refresh()
    }

    func toggleRule(_ rule: PolicyRule) {
        rule.isEnabled.toggle()
        rule.updatedAt = Date()
        try? modelContext.save()
        refresh()
    }

    func deleteTrustPattern(_ pattern: TrustPattern) {
        modelContext.delete(pattern)
        try? modelContext.save()
        refresh()
    }

    func resetTrustPattern(_ pattern: TrustPattern) {
        pattern.approvalCount = 0
        pattern.isAutoApproved = false
        pattern.lastApprovedAt = nil
        try? modelContext.save()
        refresh()
    }

    func createRule(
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
        let rule = PolicyRule(
            name: name,
            scope: scope,
            agent: agent,
            toolPattern: toolPattern,
            commandPattern: commandPattern,
            pathPattern: pathPattern,
            riskLevel: riskLevel,
            action: action,
            priority: priority
        )
        modelContext.insert(rule)
        try? modelContext.save()
        refresh()
    }

    func updateRule(
        _ rule: PolicyRule,
        name: String,
        scope: PolicyScope,
        agent: AgentType,
        toolPattern: String,
        commandPattern: String,
        pathPattern: String,
        riskLevel: RiskLevel,
        action: PolicyAction,
        priority: Int
    ) {
        rule.name = name
        rule.scope = scope
        rule.agent = agent
        rule.toolPattern = toolPattern
        rule.commandPattern = commandPattern
        rule.pathPattern = pathPattern
        rule.riskLevel = riskLevel
        rule.action = action
        rule.priority = priority
        rule.updatedAt = Date()
        try? modelContext.save()
        refresh()
    }
}
