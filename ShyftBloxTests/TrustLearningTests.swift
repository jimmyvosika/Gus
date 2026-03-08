import XCTest
import SwiftData
@testable import ShyftBlox

final class TrustLearningTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var engine: PolicyEngine!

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
    }

    override func tearDown() {
        engine = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Record User Approval

    func testRecordUserApprovalCreatesPattern() {
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/test.swift"],
            cwd: nil
        )
        engine.recordUserApproval(request: request, projectID: nil)

        let patterns = engine.allTrustPatterns()
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns.first?.toolSignature, "Write:*.swift")
        XCTAssertEqual(patterns.first?.approvalCount, 1)
        XCTAssertFalse(patterns.first!.isAutoApproved)
    }

    func testRecordMultipleApprovalsIncrementsCount() {
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/test.swift"],
            cwd: nil
        )
        engine.recordUserApproval(request: request, projectID: nil)
        engine.recordUserApproval(request: request, projectID: nil)

        let patterns = engine.allTrustPatterns()
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns.first?.approvalCount, 2)
    }

    func testRecordThreeApprovalsAutoApproves() {
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/test.swift"],
            cwd: nil
        )
        engine.recordUserApproval(request: request, projectID: nil)
        engine.recordUserApproval(request: request, projectID: nil)
        engine.recordUserApproval(request: request, projectID: nil)

        let patterns = engine.allTrustPatterns()
        XCTAssertEqual(patterns.first?.approvalCount, 3)
        XCTAssertTrue(patterns.first!.isAutoApproved)
    }

    func testDifferentToolsCreateSeparatePatterns() {
        let req1 = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/test.swift"],
            cwd: nil
        )
        let req2 = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Bash",
            arguments: ["command": "npm test"],
            cwd: nil
        )
        engine.recordUserApproval(request: req1, projectID: nil)
        engine.recordUserApproval(request: req2, projectID: nil)

        let patterns = engine.allTrustPatterns()
        XCTAssertEqual(patterns.count, 2)
    }

    // MARK: - Trust Pattern in Evaluation

    func testAutoApprovedPatternBypassesRules() {
        engine.seedDefaultRules()

        // Create an auto-approved trust pattern for Write:*.swift
        let pattern = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        pattern.recordApproval()
        pattern.recordApproval()
        pattern.recordApproval() // triggers auto-approve
        context.insert(pattern)
        try! context.save()

        // Write to a .swift file should now auto-approve (normally would "ask")
        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/src/App.swift"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "approve")
        XCTAssertTrue(decision.reason?.contains("Trust pattern") ?? false)
    }

    func testNonAutoApprovedPatternDoesNotBypass() {
        engine.seedDefaultRules()

        // Create a trust pattern with only 1 approval (below threshold)
        let pattern = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        pattern.recordApproval()
        context.insert(pattern)
        try! context.save()

        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file_path": "/project/src/App.swift"],
            cwd: nil
        )
        let decision = engine.evaluate(request: request)
        // Should fall through to rules, which should "ask" for Write
        XCTAssertEqual(decision.decision, "ask")
    }

    // MARK: - All Trust Patterns

    func testAllTrustPatternsSortedByApprovalCount() {
        let p1 = TrustPattern(agent: .claudeCode, toolSignature: "Write:*.swift")
        p1.recordApproval()
        let p2 = TrustPattern(agent: .claudeCode, toolSignature: "Bash(npm)")
        p2.recordApproval()
        p2.recordApproval()
        p2.recordApproval()

        context.insert(p1)
        context.insert(p2)
        try! context.save()

        let patterns = engine.allTrustPatterns()
        XCTAssertEqual(patterns.count, 2)
        XCTAssertEqual(patterns.first?.toolSignature, "Bash(npm)")
        XCTAssertEqual(patterns.first?.approvalCount, 3)
    }
}
