import Foundation
import SwiftData

// MARK: - Policy Request / Decision types

/// Incoming request from an agent to evaluate a tool call
struct PolicyRequest: Codable, Sendable {
    let sessionID: String?
    let agent: String           // "claude-code", "desktop-commander", etc.
    let tool: String            // "Write", "Bash", "Read", etc.
    let arguments: [String: String]? // key tool arguments
    let cwd: String?            // agent's current working directory
}

/// Decision returned to the agent
struct PolicyDecision: Codable, Sendable {
    let decision: String        // "approve", "deny", "ask"
    let reason: String?
    let riskLevel: String?
    let ruleID: String?
    let projectID: String?
}

// MARK: - PolicyEngine

@Observable
final class PolicyEngine {
    private let modelContext: ModelContext
    private(set) var isEnabled: Bool = true
    private(set) var decisionsToday: Int = 0

    /// When true, stricter overnight rules apply: only low-risk approved,
    /// no network writes, no credential access, file writes restricted to project directories.
    var isOvernightMode: Bool = false

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Main Evaluation

    /// Evaluate a tool call request and return a policy decision.
    /// This is the hot path — must be fast (<100ms target).
    func evaluate(request: PolicyRequest) -> PolicyDecision {
        // 1. Resolve project from cwd
        let projectID = resolveProject(cwd: request.cwd)

        // 2. Classify risk
        let risk = classifyRisk(
            tool: request.tool,
            arguments: request.arguments,
            cwd: request.cwd
        )

        // 2b. Overnight mode restrictions (stricter than normal rules)
        if isOvernightMode {
            if let overnightDecision = evaluateOvernightRestrictions(
                request: request, risk: risk, projectID: projectID
            ) {
                let auditDecision: AuditDecision = overnightDecision.decision == "deny" ? .denied : .approved
                logAuditEntry(request: request, risk: risk, decision: auditDecision, ruleID: nil, projectID: projectID)
                decisionsToday += 1
                return overnightDecision
            }
        }

        // 3. Check trust patterns (auto-approved via learning)
        let agent = AgentType(rawValue: request.agent) ?? .any
        let signature = buildToolSignature(tool: request.tool, arguments: request.arguments)
        if let pattern = findTrustPattern(agent: agent, signature: signature, projectID: projectID),
           pattern.isAutoApproved {
            let decision = PolicyDecision(
                decision: "approve",
                reason: "Trust pattern: \(pattern.toolSignature) (approved \(pattern.approvalCount)x)",
                riskLevel: risk.rawValue,
                ruleID: nil,
                projectID: projectID?.uuidString
            )
            logAuditEntry(request: request, risk: risk, decision: .approved, ruleID: nil, projectID: projectID)
            decisionsToday += 1
            return decision
        }

        // 4. Match against policy rules (priority-ordered)
        if let rule = matchRule(agent: agent, tool: request.tool, arguments: request.arguments, risk: risk, projectID: projectID) {
            let action = rule.action
            let auditDecision: AuditDecision = switch action {
            case .approve: .approved
            case .deny: .denied
            case .ask, .bundle, .sandbox: .asked
            }

            let decision = PolicyDecision(
                decision: action.rawValue,
                reason: "Rule: \(rule.name)",
                riskLevel: risk.rawValue,
                ruleID: rule.id.uuidString,
                projectID: projectID?.uuidString
            )
            logAuditEntry(request: request, risk: risk, decision: auditDecision, ruleID: rule.id, projectID: projectID)
            decisionsToday += 1
            return decision
        }

        // 5. Fall back to risk-based default
        let defaultAction = defaultActionForRisk(risk)
        let auditDecision: AuditDecision = switch defaultAction {
        case .approve: .approved
        case .deny: .denied
        default: .asked
        }

        let decision = PolicyDecision(
            decision: defaultAction.rawValue,
            reason: "Default for \(risk.label) risk",
            riskLevel: risk.rawValue,
            ruleID: nil,
            projectID: projectID?.uuidString
        )
        logAuditEntry(request: request, risk: risk, decision: auditDecision, ruleID: nil, projectID: projectID)
        decisionsToday += 1
        return decision
    }

    // MARK: - Overnight Restrictions

