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

@Observable
final class PlannerService {
    private let modelContext: ModelContext
    private let weekService: WeekService

    var currentQueue: [BlockSuggestion] = []
    var nextBlock: BlockSuggestion?

    init(modelContext: ModelContext, weekService: WeekService) {
        self.modelContext = modelContext
        self.weekService = weekService
    }

    // MARK: - Scoring

    func computeScore(
        for project: Project,
        in week: Week,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> Double {
        guard let rules = project.rules else { return 0 }

        // Day eligibility
        if let day = BucketService.weekday(for: date),
           !day.isIn(mask: rules.dayMask) {
            return 0
        }

        // Bucket eligibility
        let bucketMult = BucketService.bucketPreferenceMultiplier(
            bucketMask: rules.bucketMask,
            preferBucketMask: rules.preferBucketMask,
            at: date,
            weekendDefinition: weekendDefinition
        )
        if bucketMult == 0 { return 0 }

        let remaining = Double(weekService.remainingMinutes(for: project, in: week))
        let allowedDays = Double(max(1, BucketService.allowedDaysLeft(dayMask: rules.dayMask, from: date)))

        // Urgency
        let urgency = remaining / allowedDays

        // Staleness
        let staleness = computeStaleness(for: project)

        // Base score
        var score = (urgency * 1.0) + (staleness * 30.0) + (remaining > 0 ? 10.0 : 0.0)
        score *= project.priorityBoost
        score *= bucketMult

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
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> BlockSuggestion? {
        let score = computeScore(for: project, in: week, at: date, weekendDefinition: weekendDefinition)
        guard score > 0 else { return nil }

        let remaining = weekService.remainingMinutes(for: project, in: week)
        let duration = Self.selectBlockDuration(
            preferred: project.preferredBlockMinutes,
            min: project.minBlockMinutes,
            max: project.maxBlockMinutes,
            remaining: remaining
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
        granularity: Int = 5
    ) -> Int {
        var duration = preferred
        duration = Swift.max(minBlock, Swift.min(maxBlock, duration))

        if remaining < preferred && remaining > 0 {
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
            predicate: #Predicate { $0.isActive }
        )
        let projects = (try? modelContext.fetch(descriptor)) ?? []

        // Track simulated remaining per project
        var simulatedRemaining: [UUID: Int] = [:]
        for p in projects {
            simulatedRemaining[p.id] = weekService.remainingMinutes(for: p, in: week)
        }

        var queue: [BlockSuggestion] = []

        for _ in 0..<maxItems {
            var best: (project: Project, suggestion: BlockSuggestion)?

            for project in projects {
                let simRemaining = simulatedRemaining[project.id] ?? 0
                guard simRemaining > 0 || project.allowOverGoal else { continue }

                if let suggestion = computeSuggestion(for: project, in: week, at: date, weekendDefinition: weekendDefinition) {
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

    /// Refresh the queue and next block
    func refresh(
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) {
        currentQueue = generateQueue(maxItems: 7, at: date, weekendDefinition: weekendDefinition)
        nextBlock = currentQueue.first
    }
}
