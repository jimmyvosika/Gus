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
}
