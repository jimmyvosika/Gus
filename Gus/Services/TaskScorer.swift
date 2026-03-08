import Foundation

enum TaskScorer {
    /// Lightweight struct for scoring without requiring SwiftData context
    struct ScorableTask {
        let taskID: UUID
        let isUrgent: Bool
        let createdAt: Date
        let estimatedMinutes: Int
        let projectPriorityBoost: Double
        let resourceWeight: ResourceWeight
        let ownerRaw: String
        let progressRaw: String
    }

    /// Score a task for autonomous pickup priority. Higher = pick first.
    static func score(_ task: ScorableTask, currentHour: Int? = nil) -> Double {
        var score: Double = 0

        // 1. Urgency: +50 for urgent tasks
        if task.isUrgent { score += 50 }

        // 2. Age: +1 per day old (max +30)
        let ageSeconds = Date().timeIntervalSince(task.createdAt)
        let ageDays = ageSeconds / 86400.0
        score += min(ageDays, 30)

        // 3. Project priority boost (from Project.priorityBoost)
        score += task.projectPriorityBoost

        // 4. Quick-win bonus: prefer short tasks (inverse of estimated time)
        if task.estimatedMinutes > 0 {
            score += max(0, 20.0 - Double(task.estimatedMinutes) / 6.0)
        } else {
            score += 10 // unknown = medium bonus
        }

        // 5. Resource weight x time-of-day
        let hour = currentHour ?? Calendar.current.component(.hour, from: Date())
        let isOvernight = hour >= 22 || hour < 6

        switch task.resourceWeight {
        case .lightweight:
            score += isOvernight ? 0 : 10 // bonus during day
        case .moderate:
            score += 0 // neutral
        case .heavyweight:
            score += isOvernight ? 15 : -10 // bonus at night, penalty during day
        }

        // 6. Progress bonus: tasks already in-progress get slight bump
        if task.progressRaw == TaskProgress.inProgress.rawValue {
            score += 5
        }

        return score
    }
}
