import XCTest
import SwiftData
@testable import ShyftBlox

final class AutopilotViewModelTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var engine: PolicyEngine!
    var viewModel: AutopilotViewModel!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
                 ProjectTask.self,
                 PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
            configurations: config
        )
        context = ModelContext(container)
        engine = PolicyEngine(modelContext: context)
        viewModel = AutopilotViewModel(modelContext: context, policyEngine: engine)
    }

    override func tearDown() {
        viewModel = nil
        engine = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Refresh

    func testRefreshLoadsData() {
        engine.seedDefaultRules()
        viewModel.refresh()

        XCTAssertGreaterThan(viewModel.rules.count, 0)
    }

    func testRefreshLoadsTrustPatterns() {
        let pattern = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        context.insert(pattern)
        try! context.save()

        viewModel.refresh()
        XCTAssertEqual(viewModel.trustPatterns.count, 1)
    }

    func testRefreshLoadsAuditEntries() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Read",
            arguments: nil,
            cwd: nil
        )
        _ = engine.evaluate(request: request)

        viewModel.refresh()
        XCTAssertEqual(viewModel.auditEntries.count, 1)
    }

    // MARK: - Rule CRUD

    func testCreateRule() {
        viewModel.createRule(
            name: "Test Rule",
            toolPattern: "Bash",
            action: .deny
        )
        XCTAssertEqual(viewModel.rules.count, 1)
        XCTAssertEqual(viewModel.rules.first?.name, "Test Rule")
    }

    func testDeleteRule() {
        viewModel.createRule(name: "Temp Rule")
        XCTAssertEqual(viewModel.rules.count, 1)

        viewModel.deleteRule(viewModel.rules.first!)
        XCTAssertEqual(viewModel.rules.count, 0)
    }

    func testToggleRule() {
        viewModel.createRule(name: "Toggle Rule")
        let rule = viewModel.rules.first!
        XCTAssertTrue(rule.isEnabled)

        viewModel.toggleRule(rule)
        XCTAssertFalse(viewModel.rules.first!.isEnabled)
    }

    func testUpdateRule() {
        viewModel.createRule(name: "Original")
        let rule = viewModel.rules.first!

        viewModel.updateRule(
            rule,
            name: "Updated",
            scope: .project,
            agent: .claudeCode,
            toolPattern: "Write",
            commandPattern: "",
            pathPattern: "*.swift",
            riskLevel: .high,
            action: .deny,
            priority: 100
        )

        let updated = viewModel.rules.first!
        XCTAssertEqual(updated.name, "Updated")
        XCTAssertEqual(updated.scope, .project)
        XCTAssertEqual(updated.agent, .claudeCode)
        XCTAssertEqual(updated.riskLevel, .high)
        XCTAssertEqual(updated.action, .deny)
        XCTAssertEqual(updated.priority, 100)
    }

    // MARK: - Rules By Risk

    func testRulesByRiskGrouping() {
        viewModel.createRule(name: "Low Rule", riskLevel: .low, action: .approve)
        viewModel.createRule(name: "High Rule", riskLevel: .high, action: .deny)
        viewModel.createRule(name: "Low Rule 2", riskLevel: .low, action: .approve)

        XCTAssertEqual(viewModel.rulesByRisk[.low]?.count, 2)
        XCTAssertEqual(viewModel.rulesByRisk[.high]?.count, 1)
        XCTAssertNil(viewModel.rulesByRisk[.medium])
    }

    // MARK: - Trust Pattern Management

    func testDeleteTrustPattern() {
        let pattern = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        context.insert(pattern)
        try! context.save()

        viewModel.refresh()
        XCTAssertEqual(viewModel.trustPatterns.count, 1)

        viewModel.deleteTrustPattern(viewModel.trustPatterns.first!)
        XCTAssertEqual(viewModel.trustPatterns.count, 0)
    }

    func testResetTrustPattern() {
        let pattern = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        pattern.recordApproval()
        pattern.recordApproval()
        pattern.recordApproval()
        context.insert(pattern)
        try! context.save()

        viewModel.refresh()
        XCTAssertTrue(viewModel.trustPatterns.first!.isAutoApproved)

        viewModel.resetTrustPattern(viewModel.trustPatterns.first!)
        XCTAssertFalse(viewModel.trustPatterns.first!.isAutoApproved)
        XCTAssertEqual(viewModel.trustPatterns.first!.approvalCount, 0)
    }

    // MARK: - Audit Filtering

    func testAuditAgentFilter() {
        engine.seedDefaultRules()

        // Generate audit entries from different agents
        let req1 = PolicyRequest(sessionID: "s1", agent: "claude-code", tool: "Read", arguments: nil, cwd: nil)
        let req2 = PolicyRequest(sessionID: "s2", agent: "desktop-commander", tool: "Read", arguments: nil, cwd: nil)
        _ = engine.evaluate(request: req1)
        _ = engine.evaluate(request: req2)

        viewModel.refresh()
        XCTAssertEqual(viewModel.filteredAuditEntries.count, 2)

        viewModel.auditAgentFilter = .claudeCode
        XCTAssertEqual(viewModel.filteredAuditEntries.count, 1)
        XCTAssertEqual(viewModel.filteredAuditEntries.first?.agent, .claudeCode)
    }

    func testAuditRiskFilter() {
        engine.seedDefaultRules()

        // Low risk (Read) and Medium risk (Write)
        let req1 = PolicyRequest(sessionID: "s1", agent: "claude-code", tool: "Read", arguments: nil, cwd: nil)
        let req2 = PolicyRequest(sessionID: "s2", agent: "claude-code", tool: "Write", arguments: ["file_path": "/tmp/test.swift"], cwd: nil)
        _ = engine.evaluate(request: req1)
        _ = engine.evaluate(request: req2)

        viewModel.refresh()
        XCTAssertEqual(viewModel.auditEntries.count, 2)

        viewModel.auditRiskFilter = .low
        XCTAssertEqual(viewModel.filteredAuditEntries.count, 1)
    }

    // MARK: - Connected Agents

    func testConnectedAgentsCount() {
        engine.seedDefaultRules()

        let req1 = PolicyRequest(sessionID: "s1", agent: "claude-code", tool: "Read", arguments: nil, cwd: nil)
        let req2 = PolicyRequest(sessionID: "s2", agent: "desktop-commander", tool: "Read", arguments: nil, cwd: nil)
        _ = engine.evaluate(request: req1)
        _ = engine.evaluate(request: req2)

        viewModel.refresh()
        XCTAssertEqual(viewModel.connectedAgentsCount, 2)
    }
}
