import Foundation
import SwiftData

@Model
final class Week {
    var startDate: Date
    var endDate: Date
    var isCleared: Bool
    var clearedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \WeeklyOverride.week)
    var overrides: [WeeklyOverride]?

    init(startDate: Date, endDate: Date) {
        self.startDate = startDate
        self.endDate = endDate
        self.isCleared = false
        self.clearedAt = nil
    }
}
