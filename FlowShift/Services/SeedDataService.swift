import Foundation
import SwiftData

enum SeedDataService {
    static func seedIfNeeded(context: ModelContext) {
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
}
