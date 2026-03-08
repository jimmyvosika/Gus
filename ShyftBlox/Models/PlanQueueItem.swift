import Foundation
import SwiftData

@Model
final class PlanQueueItem {
    var week: Week?
    var project: Project?
    var suggestedMinutes: Int
    var bucket: Int
    var statusRaw: String
    var createdAt: Date

    var status: QueueItemStatus {
        get { QueueItemStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }

    init(
        week: Week,
        project: Project,
        suggestedMinutes: Int,
        bucket: Int,
        status: QueueItemStatus = .queued
    ) {
        self.week = week
        self.project = project
        self.suggestedMinutes = suggestedMinutes
        self.bucket = bucket
        self.statusRaw = status.rawValue
        self.createdAt = Date()
    }
}
