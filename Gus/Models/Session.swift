import Foundation
import SwiftData

@Model
final class Session {
    var project: Project?
    var startTimestamp: Date
    var endTimestamp: Date
    var activeSeconds: Int
    var pausedSeconds: Int
    var note: String?
    var createdAt: Date

    init(
        project: Project,
        startTimestamp: Date,
        endTimestamp: Date,
        activeSeconds: Int,
        pausedSeconds: Int = 0,
        note: String? = nil
    ) {
        self.project = project
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.activeSeconds = activeSeconds
        self.pausedSeconds = pausedSeconds
        self.note = note
        self.createdAt = Date()
    }
}
