import Foundation
import SwiftData

enum AutopilotSegment: String, CaseIterable {
    case rules = "Rules"
    case patterns = "Patterns"
    case analytics = "Analytics"
    case settings = "Settings"
}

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

    // New data
    private(set) var policyMetrics: [PolicyMetrics] = []

    // Segmented control
    var selectedSegment: AutopilotSegment = .rules

    // Overnight settings
    var overnightEnabled: Bool = false
    var overnightStartHour: Int = 22
    var overnightEndHour: Int = 7

    // Audit detail
    var selectedAuditEntry: PolicyAuditEntry? = nil
    var showingAuditDetail: Bool = false

    // Template sheet
    var showingTemplates: Bool = false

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
        refreshMetrics()
        loadOvernightSettings()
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

    // MARK: - Metrics

    func refreshMetrics() {
        let calendar = Calendar.current
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -30, to: end)!
        policyMetrics = PolicyMetricsService.metrics(from: start, to: end, modelContext: modelContext)
    }

    var todayMetrics: PolicyMetrics? {
        let today = Calendar.current.startOfDay(for: Date())
        return policyMetrics.first { Calendar.current.isDate($0.date, inSameDayAs: today) }
    }

    var weekApprovalRate: Double {
        let weekMetrics = policyMetrics.suffix(7)
        let total = weekMetrics.reduce(0) { $0 + $1.totalDecisions }
        let approved = weekMetrics.reduce(0) { $0 + $1.totalApproved }
        guard total > 0 else { return 0 }
        return Double(approved) / Double(total) * 100
    }

    // MARK: - Templates

    func applyTemplate(_ template: RuleTemplate) {
        for def in template.rules {
            createRule(
                name: def.name,
                toolPattern: def.toolPattern,
                commandPattern: def.commandPattern,
                pathPattern: def.pathPattern,
                riskLevel: def.riskLevel,
                action: def.action,
                priority: def.priority
            )
        }
    }

    func applyTemplateRule(_ def: RuleTemplateDef) {
        createRule(
            name: def.name,
            toolPattern: def.toolPattern,
            commandPattern: def.commandPattern,
            pathPattern: def.pathPattern,
            riskLevel: def.riskLevel,
            action: def.action,
            priority: def.priority
        )
    }

    // MARK: - Conflicts

    func conflictsFor(_ rule: PolicyRule) -> [PolicyRule] {
        policyEngine.detectConflicts(for: rule)
    }

    // MARK: - Trust Pattern Analytics

    var graduatedPatterns: [TrustPattern] {
        trustPatterns.filter { $0.isAutoApproved }.sorted { ($0.graduatedAt ?? .distantPast) > ($1.graduatedAt ?? .distantPast) }
    }

    var learningPatterns: [TrustPattern] {
        trustPatterns.filter { !$0.isAutoApproved }
    }

    var trustPatternSummary: String {
        let total = trustPatterns.count
        let graduated = trustPatterns.filter(\.isAutoApproved).count
        let learning = total - graduated
        return "\(total) total, \(graduated) auto-approved, \(learning) learning"
    }

    func exportTrustPatterns() -> Data? {
        let exportable = trustPatterns.map { p in
            [
                "toolSignature": p.toolSignature,
                "agent": p.agentRaw,
                "approvalCount": "\(p.approvalCount)",
                "threshold": "\(p.autoApproveThreshold)",
                "isAutoApproved": "\(p.isAutoApproved)"
            ]
        }
        return try? JSONSerialization.data(withJSONObject: exportable, options: .prettyPrinted)
    }

    func resetAllTrustPatterns() {
        for pattern in trustPatterns {
            pattern.approvalCount = 0
            pattern.isAutoApproved = false
            pattern.graduatedAt = nil
            pattern.approvalHistoryData = nil
        }
        try? modelContext.save()
        refresh()
    }

    // MARK: - Overnight

    func loadOvernightSettings() {
        overnightEnabled = policyEngine.isOvernightMode
        if let startStr = KeychainHelper.load(key: .overnightStartHour), let h = Int(startStr) {
            overnightStartHour = h
        }
        if let endStr = KeychainHelper.load(key: .overnightEndHour), let h = Int(endStr) {
            overnightEndHour = h
        }
    }

    func saveOvernightSettings() {
        policyEngine.isOvernightMode = overnightEnabled
        KeychainHelper.save(key: .overnightStartHour, value: "\(overnightStartHour)")
        KeychainHelper.save(key: .overnightEndHour, value: "\(overnightEndHour)")
    }
}
