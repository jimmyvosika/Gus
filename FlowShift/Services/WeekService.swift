import Foundation
import SwiftData

@Observable
final class WeekService {
    private let modelContext: ModelContext
    var weekStartDay: Int // Calendar weekday: 1=Sun, 2=Mon, etc.

    init(modelContext: ModelContext, weekStartDay: Int = 2) {
        self.modelContext = modelContext
        self.weekStartDay = weekStartDay
    }

    /// Get or create the Week record for the current calendar week
    func getOrCreateCurrentWeek(at date: Date = Date()) -> Week {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay

        let weekStart = date.startOfWeek(using: cal)
        let weekEnd = date.endOfWeek(using: cal)

        // Try to find existing week
        let descriptor = FetchDescriptor<Week>(
            predicate: #Predicate { $0.startDate == weekStart }
        )
        if let existing = try? modelContext.fetch(descriptor).first {
            return existing
        }

        // Create new week
        let week = Week(startDate: weekStart, endDate: weekEnd)
        modelContext.insert(week)
        try? modelContext.save()
        return week
    }

    /// Total minutes logged for a project in a given week
    func minutesLogged(for project: Project, in week: Week) -> Int {
        let start = week.startDate
        let end = week.endDate
        let projectID = project.id

        let descriptor = FetchDescriptor<Session>(
            predicate: #Predicate<Session> {
                $0.project?.id == projectID &&
                $0.startTimestamp >= start &&
                $0.startTimestamp <= end
            }
        )

        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        let totalSeconds = sessions.reduce(0) { $0 + $1.activeSeconds }
        return totalSeconds / 60
    }

    /// Effective goal for a project in a week (base + carryover + adjusted)
    func effectiveGoal(for project: Project, in week: Week) -> Int {
        let base = project.weeklyGoalMinutes
        let overrides = week.overrides ?? []
        let projectID = project.id
        let override = overrides.first { $0.project?.id == projectID }

        let carryover = override?.carryoverMinutes ?? 0
        let adjusted = override?.adjustedGoalMinutes ?? 0

        return base + carryover + adjusted
    }

    /// Remaining minutes for a project in a week
    func remainingMinutes(for project: Project, in week: Week) -> Int {
        let goal = effectiveGoal(for: project, in: week)
        let done = minutesLogged(for: project, in: week)
        return max(0, goal - done)
    }

    /// Compute shortfall at end of week
    func computeShortfall(for project: Project, in week: Week) -> Int {
        let goal = effectiveGoal(for: project, in: week)
        let done = minutesLogged(for: project, in: week)
        return max(0, goal - done)
    }

    /// Perform week rollover: compute carryover and create new week
    func rolloverWeek(
        from oldWeek: Week,
        projects: [Project],
        carryoverMode: CarryoverMode,
        carryoverLimitMinutes: Int = 120
    ) -> Week {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay
        let newStart = cal.date(byAdding: .day, value: 1, to: oldWeek.endDate) ?? Date()
        let newWeek = Week(
            startDate: newStart.startOfWeek(using: cal),
            endDate: newStart.endOfWeek(using: cal)
        )
        modelContext.insert(newWeek)

        for project in projects where project.isActive {
            let shortfall = computeShortfall(for: project, in: oldWeek)
            let carryover: Int
            switch carryoverMode {
            case .none: carryover = 0
            case .full: carryover = shortfall
            case .limited: carryover = min(shortfall, carryoverLimitMinutes)
            }

            if carryover > 0 {
                let override = WeeklyOverride(
                    week: newWeek,
                    project: project,
                    carryoverMinutes: carryover
                )
                modelContext.insert(override)
            }
        }

        try? modelContext.save()
        return newWeek
    }

    /// Clear carryover for a week
    func clearWeek(_ week: Week) {
        week.isCleared = true
        week.clearedAt = Date()
        for override in (week.overrides ?? []) {
            override.carryoverMinutes = 0
            override.adjustedGoalMinutes = nil
        }
        try? modelContext.save()
    }
}
