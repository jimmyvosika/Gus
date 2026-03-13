import Foundation
import SwiftData

extension Notification.Name {
    static let taskDataDidChange = Notification.Name("TaskDataDidChange")
    static let taskTimerDidChange = Notification.Name("TaskTimerDidChange")
    static let reminderFired = Notification.Name("ReminderFired")
    static let whatsAppReply = Notification.Name("WhatsAppReply")
    static let openAgentChat = Notification.Name("openAgentChat")
    static let openTaskChat = Notification.Name("openTaskChat")
}

@Observable
final class ProjectTasksViewModel {
    private let modelContext: ModelContext
    let project: Project

    var tasks: [ProjectTask] = []
    var selectedFilter: TaskFilter = .active

    // Task timing
    var activeTaskID: UUID?
    private var taskStartedAt: Date?
    var activeTaskElapsed: Int = 0
    private var tickTimer: Timer?

    init(modelContext: ModelContext, project: Project) {
        self.modelContext = modelContext
        self.project = project
        refresh()
    }

    var filteredTasks: [ProjectTask] {
        let sorted = tasks.sorted { $0.sortOrder < $1.sortOrder }
        let filtered: [ProjectTask]
        switch selectedFilter {
        case .active:
            filtered = sorted.filter { !$0.isCompleted && !$0.isSnoozed && !$0.isWaitingOn }
        case .fresh:
            filtered = sorted.filter { $0.progressRaw == "fresh" && !$0.isCompleted }
        case .awaitingReview:
            filtered = sorted.filter { $0.progressRaw == "awaiting_review" && !$0.isCompleted }
        case .aiOwned:
            filtered = sorted.filter { $0.ownerRaw == "ai" && !$0.isCompleted }
        case .snoozed:
            filtered = sorted.filter { $0.isSnoozed && !$0.isCompleted }
        case .waitingOn:
            filtered = sorted.filter { $0.isWaitingOn && !$0.isCompleted }
        case .completed:
            filtered = sorted.filter { $0.isCompleted }
        case .all:
            filtered = sorted
        }
        // Urgent tasks float to top (stable sort preserves relative order within each group)
        return filtered.sorted { a, b in
            let aUrgent = a.isUrgent && !a.isCompleted
            let bUrgent = b.isUrgent && !b.isCompleted
            if aUrgent != bUrgent { return aUrgent }
            return false // preserve existing order for same-urgency tasks
        }
    }

