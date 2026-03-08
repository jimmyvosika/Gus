import XCTest
import SwiftData
@testable import ShyftBlox

final class PolicyEngineTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var engine: PolicyEngine!
    var project: Project!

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

        project = Project(name: "TestProject", colorHex: "#FF0000", weeklyGoalMinutes: 420)
        project.localFolderPath = "/Users/test/Projects/TestProject"
        context.insert(project)
        try! context.save()
    }

    override func tearDown() {
        engine = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Risk Classification Tests

    func testReadToolIsLowRisk() {
        let risk = engine.classifyRisk(tool: "Read", arguments: nil, cwd: nil)
        XCTAssertEqual(risk, .low)
    }

    func testGlobToolIsLowRisk() {
        let risk = engine.classifyRisk(tool: "Glob", arguments: nil, cwd: nil)
        XCTAssertEqual(risk, .low)
    }

    func testGrepToolIsLowRisk() {
        let risk = engine.classifyRisk(tool: "Grep", arguments: nil, cwd: nil)
        XCTAssertEqual(risk, .low)
    }

    func testWriteToolIsMediumRisk() {
        let risk = engine.classifyRisk(tool: "Write", arguments: ["file_path": "/tmp/test.swift"], cwd: nil)
        XCTAssertEqual(risk, .medium)
    }

    func testEditToolIsMediumRisk() {
        let risk = engine.classifyRisk(tool: "Edit", arguments: nil, cwd: nil)
        XCTAssertEqual(risk, .medium)
    }

    func testBashGitStatusIsLowRisk() {
        let risk = engine.classifyRisk(
            tool: "Bash",
            arguments: ["command": "git status"],
            cwd: nil
        )
        XCTAssertEqual(risk, .low)
    }

    func testBashNpmTestIsLowRisk() {
        let risk = engine.classifyRisk(
            tool: "Bash",
            arguments: ["command": "npm test"],
            cwd: nil
        )
        XCTAssertEqual(risk, .low)
    }

    func testBashRmRfIsHighRisk() {
        let risk = engine.classifyRisk(
            tool: "Bash",
            arguments: ["command": "rm -rf ./build"],
            cwd: nil
        )
        XCTAssertEqual(risk, .high)
    }

    func testBashGitPushForceIsHighRisk() {
        let risk = engine.classifyRisk(
            tool: "Bash",
            arguments: ["command": "git push --force origin main"],
            cwd: nil
        )
        XCTAssertEqual(risk, .high)
    }

    func testBashSudoIsCriticalRisk() {
        let risk = engine.classifyRisk(
            tool: "Bash",
            arguments: ["command": "sudo rm -rf /tmp/test"],
            cwd: nil
        )
        XCTAssertEqual(risk, .critical)
    }

    func testCredentialPathIsCritical() {
        let risk = engine.classifyRisk(
            tool: "Write",
            arguments: ["file_path": "/project/.env"],
            cwd: nil
        )
        XCTAssertEqual(risk, .critical)
    }

    func testSSHKeyPathIsCritical() {
        let risk = engine.classifyRisk(
            tool: "Read",
            arguments: ["file_path": "/Users/test/.ssh/id_rsa"],
            cwd: nil
        )
        XCTAssertEqual(risk, .critical)
    }

    func testBashGenericCommandIsMedium() {
        let risk = engine.classifyRisk(
            tool: "Bash",
            arguments: ["command": "python3 script.py"],
            cwd: nil
        )
        XCTAssertEqual(risk, .medium)
    }

    // MARK: - Tool Signature Tests

    func testBashSignatureExtractsBaseCommand() {
        let sig = engine.buildToolSignature(
            tool: "Bash",
            arguments: ["command": "npm test --verbose"]
        )
        XCTAssertEqual(sig, "Bash(npm)")
    }

    func testWriteSignatureUsesExtension() {
        let sig = engine.buildToolSignature(
            tool: "Write",
            arguments: ["file_path": "/project/src/App.swift"]
        )
        XCTAssertEqual(sig, "Write:*.swift")
    }

    func testReadSignatureIsJustToolName() {
        let sig = engine.buildToolSignature(tool: "Read", arguments: nil)
        XCTAssertEqual(sig, "Read")
    }

    // MARK: - Default Rules Tests

    func testSeedDefaultRulesCreatesRules() {
        engine.seedDefaultRules()
        let rules = engine.allRules()
        XCTAssertGreaterThan(rules.count, 0)
    }

    func testSeedDefaultRulesIsIdempotent() {
        engine.seedDefaultRules()
        let count1 = engine.allRules().count
        engine.seedDefaultRules()
        let count2 = engine.allRules().count
        XCTAssertEqual(count1, count2)
    }

    // MARK: - Evaluation Tests

    func testEvaluateReadToolApproves() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test-session",
            agent: "claude-code",
            tool: "Read",
            arguments: ["file_path": "/project/src/main.swift"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "approve")
    }

    func testEvaluateWriteToolAsks() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test-session",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/src/main.swift"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "ask")
    }

    func testEvaluateSudoCommandDenied() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test-session",
            agent: "claude-code",
            tool: "Bash",
            arguments: ["command": "sudo rm -rf /"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "deny")
    }

    func testEvaluateCredentialAccessDenied() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test-session",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/.env"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "deny")
    }

    func testEvaluateGitStatusApproves() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test-session",
            agent: "claude-code",
            tool: "Bash",
            arguments: ["command": "git status"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "approve")
    }

    // MARK: - Audit Logging Tests

    func testEvaluateCreatesAuditEntry() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test-session",
            agent: "claude-code",
            tool: "Read",
            arguments: nil,
            cwd: nil
        )
        _ = engine.evaluate(request: request)

        let entries = engine.recentAuditEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.tool, "Read")
        XCTAssertEqual(entries.first?.agentRaw, "claude-code")
    }

    func testDecisionCounterIncrements() {
        engine.seedDefaultRules()
        XCTAssertEqual(engine.decisionsToday, 0)

        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Read",
            arguments: nil,
            cwd: nil
        )
        _ = engine.evaluate(request: request)
        XCTAssertEqual(engine.decisionsToday, 1)

        _ = engine.evaluate(request: request)
        XCTAssertEqual(engine.decisionsToday, 2)
    }

    // MARK: - Project Resolution Tests

    func testEvaluateResolvesProjectFromCwd() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Read",
            arguments: nil,
            cwd: "/Users/test/Projects/TestProject/src"
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.projectID, project.id.uuidString)
    }

    func testEvaluateNoProjectForUnknownCwd() {
        engine.seedDefaultRules()
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Read",
            arguments: nil,
            cwd: "/Users/test/SomeOtherProject"
        )
        let decision = engine.evaluate(request: request)
        XCTAssertNil(decision.projectID)
    }

    // MARK: - Toggle Tests

    func testToggleEnabled() {
        XCTAssertTrue(engine.isEnabled)
        engine.toggleEnabled()
        XCTAssertFalse(engine.isEnabled)
        engine.toggleEnabled()
        XCTAssertTrue(engine.isEnabled)
    }

    // MARK: - Risk Level Comparison Tests

    func testRiskLevelComparison() {
        XCTAssertTrue(RiskLevel.low < RiskLevel.medium)
        XCTAssertTrue(RiskLevel.medium < RiskLevel.high)
        XCTAssertTrue(RiskLevel.high < RiskLevel.critical)
    }

    // MARK: - Trust Pattern Tests

    func testTrustPatternRecordsApproval() {
        let pattern = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        XCTAssertEqual(pattern.approvalCount, 0)
        XCTAssertFalse(pattern.isAutoApproved)

        pattern.recordApproval()
        XCTAssertEqual(pattern.approvalCount, 1)
        XCTAssertFalse(pattern.isAutoApproved)

        pattern.recordApproval()
        pattern.recordApproval()
        XCTAssertEqual(pattern.approvalCount, 3)
        XCTAssertTrue(pattern.isAutoApproved)
    }

    // MARK: - Policy Enum Tests

    func testPolicyActionLabels() {
        XCTAssertEqual(PolicyAction.approve.label, "Auto-Approve")
        XCTAssertEqual(PolicyAction.deny.label, "Deny")
        XCTAssertEqual(PolicyAction.ask.label, "Ask User")
    }

    func testAgentTypeLabels() {
        XCTAssertEqual(AgentType.claudeCode.label, "Claude Code")
        XCTAssertEqual(AgentType.desktopCommander.label, "Desktop Commander")
    }

    func testRiskLevelColors() {
        XCTAssertEqual(RiskLevel.low.color, "#29C07F")
        XCTAssertEqual(RiskLevel.critical.color, "#E44B4B")
    }
}
