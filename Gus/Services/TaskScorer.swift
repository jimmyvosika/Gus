import Foundation

/// Task-level scoring for autonomous task selection.
/// 
/// Relationship to PlannerService:
/// - TaskScorer scores individual tasks (task-level prioritization)
/// - PlannerService scores projects (project-level scheduling)
/// - Both use project.priorityBoost but apply it differently (additive vs multiplicative)
/// - Both consider urgency/staleness but at different granularities
/// 
/// Phase B: Partial consolidation — factors extracted into helpers for clarity and potential reuse.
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
        
        score += urgencyContribution(isUrgent: task.isUrgent)
        score += ageContribution(createdAt: task.createdAt)
        score += priorityBoostContribution(projectPriorityBoost: task.projectPriorityBoost)
        score += quickWinContribution(estimatedMinutes: task.estimatedMinutes)
        score += resourceWeightTimeOfDayContribution(resourceWeight: task.resourceWeight, currentHour: currentHour)
        score += progressContribution(progressRaw: task.progressRaw)
        
        return score
    }
    
    // MARK: - Scoring Factor Helpers (Phase B Slice 3: Partial consolidation)
    
    /// Urgency contribution: +50 for urgent tasks.
    static func urgencyContribution(isUrgent: Bool) -> Double {
        isUrgent ? 50 : 0
    }
    
    /// Age contribution: +1 per day old, max +30.
    static func ageContribution(createdAt: Date) -> Double {
        let ageSeconds = Date().timeIntervalSince(createdAt)
        let ageDays = ageSeconds / 86400.0
        return min(ageDays, 30)
    }
    
    /// Project priority boost contribution (additive).
    /// Note: PlannerService uses multiplicative priority boost; this is additive for task-level scoring.
    static func priorityBoostContribution(projectPriorityBoost: Double) -> Double {
        projectPriorityBoost
    }
    
    /// Quick-win bonus: prefer short tasks (inverse of estimated time).
    static func quickWinContribution(estimatedMinutes: Int) -> Double {
        if estimatedMinutes > 0 {
            return max(0, 20.0 - Double(estimatedMinutes) / 6.0)
        } else {
            return 10 // unknown = medium bonus
        }
    }
    
    /// Resource weight × time-of-day contribution.
    static func resourceWeightTimeOfDayContribution(resourceWeight: ResourceWeight, currentHour: Int?) -> Double {
        let hour = currentHour ?? Calendar.current.component(.hour, from: Date())
        let isOvernight = hour >= 22 || hour < 6
        
        switch resourceWeight {
        case .lightweight:
            return isOvernight ? 0 : 10 // bonus during day
        case .moderate:
            return 0 // neutral
        case .heavyweight:
            return isOvernight ? 15 : -10 // bonus at night, penalty during day
        }
    }
    
    /// Progress bonus: tasks already in-progress get slight bump.
    static func progressContribution(progressRaw: String) -> Double {
        progressRaw == TaskProgress.inProgress.rawValue ? 5 : 0
    }
}
