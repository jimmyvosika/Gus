import Foundation
import SwiftData

enum SeedDataService {
    static func seedIfNeeded(context: ModelContext) {
        migrateTaskLifecycleIfNeeded(context: context)

        let descriptor = FetchDescriptor<Project>()
        let count = (try? context.fetchCount(descriptor)) ?? 0
        guard count == 0 else { return }

        let projects: [(String, String, Int, Int, Int, Int, Int)] = [
            // (name, color, goalMin, dayMask, bucketMask, preferBucket, prefBlock)
            ("ShopJimmy",  ProjectColor.blue,    420,  Weekday.weekdays,  TimeBucket.daytime.rawValue, TimeBucket.daytime.rawValue, 60),
            ("TrueFood",   ProjectColor.green,   1200, Weekday.allDays,   TimeBucket.daytime.rawValue | TimeBucket.evening.rawValue, TimeBucket.daytime.rawValue, 60),
            ("BrightPink", ProjectColor.magenta,  900, Weekday.weekdays,  TimeBucket.daytime.rawValue, TimeBucket.daytime.rawValue, 60),
            ("Cleaning",   ProjectColor.amber,    240, Weekday.allDays,   TimeBucket.allMask, TimeBucket.weekend.rawValue, 60),
            ("Rammy",      ProjectColor.violet,   180, Weekday.weekendDays, TimeBucket.weekend.rawValue, TimeBucket.weekend.rawValue, 90),
        ]

        for (name, color, goal, days, buckets, prefBuckets, prefBlock) in projects {
            let project = Project(
                name: name,
                colorHex: color,
                weeklyGoalMinutes: goal,
                preferredBlockMinutes: prefBlock
            )
            context.insert(project)

            let rules = ProjectRules(
                dayMask: days,
                bucketMask: buckets,
                project: project,
                preferBucketMask: prefBuckets
            )
            context.insert(rules)
        }

        try? context.save()
    }

    // MARK: - Task Lifecycle Migration

    /// One-time migration: backfill ownerRaw / progressRaw from legacy boolean flags.
    static func migrateTaskLifecycleIfNeeded(context: ModelContext) {
        let key = "didMigrateTaskLifecycle"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        let descriptor = FetchDescriptor<ProjectTask>()
        guard let tasks = try? context.fetch(descriptor) else { return }

        for task in tasks {
            // Progress: completed tasks → done
            if task.isCompleted {
                task.progressRaw = TaskProgress.done.rawValue
            }

            // Owner: waiting-on takes priority over AI (task is blocked)
            if let name = task.waitingOnName, !name.isEmpty {
                task.ownerRaw = TaskOwner.waitingOnHuman.rawValue
            } else if task.isAITask && !task.isCompleted {
                task.ownerRaw = TaskOwner.ai.rawValue
            }
        }

        try? context.save()
        UserDefaults.standard.set(true, forKey: key)
    }
}