    /// Evaluate overnight-specific restrictions. Returns a decision if the request should be
    /// short-circuited (denied or explicitly approved), or nil to continue normal evaluation.
    private func evaluateOvernightRestrictions(
        request: PolicyRequest, risk: RiskLevel, projectID: UUID?
    ) -> PolicyDecision? {
        let command = request.arguments?["command"] ?? ""
        let filePath = request.arguments?["file_path"] ?? request.arguments?["path"] ?? request.arguments?["file"] ?? ""

        // Only approve low-risk operations overnight
        if risk != .low {
            return PolicyDecision(
                decision: "deny",
                reason: "Overnight: only low-risk operations allowed (got \(risk.label))",
                riskLevel: risk.rawValue,
                ruleID: nil,
                projectID: projectID?.uuidString
            )
        }

        // Deny network writes
        let networkPatterns = ["curl -x post", "curl -x put", "curl -x delete",
                               "wget ", "npm publish", "git push"]
        let loweredCmd = command.lowercased()
        for pattern in networkPatterns {
            if loweredCmd.contains(pattern) {
                return PolicyDecision(
                    decision: "deny",
                    reason: "Overnight: network writes not allowed",
                    riskLevel: risk.rawValue,
                    ruleID: nil,
                    projectID: projectID?.uuidString
                )
            }
        }

        // Deny credential access
        if !filePath.isEmpty && isCriticalPath(filePath) {
            return PolicyDecision(
                decision: "deny",
                reason: "Overnight: credential access not allowed",
                riskLevel: RiskLevel.critical.rawValue,
                ruleID: nil,
                projectID: projectID?.uuidString
            )
        }

        // Restrict file writes to project directories only
        let writeTools: Set<String> = ["Write", "Edit"]
        if writeTools.contains(request.tool) && !filePath.isEmpty {
            if let projectID {
                let descriptor = FetchDescriptor<Project>(
                    predicate: #Predicate { $0.isActive && !$0.isArchived }
                )
                if let projects = try? modelContext.fetch(descriptor),
                   let project = projects.first(where: { $0.id == projectID }),
                   !project.localFolderPath.isEmpty {
                    if !filePath.hasPrefix(project.localFolderPath) {
                        return PolicyDecision(
                            decision: "deny",
                            reason: "Overnight: writes restricted to project directory",
                            riskLevel: risk.rawValue,
                            ruleID: nil,
                            projectID: projectID.uuidString
                        )
                    }
                }
            }
        }

        // Passed all overnight checks — continue normal evaluation
        return nil
    }

    // MARK: - Risk Classification

    /// Classify the risk level of a tool call based on tool name, command, and file paths.
    func classifyRisk(tool: String, arguments: [String: String]?, cwd: String?) -> RiskLevel {
        let command = arguments?["command"] ?? arguments?["input"] ?? ""
        let filePath = arguments?["file_path"] ?? arguments?["path"] ?? ""

        // Critical: sudo, credential files, production paths, destructive force
        if isCriticalCommand(command) || isCriticalPath(filePath) {
            return .critical
        }

        // High: rm -rf, git push --force, network writes, installs outside project
        if isHighRiskCommand(command) || isHighRiskPath(filePath) {
            return .high
        }

        // Low: read-only tools
        let lowRiskTools: Set<String> = ["Read", "Glob", "Grep", "LS", "WebSearch", "WebFetch"]
        if lowRiskTools.contains(tool) {
            return .low
        }

        // Low: safe shell commands
        if tool == "Bash" && isLowRiskCommand(command) {
            return .low
        }

        // Medium: everything else (Write, Edit, Bash with non-trivial commands)
        return .medium
    }

    // MARK: - Command Pattern Matching

