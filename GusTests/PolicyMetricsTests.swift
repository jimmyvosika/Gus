import XCTest
import SwiftData
@testable import Gus

final class PolicyMetricsTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for:
            PolicyMetrics.self, PolicyAuditEntry.self, PolicyRule.self,
            TrustPattern.self, Project.self, ProjectRules.self,
            configurations: config
        )
        return ModelContext(container)
    }

    func testMetricsModelDefaults() {
        let m = PolicyMetrics()
        XCTAssertEqual(m.totalApproved, 0)
        XCTAssertEqual(m.totalDenied, 0)
        XCTAssertEqual(m.totalAsked, 0)
        XCTAssertEqual(m.totalDecisions, 0)
        XCTAssertEqual(m.approvalRate, 0)
    }

    func testApprovalRateComputation() {
        let m = PolicyMetrics()
        m.totalApproved = 7
        m.totalDenied = 2
        m.totalAsked = 1
        XCTAssertEqual(m.totalDecisions, 10)
        XCTAssertEqual(m.approvalRate, 70.0)
    }

    func testByRiskRoundTrip() {
        let m = PolicyMetrics()
        m.byRisk = ["low": 5, "medium": 3, "high": 1, "critical": 0]
        XCTAssertEqual(m.byRisk["low"], 5)
        XCTAssertEqual(m.byRisk["medium"], 3)
    }

    func testByAgentRoundTrip() {
        let m = PolicyMetrics()
        m.byAgent = ["claude-code": 10, "desktop-commander": 5]
        XCTAssertEqual(m.byAgent["claude-code"], 10)
    }

    func testComputeDailyMetrics() throws {
        let ctx = try makeContext()

        let e1 = PolicyAuditEntry(agent: .claudeCode, tool: "Read", riskLevel: .low, decision: .approved)
        let e2 = PolicyAuditEntry(agent: .claudeCode, tool: "Write", riskLevel: .medium, decision: .asked)
        let e3 = PolicyAuditEntry(agent: .desktopCommander, tool: "Bash", riskLevel: .high, decision: .denied)
        ctx.insert(e1)
        ctx.insert(e2)
        ctx.insert(e3)
        try ctx.save()

        let metrics = PolicyMetricsService.computeDailyMetrics(for: Date(), modelContext: ctx)
        XCTAssertEqual(metrics.totalApproved, 1)
        XCTAssertEqual(metrics.totalDenied, 1)
        XCTAssertEqual(metrics.totalAsked, 1)
        XCTAssertEqual(metrics.byRisk["low"], 1)
        XCTAssertEqual(metrics.byRisk["medium"], 1)
        XCTAssertEqual(metrics.byRisk["high"], 1)
        XCTAssertEqual(metrics.byAgent["claude-code"], 2)
        XCTAssertEqual(metrics.byAgent["desktop-commander"], 1)
    }

    func testMetricsDateRange() throws {
        let ctx = try makeContext()
        let m1 = PolicyMetrics()
        m1.date = Calendar.current.date(byAdding: .day, value: -2, to: Date())!
        m1.totalApproved = 5
        let m2 = PolicyMetrics()
        m2.date = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        m2.totalApproved = 10
        ctx.insert(m1)
        ctx.insert(m2)
        try ctx.save()

        let start = Calendar.current.date(byAdding: .day, value: -3, to: Date())!
        let results = PolicyMetricsService.metrics(from: start, to: Date(), modelContext: ctx)
        XCTAssertEqual(results.count, 2)
    }

    func testRiskDistributionAcrossDays() throws {
        let ctx = try makeContext()
        let m1 = PolicyMetrics()
        m1.date = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        m1.byRisk = ["low": 3, "high": 1]
        let m2 = PolicyMetrics()
        m2.date = Date()
        m2.byRisk = ["low": 2, "medium": 4]
        ctx.insert(m1)
        ctx.insert(m2)
        try ctx.save()

        let start = Calendar.current.date(byAdding: .day, value: -2, to: Date())!
        let dist = PolicyMetricsService.riskDistribution(from: start, to: Date(), modelContext: ctx)
        XCTAssertEqual(dist["low"], 5)
        XCTAssertEqual(dist["medium"], 4)
        XCTAssertEqual(dist["high"], 1)
    }
}
