import XCTest
import SwiftData
@testable import Gus

final class BudgetEnforcementTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([PersonalityBudget.self, TokenUsageRecord.self, BudgetAlertRecord.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    // MARK: - PersonalityBudget Model

    func testPersonalityBudgetDefaults() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 5000)
        context.insert(budget)

        XCTAssertEqual(budget.personalityID, "systems-architect")
        XCTAssertEqual(budget.monthlyLimitCents, 5000)
        XCTAssertEqual(budget.softWarningPercent, 80)
        XCTAssertEqual(budget.currentMonthSpendCents, 0)
        XCTAssertFalse(budget.isPaused)
    }

    func testPersonalityBudgetUnlimited() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "code-reviewer")
        context.insert(budget)

        XCTAssertEqual(budget.monthlyLimitCents, 0) // unlimited
    }

    // MARK: - BudgetEnforcementService

    func testCanExecuteAllowedWhenNoBudget() throws {
        let context = try makeContext()
        let service = BudgetEnforcementService(modelContext: context)

        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .allowed)
    }

    func testCanExecuteAllowedWhenUnlimited() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 0)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .allowed)
    }

    func testCanExecuteAllowedUnderThreshold() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 500 // 50%
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .allowed)
    }

    func testCanExecuteWarningAtSoftThreshold() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 850 // 85% > 80% default warning
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        if case .warning(let percent) = status {
            XCTAssertEqual(percent, 85)
        } else {
            XCTFail("Expected .warning, got \(status)")
        }
    }

    func testCanExecutePausedAtLimit() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 1000 // 100%
        budget.isPaused = true
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .paused)
    }

    func testRecordSpendIncrements() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.recordSpend(personalityID: "systems-architect", cents: 200)

        XCTAssertEqual(budget.currentMonthSpendCents, 200)
    }

    func testRecordSpendPausesAtLimit() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 900
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.recordSpend(personalityID: "systems-architect", cents: 150)

        XCTAssertTrue(budget.isPaused)
        XCTAssertEqual(budget.currentMonthSpendCents, 1050)
    }

    func testResumeUnpausesBudget() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.isPaused = true
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.resume(personalityID: "systems-architect")

        XCTAssertFalse(budget.isPaused)
    }

    func testResetIfNewMonthZeroesSpend() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 800
        budget.isPaused = true
        // Set lastResetDate to last month
        budget.lastResetDate = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.resetIfNewMonth()

        XCTAssertEqual(budget.currentMonthSpendCents, 0)
        XCTAssertFalse(budget.isPaused)
    }

    func testResetIfNewMonthDoesNothingThisMonth() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 800
        // lastResetDate is today (default)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.resetIfNewMonth()

        XCTAssertEqual(budget.currentMonthSpendCents, 800) // unchanged
    }

    func testSetBudgetCreatesNew() throws {
        let context = try makeContext()
        let service = BudgetEnforcementService(modelContext: context)
        service.setBudget(personalityID: "systems-architect", monthlyLimitCents: 5000)

        let budgets = service.budgets()
        XCTAssertEqual(budgets.count, 1)
        XCTAssertEqual(budgets.first?.monthlyLimitCents, 5000)
    }

    func testSetBudgetUpdatesExisting() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.setBudget(personalityID: "systems-architect", monthlyLimitCents: 5000)

        XCTAssertEqual(budget.monthlyLimitCents, 5000)
        XCTAssertEqual(service.budgets().count, 1) // no duplicate
    }

    func testSetAllBudgets() throws {
        let context = try makeContext()
        let b1 = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        let b2 = PersonalityBudget(personalityID: "code-reviewer", monthlyLimitCents: 2000)
        context.insert(b1)
        context.insert(b2)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.setAllBudgets(monthlyLimitCents: 3000)

        XCTAssertEqual(b1.monthlyLimitCents, 3000)
        XCTAssertEqual(b2.monthlyLimitCents, 3000)
    }
}
