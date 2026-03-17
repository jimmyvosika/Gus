import Foundation
import SwiftData
import os

enum BudgetStatus: Sendable, Equatable {
    case allowed
    case warning(percent: Int)
    case paused
}

@Observable
final class BudgetEnforcementService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "BudgetEnforcement")
    var auditLedger: AuditLedgerService?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Enforcement

    /// Check if a personality is allowed to execute based on its monthly budget.
    func canExecute(personalityID: String) -> BudgetStatus {
        guard let budget = fetchBudget(for: personalityID) else { return .allowed }
        guard budget.monthlyLimitCents > 0 else { return .allowed } // unlimited

        if budget.isPaused {
            return .paused
        }

        let percent = budget.currentMonthSpendCents * 100 / budget.monthlyLimitCents
        if percent >= 100 {
            return .paused
        } else if percent >= budget.softWarningPercent {
            return .warning(percent: percent)
        }
        return .allowed
    }

    /// Record cost for a personality. May trigger pause if budget exceeded.
    func recordSpend(personalityID: String, cents: Int) {
        guard cents > 0 else { return }

        let budget: PersonalityBudget
        if let existing = fetchBudget(for: personalityID) {
            budget = existing
        } else {
            // No budget configured — nothing to enforce
            return
        }

        guard budget.monthlyLimitCents > 0 else { return } // unlimited

        budget.currentMonthSpendCents += cents

        let percent = budget.currentMonthSpendCents * 100 / budget.monthlyLimitCents
        if percent >= 100 && !budget.isPaused {
            budget.isPaused = true
            logger.warning("Budget exceeded for \(personalityID): \(budget.currentMonthSpendCents)¢ / \(budget.monthlyLimitCents)¢")
            auditLedger?.recordBudget(.budgetPaused(spentCents: budget.currentMonthSpendCents, limitCents: budget.monthlyLimitCents), personalityID: personalityID)
        }

        try? modelContext.save()
    }

    /// Manual resume — allows execution to continue even if over budget.
    func resume(personalityID: String) {
        guard let budget = fetchBudget(for: personalityID) else { return }
        budget.isPaused = false
        auditLedger?.recordBudget(.budgetResumed, personalityID: personalityID)
        try? modelContext.save()
        logger.info("Budget resumed for \(personalityID)")
    }

    // MARK: - Monthly Reset

    /// Reset all budgets where lastResetDate is in a previous calendar month.
    func resetIfNewMonth() {
        let desc = FetchDescriptor<PersonalityBudget>()
        guard let budgets = try? modelContext.fetch(desc) else { return }

        let calendar = Calendar.current
        let now = Date()

        for budget in budgets {
            let resetMonth = calendar.component(.month, from: budget.lastResetDate)
            let resetYear = calendar.component(.year, from: budget.lastResetDate)
            let currentMonth = calendar.component(.month, from: now)
            let currentYear = calendar.component(.year, from: now)

            if resetYear < currentYear || (resetYear == currentYear && resetMonth < currentMonth) {
                let previousSpend = budget.currentMonthSpendCents
                budget.currentMonthSpendCents = 0
                budget.isPaused = false
                budget.lastResetDate = now
                auditLedger?.recordBudget(.budgetReset(previousSpendCents: previousSpend), personalityID: budget.personalityID)
                logger.info("Monthly reset for \(budget.personalityID)")
            }
        }

        try? modelContext.save()
    }

    // MARK: - CRUD

    /// Get all personality budgets.
    func budgets() -> [PersonalityBudget] {
        let desc = FetchDescriptor<PersonalityBudget>(sortBy: [SortDescriptor(\.personalityID)])
        return (try? modelContext.fetch(desc)) ?? []
    }

    /// Set or create a budget for a personality.
    func setBudget(personalityID: String, monthlyLimitCents: Int) {
        if let existing = fetchBudget(for: personalityID) {
            existing.monthlyLimitCents = monthlyLimitCents
        } else {
            let budget = PersonalityBudget(personalityID: personalityID, monthlyLimitCents: monthlyLimitCents)
            modelContext.insert(budget)
        }
        try? modelContext.save()
    }

    /// Set the same monthly limit on all existing budgets.
    func setAllBudgets(monthlyLimitCents: Int) {
        for budget in budgets() {
            budget.monthlyLimitCents = monthlyLimitCents
        }
        try? modelContext.save()
    }

    // MARK: - Private

    private func fetchBudget(for personalityID: String) -> PersonalityBudget? {
        let desc = FetchDescriptor<PersonalityBudget>(
            predicate: #Predicate<PersonalityBudget> { $0.personalityID == personalityID }
        )
        return try? modelContext.fetch(desc).first
    }
}
