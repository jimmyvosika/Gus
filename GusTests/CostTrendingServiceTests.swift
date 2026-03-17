import XCTest
import SwiftData
@testable import Gus

final class CostTrendingServiceTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([TokenUsageRecord.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testTodaySpendAggregation() throws {
        let context = try makeContext()
        let r1 = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 100, outputTokens: 50, totalTokens: 150, estimatedCostCents: 10)
        let r2 = TokenUsageRecord(provider: .openai, model: "gpt-4", inputTokens: 200, outputTokens: 100, totalTokens: 300, estimatedCostCents: 25)
        context.insert(r1)
        context.insert(r2)
        try context.save()

        let service = CostTrendingService(modelContext: context)
        service.refresh()
        XCTAssertEqual(service.todaySpendCents, 35)
    }

    func testPerModelBreakdown() throws {
        let context = try makeContext()
        let r1 = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 100, outputTokens: 50, totalTokens: 150, estimatedCostCents: 10)
        let r2 = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 200, outputTokens: 100, totalTokens: 300, estimatedCostCents: 20)
        let r3 = TokenUsageRecord(provider: .openai, model: "gpt-4", inputTokens: 50, outputTokens: 25, totalTokens: 75, estimatedCostCents: 5)
        context.insert(r1)
        context.insert(r2)
        context.insert(r3)
        try context.save()

        let service = CostTrendingService(modelContext: context)
        service.refresh()
        XCTAssertEqual(service.perModelBreakdown.count, 2)
        let claude = service.perModelBreakdown.first { $0.provider == "claude" }
        XCTAssertNotNil(claude)
        XCTAssertEqual(claude?.totalCostCents, 30)
        XCTAssertEqual(claude?.totalTokens, 450)
    }

    func testProjectedWeeklyDoesNotDivideByZero() throws {
        let context = try makeContext()
        let service = CostTrendingService(modelContext: context)
        service.refresh()
        XCTAssertEqual(service.projectedWeeklyCents, 0)
    }
}
