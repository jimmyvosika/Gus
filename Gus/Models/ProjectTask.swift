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
    /// JSON-encoded WaitingState? for structured waiting
    var waitingStateData: Data = Data()
    /// When the waiting state was set
    var waitingStateSince: Date? = nil
    /// When auto-unblock fired (for "Unblocked Today" queries)
    var unblockedAt: Date? = nil
    var reminderDate: Date? = nil
    var estimatedMinutes: Int = 0
    var estimatedTotalTokens: Int = 0
    var recurringSchedule: String = ""
    var isAITask: Bool = false
    var ownerRaw: String = "human"
    var progressRaw: String = "in_progress"
    var agentNotes: String = ""
    /// The Ollama model ID used in the most recent pipeline run for this task.
    /// Set by AgentPipeline on task completion. Used by OutcomeTracker to attribute outcomes.
    var lastPipelineModelID: String = ""
    var agentOutputFormatRaw: String = "markdown"
    /// JSON-encoded TaskSpec from the intake Q&A process
    var taskSpecData: Data = Data()
    /// Whether the intake Q&A is complete and the spec is approved
    var intakeCompleted: Bool = false
    /// Whether the user skipped intake entirely ("just figure it out")
    var intakeSkipped: Bool = false
    /// JSON-encoded [String] of absolute file paths attached during intake
    var intakeAttachmentPathsData: Data = Data()
    /// JSON-encoded StaffingPlan from role recruitment
    var staffingPlanData: String = ""
    /// Parent task ID for subtask linkage. nil = root/standalone task.
    var parentTaskID: UUID? = nil
    /// JSON-encoded [UUID] of child subtask IDs.
    var childTaskIDsData: String = "[]"
    var createdAt: Date

    var project: Project?

    var isSnoozed: Bool {
        guard let until = snoozedUntil else { return false }
        return until > Date()
    }

    var isWaitingOn: Bool {
        if waitingState != nil { return true }
        guard let name = waitingOnName else { return false }
        return !name.isEmpty
    }

    var waitingState: WaitingState? {
        get {
            guard !waitingStateData.isEmpty else { return nil }
            return try? JSONDecoder().decode(WaitingState.self, from: waitingStateData)
        }
        set {
            if let value = newValue {
                waitingStateData = (try? JSONEncoder().encode(value)) ?? Data()
            } else {
                waitingStateData = Data()
            }
        }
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

    var intakeAttachmentPaths: [String] {
        get { (try? JSONDecoder().decode([String].self, from: intakeAttachmentPathsData)) ?? [] }
        set { intakeAttachmentPathsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var taskSpec: TaskSpec? {
        get {
            guard !taskSpecData.isEmpty else { return nil }
            return try? JSONDecoder().decode(TaskSpec.self, from: taskSpecData)
        }
        set {
            taskSpecData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    var staffingPlan: StaffingPlan? {
        get {
            guard !staffingPlanData.isEmpty,
                  let data = staffingPlanData.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(StaffingPlan.self, from: data)
        }
        set {
            if let value = newValue, let data = try? JSONEncoder().encode(value),
               let str = String(data: data, encoding: .utf8) {
                staffingPlanData = str
            } else {
                staffingPlanData = ""
            }
        }
    }

    var childTaskIDs: [UUID] {
        get {
            guard let data = childTaskIDsData.data(using: .utf8) else { return [] }
            return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                childTaskIDsData = str
            } else {
                childTaskIDsData = "[]"
            }
        }
    }

    /// Whether this task is a subtask of another task.
    var isSubtask: Bool { parentTaskID != nil }

    /// Whether this task has spawned parallel subtasks.
    var hasSubtasks: Bool { !childTaskIDs.isEmpty }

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
