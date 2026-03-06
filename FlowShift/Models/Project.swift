import Foundation
import SwiftData

@Model
final class Project {
    var id: UUID
    var name: String
    var colorHex: String
    var isActive: Bool
    var weeklyGoalMinutes: Int
    var allowOverGoal: Bool
    var minBlockMinutes: Int
    var preferredBlockMinutes: Int
    var maxBlockMinutes: Int
    var priorityBoost: Double
    var notes: String = ""
    var logoData: Data? = nil
    /// Icon display type: "circle", "emoji", or "logo"
    var iconType: String = "circle"
    /// Emoji character used when iconType == "emoji"
    var iconEmoji: String = ""
    var createdAt: Date
    var updatedAt: Date

    @Relationship(inverse: \ProjectRules.project)
    var rules: ProjectRules?

    @Relationship(deleteRule: .cascade, inverse: \Session.project)
    var sessions: [Session]?

    @Relationship(deleteRule: .cascade, inverse: \ProjectTask.project)
    var tasks: [ProjectTask]?

    init(
        name: String,
        colorHex: String,
        weeklyGoalMinutes: Int,
        isActive: Bool = true,
        allowOverGoal: Bool = true,
        minBlockMinutes: Int = 30,
        preferredBlockMinutes: Int = 60,
        maxBlockMinutes: Int = 120,
        priorityBoost: Double = 1.0
    ) {
        self.id = UUID()
        self.name = name
        self.colorHex = colorHex
        self.weeklyGoalMinutes = weeklyGoalMinutes
        self.isActive = isActive
        self.allowOverGoal = allowOverGoal
        self.minBlockMinutes = minBlockMinutes
        self.preferredBlockMinutes = preferredBlockMinutes
        self.maxBlockMinutes = maxBlockMinutes
        self.priorityBoost = priorityBoost
        self.notes = ""
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