    func refresh() {
        let projectID = project.id
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> {
                $0.project?.id == projectID
            },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        tasks = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func notifyTaskDataChanged() {
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
    }

    private func notifyTaskTimerChanged() {
        if let id = activeTaskID,
           let task = tasks.first(where: { $0.id == id }),
           let startedAt = taskStartedAt {
            var info: [String: Any] = [
                "isRunning": true,
                "projectID": project.id,
                "projectName": project.name,
                "projectColorHex": project.colorHex,
                "iconType": project.iconType,
                "iconEmoji": project.iconEmoji,
                "taskTitle": task.title,
                "startedAt": startedAt
            ]
            if let logoData = project.logoData {
                info["logoData"] = logoData
            }
            NotificationCenter.default.post(
                name: .taskTimerDidChange,
                object: nil,
                userInfo: info
            )
        } else {
            NotificationCenter.default.post(
                name: .taskTimerDidChange,
                object: nil,
                userInfo: ["isRunning": false]
            )
        }
    }

    func addTask(title: String, isRecurring: Bool = false, estimatedMinutes: Int = 0) {
        let maxOrder = tasks.map(\.sortOrder).max() ?? -1
        let task = ProjectTask(
            title: title,
            project: project,
            sortOrder: maxOrder + 1
        )
        task.isRecurring = isRecurring
        task.estimatedMinutes = estimatedMinutes
        modelContext.insert(task)
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    func toggleCompletion(_ task: ProjectTask) {
        // If completing the actively-timed task, flush its time first
        let wasActive = task.id == activeTaskID && !task.isCompleted
        if wasActive {
            flushActiveTask()
            stopTickTimer()
        }
        task.isCompleted.toggle()
        task.completedAt = task.isCompleted ? Date() : nil
        // Sync progressRaw with isCompleted state
        if task.isCompleted {
            task.progressRaw = TaskProgress.done.rawValue
        } else if task.progressRaw == TaskProgress.done.rawValue {
            task.progressRaw = TaskProgress.inProgress.rawValue
        }
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
        if wasActive {
            notifyTaskTimerChanged()
        }
    }

    func deleteTask(_ task: ProjectTask) {
        // If deleting the actively-timed task, discard tracking (no flush)
        let wasActive = task.id == activeTaskID
        if wasActive {
            activeTaskID = nil
            taskStartedAt = nil
            activeTaskElapsed = 0
            stopTickTimer()
        }
        modelContext.delete(task)
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
        if wasActive {
            notifyTaskTimerChanged()
        }
    }

    func moveTask(from source: IndexSet, to destination: Int) {
        var ordered = filteredTasks
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, task) in ordered.enumerated() {
            task.sortOrder = index
        }
        try? modelContext.save()
        refresh()
    }

    func toggleUrgent(_ task: ProjectTask) {
        task.isUrgent.toggle()
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    // MARK: - Snooze / Waiting / Recurring

    func snoozeTask(_ task: ProjectTask, until date: Date) {
        task.snoozedUntil = date
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    func unsnoozeTask(_ task: ProjectTask) {
        task.snoozedUntil = nil
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    func setWaitingOn(_ task: ProjectTask, name: String) {
        task.waitingOnName = name.isEmpty ? nil : name
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    func clearWaitingOn(_ task: ProjectTask) {
        task.waitingOnName = nil
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    func toggleRecurring(_ task: ProjectTask) {
        task.isRecurring.toggle()
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    // MARK: - Reminders

    func setReminder(_ task: ProjectTask, at date: Date) {
        task.reminderDate = date
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    func clearReminder(_ task: ProjectTask) {
        task.reminderDate = nil
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    // MARK: - Estimated Time

    func setEstimatedMinutes(_ task: ProjectTask, minutes: Int) {
        task.estimatedMinutes = max(0, minutes)
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    /// Update multiple task properties at once (from edit sheet).
    func updateTask(_ task: ProjectTask, title: String, estimatedMinutes: Int, isRecurring: Bool, isUrgent: Bool, isAITask: Bool, owner: TaskOwner = .human, progress: TaskProgress = .inProgress) {
        task.title = title
        task.estimatedMinutes = max(0, estimatedMinutes)
        task.isRecurring = isRecurring
        task.isUrgent = isUrgent
        task.isAITask = isAITask
        task.owner = owner
        task.progress = progress
        try? modelContext.save()
        refresh()
        notifyTaskDataChanged()
    }

    /// Add manual time to a task (for tasks completed without the timer)
    func addManualTime(_ task: ProjectTask, minutes: Int) {
        guard minutes > 0 else { return }
        task.totalSeconds += minutes * 60
        try? modelContext.save()
        refresh()
    }

    /// Whether a task needs a time-spent prompt before completion
    func needsTimePrompt(_ task: ProjectTask) -> Bool {
        !task.isCompleted && task.totalSeconds == 0 && task.id != activeTaskID
    }

    func updateNotes(_ newNotes: String) {
        project.notes = newNotes
        project.updatedAt = Date()
        try? modelContext.save()
    }

    // MARK: - Task Timing

    func startTask(_ task: ProjectTask) {
        // Flush previous active task if any
        flushActiveTask()

        activeTaskID = task.id
        taskStartedAt = Date()
        activeTaskElapsed = 0
        startTickTimer()
        notifyTaskTimerChanged()
    }

    func stopActiveTask() {
        flushActiveTask()
        stopTickTimer()
        notifyTaskTimerChanged()
    }

    func displaySeconds(for task: ProjectTask) -> Int {
        if task.id == activeTaskID {
            return task.totalSeconds + activeTaskElapsed
        }
        return task.totalSeconds
    }

    private func flushActiveTask() {
        guard let activeID = activeTaskID, let startedAt = taskStartedAt else {
            activeTaskID = nil
            taskStartedAt = nil
            activeTaskElapsed = 0
            return
        }

        let elapsed = Int(Date().timeIntervalSince(startedAt))
        if let task = tasks.first(where: { $0.id == activeID }) {
            task.totalSeconds += elapsed
            try? modelContext.save()
        }

        activeTaskID = nil
        taskStartedAt = nil
        activeTaskElapsed = 0
    }

    private func startTickTimer() {
        stopTickTimer()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, let startedAt = self.taskStartedAt else { return }
            self.activeTaskElapsed = Int(Date().timeIntervalSince(startedAt))
        }
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    deinit {
        tickTimer?.invalidate()
    }

    /// Top N actionable tasks (not completed, not snoozed, not waiting-on) for tooltip preview
    static func topIncompleteTasks(
        for project: Project,
        limit: Int = 3,
        modelContext: ModelContext
    ) -> [ProjectTask] {
        let projectID = project.id
        let now = Date()
        var descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> {
                $0.project?.id == projectID && !$0.isCompleted
            },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        descriptor.fetchLimit = limit * 2 // Fetch extra to filter in-memory
        let all = (try? modelContext.fetch(descriptor)) ?? []
        // Filter out snoozed and waiting-on in memory (computed props can't go in #Predicate)
        return Array(all.filter { task in
            let notSnoozed = task.snoozedUntil == nil || task.snoozedUntil! <= now
            let notWaiting = task.waitingOnName == nil || task.waitingOnName!.isEmpty
            return notSnoozed && notWaiting
        }.prefix(limit))
    }

    /// Count of actionable tasks (not completed, not snoozed, not waiting-on) for a project
    static func incompleteTaskCount(
        for project: Project,
        modelContext: ModelContext
    ) -> Int {
        let projectID = project.id
        let now = Date()
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> {
                $0.project?.id == projectID && !$0.isCompleted
            }
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        return all.filter { task in
            let notSnoozed = task.snoozedUntil == nil || task.snoozedUntil! <= now
            let notWaiting = task.waitingOnName == nil || task.waitingOnName!.isEmpty
            return notSnoozed && notWaiting
        }.count
    }

    /// Whether a project has any urgent incomplete tasks
    static func hasUrgentTasks(
        for project: Project,
        modelContext: ModelContext
    ) -> Bool {
        let projectID = project.id
        var descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> {
                $0.project?.id == projectID && !$0.isCompleted && $0.isUrgent
            }
        )
        descriptor.fetchLimit = 1
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    /// Whether ANY project has urgent incomplete tasks (for menu bar indicator)
    static func hasAnyUrgentTasks(modelContext: ModelContext) -> Bool {
        var descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> {
                !$0.isCompleted && $0.isUrgent
            }
        )
        descriptor.fetchLimit = 1
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }
}
