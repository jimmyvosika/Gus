import Foundation
import SwiftData

@Model
final class WeeklyOverride {
    var week: Week?
    var project: Project?
    var carryoverMinutes: Int
    var adjustedGoalMinutes: Int?

    init(
        week: Week,
        project: Project,
        carryoverMinutes: Int = 0,
        adjustedGoalMinutes: Int? = nil
    ) {
        self.week = week
        self.project = project
        self.carryoverMinutes = carryoverMinutes
        self.adjustedGoalMinutes = adjustedGoalMinutes
    }
}
