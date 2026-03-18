import XCTest
import SwiftData
@testable import Gus

final class RuleConflictTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for:
            PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
            PolicyMetrics.self, Project.self, ProjectRules.self,
            configurations: config
        )
        return ModelContext(container)
    }

    func testNoConflictsWhenSameAction() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Rule A", toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Rule B", toolPattern: "Bash", action: .approve, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertTrue(conflicts.isEmpty, "Same action should not be a conflict")
    }

    func testConflictDetectedDifferentActions() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow Bash", toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Bash", toolPattern: "Bash", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.name, "Deny Bash")
    }

    func testWildcardConflictsWithSpecific() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow all", toolPattern: "*", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Write", toolPattern: "Write", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertEqual(conflicts.count, 1)
    }

    func testNoConflictDifferentAgents() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow Claude Bash", agent: .claudeCode, toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny DC Bash", agent: .desktopCommander, toolPattern: "Bash", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertTrue(conflicts.isEmpty, "Different agents should not conflict")
    }

    func testDisabledRulesNotConsidered() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow Bash", toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Bash", toolPattern: "Bash", action: .deny, priority: 20)
        r2.isEnabled = false
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertTrue(conflicts.isEmpty, "Disabled rules should not be considered")
    }

    func testPipePatternOverlap() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow reads", toolPattern: "Read|Glob|Grep", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Glob", toolPattern: "Glob", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertEqual(conflicts.count, 1)
    }
}
