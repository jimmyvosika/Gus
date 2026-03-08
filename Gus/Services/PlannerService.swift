import Foundation
import SwiftData

/// A single suggestion in the queue
struct BlockSuggestion: Identifiable {
    let id = UUID()
    let projectID: UUID
    let projectName: String
    let projectColorHex: String
    let durationMinutes: Int
    let score: Double
}

/// Per-project summary for today (menu bar display)
struct ProjectDaySummary: Identifiable {
    let id = UUID()
    let projectID: UUID
    let projectName: String
    let projectColorHex: String
    let remainingMinutes: Int
    let isScheduledNow: Bool
}

/// A planned block in a day plan
struct PlannedBlock: Identifiable {
    let id = UUID()
    let projectID: UUID
    let projectName: String
    let projectColorHex: String
    let durationMinutes: Int
}

/// One day's worth of planned blocks
struct DayPlan: Identifiable {
    let id = UUID()
    let date: Date
    let dayLabel: String
    let isToday: Bool
    let dayOffset: Int
    var blocks: [PlannedBlock]
}

@Observable
final class PlannerService {
    private let modelContext: ModelContext
    private let weekService: WeekService

    /// Optional work graph service for urgency boost from open work items
    var workGraphService: WorkGraphService?

    var currentQueue: [BlockSuggestion] = []
    var nextBlock: BlockSuggestion?
    var weekPlan: [DayPlan] = []
    var projectSummaries: [ProjectDaySummary] = []

    init(modelContext: ModelContext, weekService: WeekService) {
        self.modelContext = modelContext
        self.weekService = weekService
    }

    // MARK: - Pace Adjustment

    /// Pro-rate remaining to avoid inflated urgency when starting mid-week
    func paceAdjustedRemaining(
        for project: Project,
        in week: Week,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard let rules = project.rules else { return 0 }
        let actualRemaining = weekService.remainingMinutes(for: project, in: week)
        guard actualRemaining > 0 else { return 0 }

        // Use slot-based scheduling if available, fall back to bucket system
        let totalAllowed: Int
        let daysLeft: Int
        if !rules.allowedSlots.isEmpty {
            totalAllowed = ScheduleService.totalAllowedDaysInWeek(allowedSlots: rules.allowedSlots)
            daysLeft = ScheduleService.allowedDaysLeft(allowedSlots: rules.allowedSlots, from: date, calendar: calendar)
        } else {
            totalAllowed = BucketService.totalAllowedDaysInWeek(dayMask: rules.dayMask)
            daysLeft = BucketService.allowedDaysLeft(dayMask: rules.dayMask, from: date, calendar: calendar)
        }
        guard totalAllowed > 0 else { return actualRemaining }
        guard daysLeft > 0 else { return actualRemaining }

        let effectiveGoalMinutes = weekService.effectiveGoal(for: project, in: week)
        let proRatedGoal = effectiveGoalMinutes * daysLeft / totalAllowed
        return min(actualRemaining, proRatedGoal)
    }

    // MARK: - Scoring

    func computeScore(
        for project: Project,
        in week: Week,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday,
        overrideRemaining: Int? = nil
    ) -> Double {
        guard let rules = project.rules else { return 0 }

        // Eligibility and preference multiplier (slot-based or bucket fallback)
        let bucketMult: Double
        let allowedDays: Double
        if !rules.allowedSlots.isEmpty {
            bucketMult = ScheduleService.preferenceMultiplier(
                allowedSlots: rules.allowedSlots,
                preferredSlots: rules.preferredSlots,
                at: date
            )
            allowedDays = Double(max(1, ScheduleService.allowedDaysLeft(allowedSlots: rules.allowedSlots, from: date)))
        } else {
            // Day eligibility (legacy)
            if let day = BucketService.weekday(for: date),
               !day.isIn(mask: rules.dayMask) {
                return 0
            }
            bucketMult = BucketService.bucketPreferenceMultiplier(
                bucketMask: rules.bucketMask,
                preferBucketMask: rules.preferBucketMask,
                at: date,
                weekendDefinition: weekendDefinition
            )
            allowedDays = Double(max(1, BucketService.allowedDaysLeft(dayMask: rules.dayMask, from: date)))
        }
        if bucketMult == 0 { return 0 }

        let remaining = Double(overrideRemaining ?? paceAdjustedRemaining(for: project, in: week, at: date))

        // Urgency
        let urgency = remaining / allowedDays

        // Staleness
        let staleness = computeStaleness(for: project)

        // Base score
        var score = (urgency * 1.0) + (staleness * 30.0) + (remaining > 0 ? 10.0 : 0.0)
        score *= project.priorityBoost
        score *= bucketMult

        // Additive boost from open work items (not multiplicative — nudges without dominating)
        if let wg = workGraphService {
            let openCount = wg.openWorkItemCount(for: project.id)
            let estimatedTotal = wg.totalEstimatedMinutes(for: project.id)
            if openCount > 0 {
                score += Double(openCount) * 2.0 + Double(estimatedTotal) / 60.0
            }
        }

        // Penalize completed projects heavily
        if remaining <= 0 {
            if !project.allowOverGoal {
                return 0
            }
            score *= 0.1
        }

        return score
    }