    private func isCriticalCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("sudo") { return true }
        if trimmed.contains("rm -rf /") && !trimmed.contains("rm -rf ./") { return true }
        if trimmed.contains("chmod 777") { return true }
        // Pipe-to-shell: curl ... | sh, curl ... | bash
        if trimmed.contains("| sh") || trimmed.contains("| bash") || trimmed.contains("|sh") || trimmed.contains("|bash") { return true }
        return false
    }

    private func isCriticalPath(_ path: String) -> Bool {
        let patterns = [
            ".env", "credentials", ".secret", ".pem", ".key",
            "/etc/", "/System/", "/usr/", "/var/",
            "id_rsa", "id_ed25519", ".ssh/",
            ".aws/", ".gcloud/",
        ]
        let lowered = path.lowercased()
        return patterns.contains { lowered.contains($0) }
    }

    private func isHighRiskCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let patterns = [
            "rm -rf", "rm -r ",
            "git push --force", "git push -f",
            "git reset --hard",
            "npm publish", "yarn publish",
            "pip install", "brew install",
            "docker run", "docker exec",
            "curl -X POST", "curl -X PUT", "curl -X DELETE",
            "wget ",
            "kill -9",
        ]
        return patterns.contains { trimmed.contains($0) }
    }

    private func isHighRiskPath(_ path: String) -> Bool {
        let lowered = path.lowercased()
        let patterns = [
            "/applications/", "/library/",
            "node_modules/", ".git/",
        ]
        return patterns.contains { lowered.contains($0) }
    }

    private func isLowRiskCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let safeStarts = [
            "ls", "cat ", "head ", "tail ", "echo ",
            "pwd", "which ", "where ", "whoami",
            "git status", "git log", "git diff", "git branch",
            "npm test", "npm run test", "npm run lint", "npm run build",
            "swift build", "swift test", "xcodebuild",
            "mkdir /tmp/", "mkdir -p /tmp/",
            "wc ", "sort ", "uniq ", "grep ", "find ",
            "date", "uptime", "df ", "du ",
        ]
        return safeStarts.contains { trimmed.hasPrefix($0) }
    }

    // MARK: - Pattern Matching

    /// Simple glob/regex-style pattern matching
    private func matchesPattern(_ text: String, pattern: String) -> Bool {
        if pattern == "*" { return true }
        if pattern.isEmpty { return false }

        // Try regex first
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let range = NSRange(text.startIndex..., in: text)
            return regex.firstMatch(in: text, range: range) != nil
        }

        // Fall back to contains
        return text.contains(pattern)
    }

    /// Match a glob pattern against a string (supports * and **)
    private func matchesGlob(_ text: String, glob: String) -> Bool {
        if glob == "*" { return true }
        if glob.isEmpty { return false }

        // Convert glob to regex
        var regex = "^"
        for char in glob {
            switch char {
            case "*": regex += ".*"
            case "?": regex += "."
            case ".": regex += "\\."
            default: regex += String(char)
            }
        }
        regex += "$"

        return (try? NSRegularExpression(pattern: regex, options: .caseInsensitive))
            .flatMap { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) } != nil
    }

    // MARK: - Rule Matching

    /// Find the best matching rule for a given request
    private func matchRule(
        agent: AgentType,
        tool: String,
        arguments: [String: String]?,
        risk: RiskLevel,
        projectID: UUID?
    ) -> PolicyRule? {
        let descriptor = FetchDescriptor<PolicyRule>(
            predicate: #Predicate { $0.isEnabled },
            sortBy: [SortDescriptor(\PolicyRule.priority, order: .reverse)]
        )
        guard let rules = try? modelContext.fetch(descriptor) else { return nil }

        let command = arguments?["command"] ?? arguments?["input"] ?? ""
        let filePath = arguments?["file_path"] ?? arguments?["path"] ?? ""

        for rule in rules {
            // Agent must match
            if rule.agent != .any && rule.agent != agent { continue }

            // Project scope check
            if rule.scope == .project, let ruleProjectID = rule.projectID {
                if projectID != ruleProjectID { continue }
            }

            // Tool pattern must match
            if !matchesGlob(tool, glob: rule.toolPattern) { continue }

            // Command pattern (if specified)
            if !rule.commandPattern.isEmpty {
                if !matchesPattern(command, pattern: rule.commandPattern) { continue }
            }

            // Path pattern (if specified) — uses regex matching
            if !rule.pathPattern.isEmpty {
                if !matchesPattern(filePath, pattern: rule.pathPattern) { continue }
            }

            // Risk level must match (if rule specifies one)
            if rule.riskLevel != risk && rule.toolPattern == "*" && rule.commandPattern.isEmpty && rule.pathPattern.isEmpty {
                // Generic wildcard rules only match their own risk level
                continue
            }

            return rule
        }

        return nil
    }

    // MARK: - Trust Patterns

    func buildToolSignature(tool: String, arguments: [String: String]?) -> String {
        let command = arguments?["command"] ?? arguments?["input"] ?? ""
        let filePath = arguments?["file_path"] ?? arguments?["path"] ?? ""

        if tool == "Bash" && !command.isEmpty {
            // Extract the base command (first word)
            let baseCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespaces).first ?? command
            return "Bash(\(baseCommand))"
        }

        if !filePath.isEmpty {
            // Use file extension as part of signature
            let ext = (filePath as NSString).pathExtension
            if !ext.isEmpty {
                return "\(tool):*.\(ext)"
            }
        }

        return tool
    }

    private func findTrustPattern(agent: AgentType, signature: String, projectID: UUID?) -> TrustPattern? {
        let agentRaw = agent.rawValue
        let descriptor = FetchDescriptor<TrustPattern>(
            predicate: #Predicate {
                $0.toolSignature == signature &&
                ($0.agentRaw == agentRaw || $0.agentRaw == "any") &&
                $0.isAutoApproved == true
            }
        )
        guard let patterns = try? modelContext.fetch(descriptor) else { return nil }

        // Prefer project-scoped match
        if let projectID {
            if let projectMatch = patterns.first(where: { $0.projectID == projectID }) {
                return projectMatch
            }
        }

        // Fall back to global match
        return patterns.first { $0.projectID == nil }
    }

    // MARK: - Project Resolution

    /// Resolve a Gus project from the agent's working directory
    private func resolveProject(cwd: String?) -> UUID? {
        guard let cwd, !cwd.isEmpty else { return nil }

        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived }
        )
        guard let projects = try? modelContext.fetch(descriptor) else { return nil }

        // Match cwd against project's localFolderPath
        for project in projects {
            let folder = project.localFolderPath
            guard !folder.isEmpty else { continue }
            // cwd starts with (or equals) the project's folder path
            if cwd.hasPrefix(folder) || cwd == folder {
                return project.id
            }
        }

        return nil
    }

    // MARK: - Default Risk Actions

    private func defaultActionForRisk(_ risk: RiskLevel) -> PolicyAction {
        switch risk {
        case .low: .approve
        case .medium: .ask
        case .high: .ask
        case .critical: .deny
        }
    }

    // MARK: - Audit Logging

    private func logAuditEntry(
        request: PolicyRequest,
        risk: RiskLevel,
        decision: AuditDecision,
        ruleID: UUID?,
        projectID: UUID?
    ) {
        let summary: String
        if let args = request.arguments {
            let parts = args.map { "\($0.key): \($0.value.prefix(80))" }
            summary = parts.joined(separator: ", ")
        } else {
            summary = ""
        }

        let fullData = request.arguments.flatMap {
            try? JSONEncoder().encode($0)
        }

        let entry = PolicyAuditEntry(
            sessionID: request.sessionID ?? "",
            agent: AgentType(rawValue: request.agent) ?? .any,
            tool: request.tool,
            argumentsSummary: String(summary.prefix(200)),
            fullArgumentsData: fullData,
            riskLevel: risk,
            decision: decision,
            ruleID: ruleID,
            projectID: projectID
        )
        modelContext.insert(entry)
        try? modelContext.save()
    }

    // MARK: - Confidence-Aware Adjustment

    /// Configurable confidence threshold. Below this, medium+ risk approvals escalate to ask.
    static let confidenceThreshold: Double = 0.7

    /// Adjust a policy decision based on LLM confidence.
    /// Only escalates "approve" → "ask" for medium/high risk when confidence is below threshold.
    /// Never downgrades deny or ask decisions. Never escalates low-risk approvals.
    static func adjustForConfidence(
        decision: PolicyDecision,
        effectiveConfidence: Double,
        threshold: Double = PolicyEngine.confidenceThreshold
    ) -> PolicyDecision {
        // Only adjust approved decisions
        guard decision.decision == "approve" else { return decision }

        // Low risk (or unset risk) is safe regardless of confidence
        guard let riskLevel = decision.riskLevel, riskLevel != "low" else { return decision }

        // If confidence is below threshold, escalate to ask
        if effectiveConfidence < threshold {
            return PolicyDecision(
                decision: "ask",
                reason: "Low confidence (\(String(format: "%.0f%%", effectiveConfidence * 100))) on \(riskLevel)-risk action — \(decision.reason ?? "no reason")",
                riskLevel: decision.riskLevel,
                ruleID: decision.ruleID,
                projectID: decision.projectID
            )
        }

        return decision
    }

    // MARK: - Rule Management

    func allRules() -> [PolicyRule] {
        let descriptor = FetchDescriptor<PolicyRule>(
            sortBy: [SortDescriptor(\PolicyRule.priority, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func recentAuditEntries(limit: Int = 50) -> [PolicyAuditEntry] {
        var descriptor = FetchDescriptor<PolicyAuditEntry>(
            sortBy: [SortDescriptor(\PolicyAuditEntry.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func toggleEnabled() {
        isEnabled.toggle()
    }

    // MARK: - Trust Pattern Learning

    /// Record that the user manually approved a tool call, building toward auto-approval
    func recordUserApproval(request: PolicyRequest, projectID: UUID?) {
        let agent = AgentType(rawValue: request.agent) ?? .any
        let signature = buildToolSignature(tool: request.tool, arguments: request.arguments)

        // Check if pattern already exists
        let agentRaw = agent.rawValue
        let descriptor = FetchDescriptor<TrustPattern>(
            predicate: #Predicate {
                $0.toolSignature == signature && $0.agentRaw == agentRaw
            }
        )

        if let existing = (try? modelContext.fetch(descriptor))?.first(where: { $0.projectID == projectID }) {
            let wasAutoApproved = existing.isAutoApproved
            existing.recordApproval()
            if !wasAutoApproved && existing.isAutoApproved {
                NotificationCenter.default.post(
                    name: .trustPatternDidGraduate,
                    object: nil,
                    userInfo: ["signature": signature]
                )
            }
        } else {
            let pattern = TrustPattern(agent: agent, toolSignature: signature, projectID: projectID)
            pattern.recordApproval()
            if pattern.isAutoApproved {
                NotificationCenter.default.post(
                    name: .trustPatternDidGraduate,
                    object: nil,
                    userInfo: ["signature": signature]
                )
            }
            modelContext.insert(pattern)
        }

        try? modelContext.save()
    }

    func allTrustPatterns() -> [TrustPattern] {
        let descriptor = FetchDescriptor<TrustPattern>(
            sortBy: [SortDescriptor(\.approvalCount, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Conflict Detection

    /// Detect rules that overlap with the given rule but have different actions.
    func detectConflicts(for rule: PolicyRule) -> [PolicyRule] {
        let allRules = allRules().filter { $0.id != rule.id && $0.isEnabled }
        var conflicts: [PolicyRule] = []

        for other in allRules {
            if other.action == rule.action { continue }

            let toolOverlap = patternsOverlap(rule.toolPattern, other.toolPattern)
            guard toolOverlap else { continue }

            let cmdOverlap = rule.commandPattern.isEmpty || other.commandPattern.isEmpty ||
                rule.commandPattern == other.commandPattern
            guard cmdOverlap else { continue }

            let pathOverlap = rule.pathPattern.isEmpty || other.pathPattern.isEmpty ||
                rule.pathPattern == other.pathPattern
            guard pathOverlap else { continue }

            let agentOverlap = rule.agent == .any || other.agent == .any || rule.agent == other.agent
            guard agentOverlap else { continue }

            conflicts.append(other)
        }

        return conflicts
    }

    /// Check if two glob/pipe patterns could match the same string.
    private func patternsOverlap(_ a: String, _ b: String) -> Bool {
        if a == "*" || b == "*" { return true }
        if a == b { return true }
        let aParts = Set(a.components(separatedBy: "|"))
        let bParts = Set(b.components(separatedBy: "|"))
        return !aParts.isDisjoint(with: bParts)
    }

    // MARK: - Seed Default Rules

    /// Create sensible default rules on first launch
    func seedDefaultRules() {
        let existing = allRules()
        guard existing.isEmpty else { return }

        let defaults: [(String, String, String, String, RiskLevel, PolicyAction, Int)] = [
            // (name, toolPattern, commandPattern, pathPattern, risk, action, priority)
            ("Allow all reads",
             "Read|Glob|Grep|LS", "", "", .low, .approve, 100),

            ("Allow temp operations",
             "*", "", "/tmp/**", .low, .approve, 90),

            ("Allow git status/log/diff",
             "Bash", "^git (status|log|diff|branch)", "", .low, .approve, 85),

            ("Allow test commands",
             "Bash", "^(npm test|npm run test|swift test|xcodebuild test)", "", .low, .approve, 80),

            ("Ask for file edits",
             "Write|Edit", "", "", .medium, .ask, 50),

            ("Ask for shell commands",
             "Bash", "", "", .medium, .ask, 40),

            ("Deny credential access",
             "*", "", ".*\\.(env|pem|key|secret)$", .critical, .deny, 200),

            ("Deny destructive commands",
             "Bash", "^(sudo|rm -rf /)", "", .critical, .deny, 200),
        ]

        for (name, toolPat, cmdPat, pathPat, risk, action, priority) in defaults {
            let rule = PolicyRule(
                name: name,
                toolPattern: toolPat,
                commandPattern: cmdPat,
                pathPattern: pathPat,
                riskLevel: risk,
                action: action,
                priority: priority
            )
            modelContext.insert(rule)
        }

        try? modelContext.save()
    }
}
