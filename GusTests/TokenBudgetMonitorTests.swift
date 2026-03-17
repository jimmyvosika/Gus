import XCTest
import SwiftData
@testable import Gus

final class TokenBudgetMonitorTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            TokenUsageRecord.self,
            BudgetAlertRecord.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testBudgetAlertRecordDefaults() throws {
        let context = try makeContext()
        let taskID = UUID()
        let record = BudgetAlertRecord(taskID: taskID, threshold: 80)
        context.insert(record)

        XCTAssertEqual(record.taskID, taskID)
        XCTAssertEqual(record.threshold, 80)
        XCTAssertNotNil(record.firedAt)
    }

    func testTokenUsageRecordHasTaskID() throws {
        let context = try makeContext()
        let taskID = UUID()
        let record = TokenUsageRecord(
            provider: .claude,
            model: "claude-3",
            inputTokens: 100,
            outputTokens: 50,
            totalTokens: 150,
            estimatedCostCents: 1,
            contextLabel: "test",
            projectID: nil
        )
        record.taskID = taskID
        context.insert(record)
        try context.save()

        XCTAssertEqual(record.taskID, taskID)
    }

    // MARK: - TokenBudgetMonitor

    func testUtilizationPercentWithEstimate() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 300, outputTokens: 200, totalTokens: 500, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let util = monitor.utilizationPercent(for: taskID, estimatedTokens: 1000)
        XCTAssertEqual(util, 50.0, accuracy: 0.1)
    }

    func testShouldWarnAt80Percent() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 500, outputTokens: 350, totalTokens: 850, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let alert = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNotNil(alert)
        XCTAssertEqual(alert?.threshold, 80)
    }

    func testShouldNotWarnBelowFirstThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 300, outputTokens: 200, totalTokens: 500, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let alert = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNil(alert)
    }

    func testShouldWarnFiresOnlyOncePerThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 500, outputTokens: 350, totalTokens: 850, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let alert1 = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNotNil(alert1)

        let alert2 = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNil(alert2)
    }

    func testShouldPauseAtThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 1200, outputTokens: 900, totalTokens: 2100, estimatedCostCents: 10)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        XCTAssertTrue(monitor.shouldPause(for: taskID, estimatedTokens: 1000))
    }

    func testShouldPauseAtAbsoluteCeiling() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 1_200_000, outputTokens: 900_000, totalTokens: 2_100_000, estimatedCostCents: 100)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        XCTAssertTrue(monitor.shouldPause(for: taskID, estimatedTokens: 10_000_000))
    }

    func testShouldNotPauseBelowThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 300, outputTokens: 200, totalTokens: 500, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        XCTAssertFalse(monitor.shouldPause(for: taskID, estimatedTokens: 1000))
    }
}