    private func computeStaleness(for project: Project) -> Double {
        let sessions = project.sessions ?? []
        guard let lastSession = sessions.max(by: { $0.endTimestamp < $1.endTimestamp }) else {
            return 1.0 // Never worked on = max staleness
        }
        let hoursSince = min(72, Date().timeIntervalSince(lastSession.endTimestamp) / 3600)
        return min(1.0, hoursSince / 24.0)
    }

    /// Compute a suggestion for a single project (nil if ineligible)
    func computeSuggestion(
        for project: Project,
        in week: Week,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday,
        overrideRemaining: Int? = nil
    ) -> BlockSuggestion? {
        let score = computeScore(
            for: project, in: week, at: date,
            weekendDefinition: weekendDefinition,
            overrideRemaining: overrideRemaining
        )
        guard score > 0 else { return nil }

        let remaining = overrideRemaining ?? paceAdjustedRemaining(for: project, in: week, at: date)
        let daysLeft: Int
        if let rules = project.rules, !rules.allowedSlots.isEmpty {
            daysLeft = max(1, ScheduleService.allowedDaysLeft(allowedSlots: rules.allowedSlots, from: date))
        } else {
            daysLeft = max(1, BucketService.allowedDaysLeft(dayMask: project.rules?.dayMask ?? Weekday.allDays, from: date))
        }
        let duration = Self.selectBlockDuration(
            preferred: project.preferredBlockMinutes,
            min: project.minBlockMinutes,
            max: project.maxBlockMinutes,
            remaining: remaining,
            daysLeft: daysLeft
        )

        return BlockSuggestion(
            projectID: project.id,
            projectName: project.name,
            projectColorHex: project.colorHex,
            durationMinutes: duration,
            score: score
        )
    }

    // MARK: - Block Duration

    static func selectBlockDuration(
        preferred: Int,
        min minBlock: Int,
        max maxBlock: Int,
        remaining: Int,
        daysLeft: Int = 7,
        granularity: Int = 5
    ) -> Int {
        var duration = preferred
        duration = Swift.max(minBlock, Swift.min(maxBlock, duration))

        // Catch-up: when behind with ≤2 days left, suggest larger blocks
        if remaining > preferred && daysLeft <= 2 {
            duration = Swift.min(remaining, maxBlock)
            duration = Swift.max(minBlock, TimeFormatting.roundToGranularity(minutes: duration, granularity: granularity))
        } else if remaining < preferred && remaining > 0 {
            duration = Swift.max(minBlock, TimeFormatting.roundToGranularity(minutes: remaining, granularity: granularity))
        }

        return duration
    }

    // MARK: - Queue Generation

    func generateQueue(
        maxItems: Int = 5,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> [BlockSuggestion] {
        let week = weekService.getOrCreateCurrentWeek(at: date)
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived }
        )
        let projects = (try? modelContext.fetch(descriptor)) ?? []

        // Track simulated remaining per project (pace-adjusted)
        var simulatedRemaining: [UUID: Int] = [:]
        for p in projects {
            simulatedRemaining[p.id] = paceAdjustedRemaining(for: p, in: week, at: date)
        }

        var queue: [BlockSuggestion] = []

