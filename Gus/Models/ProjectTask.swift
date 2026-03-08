import Foundation
import SwiftData

@Model
final class ProjectTask {
    var id: UUID
    var title: String
    var isCompleted: Bool
    var completedAt: Date?
    var sortOrder: Int
    var totalSeconds: Int = 0
    var isUrgent: Bool = false
    var isRecurring: Bool = false
    var snoozedUntil: Date? = nil
    var waitingOnName: String? = nil
    var reminderDate: Date? = nil
    var estimatedMinutes: Int = 0
    var recurringSchedule: String = ""
    var isAITask: Bool = false
    var ownerRaw: String = "human"
    var progressRaw: String = "in_progress"
    var agentNotes: String = ""
    var agentOutputFormatRaw: String = "markdown"
    var createdAt: Date

    var project: Project?

    var isSnoozed: Bool {
        guard let until = snoozedUntil else { return false }
        return until > Date()
    }

    var isWaitingOn: Bool {
        guard let name = waitingOnName else { return false }
        return !name.isEmpty
    }

    var hasReminder: Bool {
        reminderDate != nil
    }

    var isReminderDue: Bool {
        guard let date = reminderDate else { return false }
        return date <= Date()
    }

    var owner: TaskOwner {
        get { TaskOwner(rawValue: ownerRaw) ?? .human }
        set { ownerRaw = newValue.rawValue }
    }

    var progress: TaskProgress {
        get { TaskProgress(rawValue: progressRaw) ?? .inProgress }
        set {
            progressRaw = newValue.rawValue
            // Keep isCompleted in sync for predicate compatibility
            if newValue == .done && !isCompleted {
                isCompleted = true
                completedAt = Date()
            }
        }
    }

    var agentOutputFormat: OutputFormat {
        get { OutputFormat(rawValue: agentOutputFormatRaw) ?? .markdown }
        set { agentOutputFormatRaw = newValue.rawValue }
    }

    init(
        title: String,
        project: Project,
        sortOrder: Int = 0,
        isCompleted: Bool = false
    ) {
        self.id = UUID()
        self.title = title
        self.project = project
        self.sortOrder = sortOrder
        self.isCompleted = isCompleted
        self.createdAt = Date()
    }
}