        for _ in 0..<maxItems {
            var best: (project: Project, suggestion: BlockSuggestion)?

            for project in projects {
                let simRemaining = simulatedRemaining[project.id] ?? 0
                guard simRemaining > 0 || project.allowOverGoal else { continue }

                if let suggestion = computeSuggestion(
                    for: project, in: week, at: date,
                    weekendDefinition: weekendDefinition,
                    overrideRemaining: simRemaining
                ) {
                    if best == nil || suggestion.score > best!.suggestion.score {
                        best = (project, suggestion)
                    }
                }
            }

            guard let chosen = best else { break }

            queue.append(chosen.suggestion)

            // Subtract duration from simulated remaining
            let newRemaining = (simulatedRemaining[chosen.project.id] ?? 0) - chosen.suggestion.durationMinutes
            simulatedRemaining[chosen.project.id] = max(0, newRemaining)
        }

        return queue
    }

    /// Get the next suggested block
    func nextSuggestion(
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> BlockSuggestion? {
        let queue = generateQueue(maxItems: 1, at: date, weekendDefinition: weekendDefinition)
        return queue.first
    }

    // MARK: - 7-Day Plan

    func generateWeekPlan(
        days: Int = 7,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> [DayPlan] {
        let week = weekService.getOrCreateCurrentWeek(at: date)
        let projects = fetchActiveProjects()
        let cal = Calendar.current

        // Track remaining per project (pace-adjusted)
        var remaining: [UUID: Int] = [:]
        for p in projects {
            remaining[p.id] = paceAdjustedRemaining(for: p, in: week, at: date)
        }

        // Daily capacity target for even distribution across the week.
        // Each day gets roughly totalRemaining/days minutes so Monday
        // doesn't hog all the work.
        let totalRemaining = remaining.values.reduce(0, +)
        let dailyTarget = max(60, totalRemaining / max(1, days))

        var plans: [DayPlan] = []

        for dayOffset in 0..<days {
            guard let dayDate = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: date)) else { continue }

            var blocks: [PlannedBlock] = []

            // Eligible projects for this day, sorted by urgency
            var eligible: [(project: Project, urgency: Double)] = []
            for p in projects {
                guard let rules = p.rules else { continue }

                // Check if project has any allowed slots on this day
                let (dayIndex, _) = ScheduleService.slotIndex(for: dayDate, calendar: cal)
                let isDayAllowed: Bool
                if !rules.allowedSlots.isEmpty {
                    isDayAllowed = (0..<ScheduleService.slotsPerDay).contains { slot in
                        ScheduleService.isSet(in: rules.allowedSlots, day: dayIndex, slot: slot)
                    }
                } else if let weekday = BucketService.weekday(for: dayDate) {
                    isDayAllowed = weekday.isIn(mask: rules.dayMask)
                } else {
                    isDayAllowed = false
                }
                guard isDayAllowed else { continue }

                let rem = remaining[p.id] ?? 0
                guard rem > 0 else { continue }

                let daysLeft: Int
                if !rules.allowedSlots.isEmpty {
                    daysLeft = max(1, ScheduleService.allowedDaysLeft(allowedSlots: rules.allowedSlots, from: dayDate, calendar: cal))
                } else {
                    daysLeft = max(1, BucketService.allowedDaysLeft(dayMask: rules.dayMask, from: dayDate))
                }
                let urgency = Double(rem) / Double(daysLeft)
                eligible.append((p, urgency))
            }
            eligible.sort { $0.urgency > $1.urgency }

            var dayTotal = 0
            for (project, _) in eligible {
                let rem = remaining[project.id] ?? 0
                guard rem > 0 else { continue }

                let duration = Self.selectBlockDuration(
                    preferred: project.preferredBlockMinutes,
                    min: project.minBlockMinutes,
                    max: project.maxBlockMinutes,
                    remaining: rem
                )

                blocks.append(PlannedBlock(
                    projectID: project.id,
                    projectName: project.name,
                    projectColorHex: project.colorHex,
                    durationMinutes: duration
                ))

                remaining[project.id] = max(0, rem - duration)
                dayTotal += duration

                // Stop filling this day once we hit the daily target
                // (allows one block of overshoot so we don't cut a project short)
                if dayTotal >= dailyTarget { break }
            }

            let formatter = DateFormatter()
            formatter.dateFormat = "EEE"

            plans.append(DayPlan(
                date: dayDate,
                dayLabel: formatter.string(from: dayDate),
                isToday: cal.isDateInToday(dayDate),
                dayOffset: dayOffset,
                blocks: blocks
            ))
        }

        // Apply user edits (skips + custom ordering)
        applyPlanEdits(&plans, week: week)

        return plans
    }

    // MARK: - Refresh

    /// Refresh everything: generate the 7-day plan first, then derive queue and summaries from today's plan
    func refresh(
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) {
        // 1. Generate the week plan (single source of truth)
        weekPlan = generateWeekPlan(at: date, weekendDefinition: weekendDefinition)

        // 2. Derive queue from today's plan blocks
        if let today = weekPlan.first {
            currentQueue = today.blocks.enumerated().map { index, block in
                BlockSuggestion(
                    projectID: block.projectID,
                    projectName: block.projectName,
                    projectColorHex: block.projectColorHex,
                    durationMinutes: block.durationMinutes,
                    score: Double(today.blocks.count - index)
                )
            }
        } else {
            currentQueue = []
        }
        nextBlock = currentQueue.first

        // 3. Derive project summaries from today's plan (daily allocation, not weekly)
        let projects = fetchActiveProjects()
        var todayMinutes: [UUID: Int] = [:]
        for block in (weekPlan.first?.blocks ?? []) {
            todayMinutes[block.projectID, default: 0] += block.durationMinutes
        }

        projectSummaries = projects.compactMap { project -> ProjectDaySummary? in
            guard let rules = project.rules else { return nil }
            let planned = todayMinutes[project.id] ?? 0
            guard planned > 0 else { return nil }

            let loggedToday = weekService.minutesLoggedToday(for: project, at: date)
            let remaining = max(0, planned - loggedToday)

            let isScheduledNow: Bool
            if !rules.allowedSlots.isEmpty {
                isScheduledNow = ScheduleService.isEligible(allowedSlots: rules.allowedSlots, at: date)
            } else {
                isScheduledNow = BucketService.isEligible(
                    dayMask: rules.dayMask,
                    bucketMask: rules.bucketMask,
                    at: date,
                    weekendDefinition: weekendDefinition
                )
            }

            return ProjectDaySummary(
                projectID: project.id,
                projectName: project.name,
                projectColorHex: project.colorHex,
                remainingMinutes: remaining,
                isScheduledNow: isScheduledNow
            )
        }
    }

    // MARK: - Plan Editing

    /// Apply user skips and custom ordering to generated plans
    private func applyPlanEdits(_ plans: inout [DayPlan], week: Week) {
        let skips = week.planSkips
        let orderMap = week.planOrder

        for i in plans.indices {
            let dayOffset = plans[i].dayOffset

            // Remove skipped blocks
            plans[i].blocks.removeAll { block in
                skips.contains(PlanSkip(dayOffset: dayOffset, projectID: block.projectID.uuidString))
            }

            // Apply custom ordering if set for this day
            if let customOrder = orderMap[dayOffset] {
                let currentBlocks = plans[i].blocks
                var ordered: [PlannedBlock] = []

                // Add blocks in the custom order
                for idString in customOrder {
                    if let uuid = UUID(uuidString: idString),
                       let block = currentBlocks.first(where: { $0.projectID == uuid }) {
                        ordered.append(block)
                    }
                }

                // Append any new blocks not in the custom order (added after reorder was saved)
                for block in currentBlocks {
                    if !ordered.contains(where: { $0.projectID == block.projectID }) {
                        ordered.append(block)
                    }
                }

                plans[i].blocks = ordered
            }
        }
    }

    /// Skip a block from the plan (persisted across restarts)
    func skipBlock(dayOffset: Int, projectID: UUID) {
        let week = weekService.getOrCreateCurrentWeek()
        week.addSkip(dayOffset: dayOffset, projectID: projectID)
        try? modelContext.save()
        refresh()
    }

    /// Reorder blocks within a day (persisted across restarts)
    func reorderBlocks(dayOffset: Int, projectIDs: [UUID]) {
        let week = weekService.getOrCreateCurrentWeek()
        week.setOrderForDay(dayOffset, projectIDs: projectIDs)
        try? modelContext.save()
        refresh()
    }

    // MARK: - Helpers

    private func fetchActiveProjects() -> [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}
