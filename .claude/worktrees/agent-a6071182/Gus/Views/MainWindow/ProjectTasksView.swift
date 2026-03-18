import SwiftUI
import SwiftData
import AppKit

struct ProjectTasksView: View {
    @Bindable var viewModel: ProjectTasksViewModel
    @Environment(\.openWindow) private var openWindow
    @State private var newTaskTitle: String = ""
    @State private var newTaskIsRecurring: Bool = false
    @State private var newTaskEstimatedMinutes: Int = 0
    @FocusState private var isNewTaskFocused: Bool

    // Snooze custom date sheet
    @State private var taskToSnooze: ProjectTask?
    @State private var customSnoozeDate: Date = Date()

    // Waiting-on sheet
    @State private var taskToSetWaiting: ProjectTask?
    @State private var waitingOnText: String = ""

    // Edit task sheet
    @State private var taskToEdit: ProjectTask?
    @State private var editTitle: String = ""
    @State private var editEstimatedMinutes: Int = 0
    @State private var editIsRecurring: Bool = false
    @State private var editIsUrgent: Bool = false
    @State private var editIsAITask: Bool = false
    @State private var editOwner: TaskOwner = .human
    @State private var editProgress: TaskProgress = .inProgress

    // Reminder sheet
    @State private var taskToRemind: ProjectTask?
    @State private var reminderTime: Date = Date()

    // Pre-planning preferences sheet (shown before queuing agent tasks)
    @State private var taskToQueue: ProjectTask?
    @State private var queueExecutionType: String = "agent"
    @State private var queueOutputFormat: OutputFormat = .markdown
    @State private var queueProvider: LLMProvider = .claudeCode
    @State private var queueNotes: String = ""

    // Time-spent prompt on completion
    @State private var taskToComplete: ProjectTask?
    @State private var manualTimeMinutes: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header with filter
            headerSection
            Divider()

            // Task input
            addTaskSection
            Divider()

            // Task list
            taskListSection

            Divider()

            // Notes
            notesSection
        }
        .background(Color(hex: viewModel.project.colorHex).opacity(0.06))
        .frame(minWidth: 360, idealWidth: 400, minHeight: 450)
        .onDisappear { viewModel.stopActiveTask() }
        .sheet(item: $taskToSnooze) { task in
            snoozeDateSheet(task: task)
        }
        .sheet(item: $taskToSetWaiting) { task in
            waitingOnSheet(task: task)
        }
        .sheet(item: $taskToComplete) { task in
            timeSpentSheet(task: task)
        }
        .sheet(item: $taskToRemind) { task in
            reminderSheet(task: task)
        }
        .sheet(item: $taskToEdit) { task in
            editTaskSheet(task: task)
        }
        .sheet(item: $taskToQueue) { task in
            queuePreferencesSheet(task: task)
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 8) {
            HStack {
                ProjectIconView(project: viewModel.project, size: 16)
                Text(viewModel.project.name)
                    .font(.headline)
                Spacer()
            }
            Picker("Filter", selection: $viewModel.selectedFilter) {
                ForEach(TaskFilter.allCases, id: \.self) { filter in
                    Text(filter.label).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Add Task

    private var addTaskSection: some View {
        HStack(spacing: 8) {
            TextField("New task...", text: $newTaskTitle)
                .textFieldStyle(.roundedBorder)
                .focused($isNewTaskFocused)
                .onSubmit { addTask() }

            // Recurring + estimate menu
            Menu {
                Button(action: { newTaskIsRecurring.toggle() }) {
                    Label(
                        newTaskIsRecurring ? "Make One-Time" : "Make Recurring (Weekly)",
                        systemImage: newTaskIsRecurring ? "xmark.circle" : "arrow.2.squarepath"
                    )
                }

                Divider()
                Text("Estimated Duration")

                Button("None") { newTaskEstimatedMinutes = 0 }
                Button("15 minutes") { newTaskEstimatedMinutes = 15 }
                Button("30 minutes") { newTaskEstimatedMinutes = 30 }
                Button("1 hour") { newTaskEstimatedMinutes = 60 }
                Button("2 hours") { newTaskEstimatedMinutes = 120 }
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "arrow.2.squarepath")
                        .foregroundStyle(newTaskIsRecurring ? Color(hex: viewModel.project.colorHex) : .secondary)
                        .font(.body)
                    if newTaskEstimatedMinutes > 0 {
                        Text(TimeFormatting.duration(minutes: newTaskEstimatedMinutes))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color(hex: viewModel.project.colorHex))
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .help(newTaskIsRecurring
                ? "Recurring weekly\(newTaskEstimatedMinutes > 0 ? " | Est. \(TimeFormatting.duration(minutes: newTaskEstimatedMinutes))" : "")"
                : "One-time task (click to configure)")

            Button(action: addTask) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.borderless)
            .disabled(newTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Task List

    private var taskListSection: some View {
        Group {
            if viewModel.filteredTasks.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: emptyStateIcon)
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text(emptyStateMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List {
                    ForEach(viewModel.filteredTasks, id: \.id) { task in
                        taskRow(task)
                            .listRowBackground(rowBackground(for: task))
                    }
                    .onMove { source, destination in
                        viewModel.moveTask(from: source, to: destination)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(minHeight: 150)
    }

    // MARK: - Row Background Colors

    private func rowBackground(for task: ProjectTask) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(rowColor(for: task))
            .padding(.vertical, 1)
    }

    private func rowColor(for task: ProjectTask) -> Color {
        // Green: actively timed task (highest priority)
        if viewModel.activeTaskID == task.id {
            return Color.green.opacity(0.18)
        }

        // Completed tasks get no special color
        if task.isCompleted {
            return Color.clear
        }

        // Red: urgent tasks
        if task.isUrgent {
            return Color.red.opacity(0.15)
        }

        // Blue: #1 position (first task in filtered list, only when no urgent tasks at top)
        let filtered = viewModel.filteredTasks
        if let first = filtered.first,
           first.id == task.id,
           !first.isUrgent,
           viewModel.selectedFilter == .active {
            return Color.blue.opacity(0.12)
        }

        return Color.clear
    }

    private var emptyStateIcon: String {
        switch viewModel.selectedFilter {
        case .active: "checkmark.circle"
        case .fresh: "sparkles"
        case .awaitingReview: "eye"
        case .aiOwned: "sparkle"
        case .snoozed: "moon.zzz"
        case .waitingOn: "person.crop.circle"
        case .completed: "checklist"
        case .all: "checklist"
        }
    }

    private var emptyStateMessage: String {
        switch viewModel.selectedFilter {
        case .active: "All tasks completed!"
        case .fresh: "No fresh tasks"
        case .awaitingReview: "No tasks awaiting review"
        case .aiOwned: "No AI-owned tasks"
        case .snoozed: "No snoozed tasks"
        case .waitingOn: "No tasks waiting on others"
        case .completed: "No completed tasks"
        case .all: "No tasks yet"
        }
    }

    // MARK: - Task Row

    private func taskRow(_ task: ProjectTask) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                // Checkbox — may trigger time prompt
                Button(action: { handleCheckbox(task) }) {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(task.isCompleted ? .green : .secondary)
                        .font(.title3)
                }
                .buttonStyle(.borderless)

                // Owner indicator (only for non-human owners)
                if task.owner != .human && !task.isCompleted {
                    Image(systemName: task.owner.icon)
                        .font(.caption2)
                        .foregroundStyle(task.owner == .ai ? Color(hex: viewModel.project.colorHex) : .orange)
                        .help(task.owner.label)
                }

                // Progress badge (only for notable states)
                if !task.isCompleted, let badge = progressBadge(task) {
                    Text(badge)
                        .font(.system(.caption2, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(progressBadgeColor(task), in: Capsule())
                }

                // Urgent indicator
                if task.isUrgent && !task.isCompleted {
                    Text("\u{1F6A8}")
                        .font(.caption)
                }

                // Recurring + estimate indicator
                if task.isRecurring || task.estimatedMinutes > 0 {
                    HStack(spacing: 2) {
                        if task.isRecurring {
                            Image(systemName: "arrow.2.squarepath")
                                .font(.caption2)
                                .foregroundStyle(Color(hex: viewModel.project.colorHex))
                        }
                        if task.estimatedMinutes > 0 {
                            Text(TimeFormatting.duration(minutes: task.estimatedMinutes))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Color(hex: viewModel.project.colorHex).opacity(0.7))
                        }
                    }
                    .help(recurringHelp(task))
                }

                // Title (double-click to edit)
                Text(task.title)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .lineLimit(2)
                    .onTapGesture(count: 2) {
                        editTitle = task.title
                        editEstimatedMinutes = task.estimatedMinutes
                        editIsRecurring = task.isRecurring
                        editIsUrgent = task.isUrgent
                        editIsAITask = task.isAITask
                        editOwner = task.owner
                        editProgress = task.progress
                        taskToEdit = task
                    }

                Spacer()

                // Accumulated time label
                let totalSecs = viewModel.displaySeconds(for: task)
                if totalSecs > 0 {
                    Text(TimeFormatting.compactDuration(seconds: totalSecs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(viewModel.activeTaskID == task.id ? Color(hex: viewModel.project.colorHex) : .secondary)
                }

                // Play/stop button (only for incomplete, non-snoozed, non-waiting tasks)
                if !task.isCompleted && !task.isSnoozed && !task.isWaitingOn {
                    if viewModel.activeTaskID == task.id {
                        Button(action: { viewModel.stopActiveTask() }) {
                            Image(systemName: "stop.circle.fill")
                                .foregroundStyle(Color(hex: viewModel.project.colorHex))
                                .font(.body)
                        }
                        .buttonStyle(.borderless)
                        .help("Stop timing this task")
                    } else {
                        Button(action: { viewModel.startTask(task) }) {
                            Image(systemName: "play.circle")
                                .foregroundStyle(.secondary)
                                .font(.body)
                        }
                        .buttonStyle(.borderless)
                        .help("Start timing this task")
                    }
                }

                // Open Chat button (only for AI-owned tasks)
                if task.owner == .ai && !task.isCompleted {
                    Button(action: { openChatForTask(task) }) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .foregroundStyle(Color(hex: viewModel.project.colorHex))
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Open agent chat")
                }

                // Action buttons for incomplete tasks
                if !task.isCompleted {
                    taskActionButtons(task)
                }

                // Delete
                Button(action: { viewModel.deleteTask(task) }) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .opacity(0.5)
            }

            // Subtitle line for snoozed/waiting tasks
            if task.isSnoozed {
                HStack(spacing: 4) {
                    Image(systemName: "moon.zzz")
                        .font(.caption2)
                    Text("Snoozed until \(task.snoozedUntil!, format: .dateTime.month(.abbreviated).day())")
                        .font(.caption2)
                    Button("Unsnooze") { viewModel.unsnoozeTask(task) }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color(hex: viewModel.project.colorHex))
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 36)
            }

            if task.isWaitingOn {
                HStack(spacing: 4) {
                    Image(systemName: "person.crop.circle")
                        .font(.caption2)
                    Text("Waiting on \(task.waitingOnName!)")
                        .font(.caption2)
                    Button("Clear") { viewModel.clearWaitingOn(task) }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color(hex: viewModel.project.colorHex))
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 36)
            }

            if task.hasReminder, let date = task.reminderDate {
                HStack(spacing: 4) {
                    Image(systemName: "bell.fill")
                        .font(.caption2)
                    Text("Reminder \(date, format: .dateTime.hour().minute())")
                        .font(.caption2)
                    Button("Cancel") { viewModel.clearReminder(task) }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color(hex: viewModel.project.colorHex))
                }
                .foregroundStyle(task.isReminderDue ? .red : .secondary)
                .padding(.leading, 36)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            if !task.isCompleted {
                Button {
                    editTitle = task.title
                    editEstimatedMinutes = task.estimatedMinutes
                    editIsRecurring = task.isRecurring
                    editIsUrgent = task.isUrgent
                    editIsAITask = task.isAITask
                    editOwner = task.owner
                    editProgress = task.progress
                    taskToEdit = task
                } label: {
                    Label("Edit Task", systemImage: "pencil")
                }

                Divider()

                Menu("Run Tonight") {
                    Button {
                        // Show preferences sheet before queuing agent tasks
                        queueOutputFormat = .markdown
                        queueProvider = .claudeCode
                        queueNotes = ""
                        queueExecutionType = "agent"
                        taskToQueue = task
                    } label: {
                        Label("Claude Code", systemImage: "sparkle")
                    }

                    Button {
                        postQueueRequest(task: task, executionType: "shell")
                    } label: {
                        Label("Shell Command", systemImage: "terminal")
                    }
                }
            }
        }
    }

    /// Post a notification to queue a task for tonight (AgentScheduler observes this).
    private func postQueueRequest(task: ProjectTask, executionType: String, outputFormat: OutputFormat = .markdown, provider: LLMProvider = .claudeCode, notes: String = "") {
        NotificationCenter.default.post(
            name: .queueTaskForTonightRequested,
            object: nil,
            userInfo: [
                "taskID": task.id,
                "taskTitle": task.title,
                "projectID": viewModel.project.id,
                "cwd": viewModel.project.localFolderPath,
                "executionType": executionType,
                "estimatedMinutes": task.estimatedMinutes,
                "outputFormat": outputFormat.rawValue,
                "provider": provider.rawValue,
                "notes": notes
            ] as [String: Any]
        )
    }

    // MARK: - Checkbox Handler

    private func handleCheckbox(_ task: ProjectTask) {
        if task.isCompleted {
            // Un-completing — just toggle
            viewModel.toggleCompletion(task)
        } else if viewModel.needsTimePrompt(task) {
            // Completing a task with no logged time — ask how long
            manualTimeMinutes = ""
            taskToComplete = task
        } else {
            // Completing with time already logged (or actively timed)
            viewModel.toggleCompletion(task)
        }
    }

    @ViewBuilder
    private func taskActionButtons(_ task: ProjectTask) -> some View {
        // Reminder menu
        Menu {
            if task.hasReminder {
                if let date = task.reminderDate {
                    Text("Reminder: \(date, format: .dateTime.hour().minute())")
                }
                Divider()
                Button("Cancel Reminder") {
                    viewModel.clearReminder(task)
                }
            } else {
                Button("In 30 Minutes") {
                    viewModel.setReminder(task, at: Date().addingTimeInterval(30 * 60))
                }
                Button("In 1 Hour") {
                    viewModel.setReminder(task, at: Date().addingTimeInterval(60 * 60))
                }
                Button("In 2 Hours") {
                    viewModel.setReminder(task, at: Date().addingTimeInterval(120 * 60))
                }
                Divider()
                Button("Pick Time\u{2026}") {
                    // Default to next hour
                    let cal = Calendar.current
                    let now = Date()
                    let nextHour = cal.date(byAdding: .hour, value: 1, to: now) ?? now
                    reminderTime = nextHour
                    taskToRemind = task
                }
            }
        } label: {
            Image(systemName: task.hasReminder ? "bell.fill" : "bell")
                .foregroundStyle(task.hasReminder ? Color(hex: viewModel.project.colorHex) : .secondary)
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 20)
        .help(task.hasReminder ? "Reminder set" : "Set reminder")

        // Snooze menu
        if !task.isSnoozed && !task.isWaitingOn {
            Menu {
                Button("Snooze 1 Day") {
                    viewModel.snoozeTask(task, until: Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
                }
                Button("Snooze 1 Week") {
                    viewModel.snoozeTask(task, until: Calendar.current.date(byAdding: .day, value: 7, to: Date())!)
                }
                Button("Snooze 1 Month") {
                    viewModel.snoozeTask(task, until: Calendar.current.date(byAdding: .month, value: 1, to: Date())!)
                }
                Divider()
                Button("Custom Date\u{2026}") {
                    customSnoozeDate = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                    taskToSnooze = task
                }
            } label: {
                Image(systemName: "moon.zzz")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 20)
            .help("Snooze task")
        }

        // Waiting-on button
        if !task.isWaitingOn && !task.isSnoozed {
            Button(action: {
                waitingOnText = ""
                taskToSetWaiting = task
            }) {
                Image(systemName: "person.crop.circle")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("Mark as waiting on someone")
        }

        // Urgent toggle
        Button(action: { viewModel.toggleUrgent(task) }) {
            Image(systemName: task.isUrgent ? "flag.fill" : "flag")
                .foregroundStyle(task.isUrgent ? .red : .secondary)
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .help(task.isUrgent ? "Remove urgent flag" : "Mark as urgent")

        // Recurring + estimate menu
        Menu {
            Button(action: { viewModel.toggleRecurring(task) }) {
                Label(
                    task.isRecurring ? "Make One-Time" : "Make Recurring (Weekly)",
                    systemImage: task.isRecurring ? "xmark.circle" : "arrow.2.squarepath"
                )
            }

            Divider()
            if task.estimatedMinutes > 0 {
                Text("Estimate: \(TimeFormatting.duration(minutes: task.estimatedMinutes))")
            }

            Button("15 minutes") { viewModel.setEstimatedMinutes(task, minutes: 15) }
            Button("30 minutes") { viewModel.setEstimatedMinutes(task, minutes: 30) }
            Button("1 hour") { viewModel.setEstimatedMinutes(task, minutes: 60) }
            Button("2 hours") { viewModel.setEstimatedMinutes(task, minutes: 120) }

            if task.estimatedMinutes > 0 {
                Divider()
                Button("Clear Estimate") { viewModel.setEstimatedMinutes(task, minutes: 0) }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "arrow.2.squarepath")
                    .foregroundStyle(task.isRecurring ? Color(hex: viewModel.project.colorHex) : .secondary)
                    .font(.caption)
                if task.estimatedMinutes > 0 {
                    Text(TimeFormatting.duration(minutes: task.estimatedMinutes))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Color(hex: viewModel.project.colorHex))
                }
            }
        }
        .menuStyle(.borderlessButton)
        .frame(width: task.estimatedMinutes > 0 ? 55 : 20)
        .help(recurringHelp(task))
    }

    // MARK: - Notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Notes")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)

            TextEditor(text: Binding(
                get: { viewModel.project.notes },
                set: { viewModel.updateNotes($0) }
            ))
            .font(.body)
            .frame(minHeight: 80, maxHeight: 120)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Sheets

    private func snoozeDateSheet(task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Text("Snooze Until")
                .font(.headline)

            DatePicker("Date", selection: $customSnoozeDate, in: Date()..., displayedComponents: .date)
                .datePickerStyle(.graphical)
                .frame(width: 280)

            HStack {
                Button("Cancel") { taskToSnooze = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Snooze") {
                    viewModel.snoozeTask(task, until: customSnoozeDate)
                    taskToSnooze = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 340)
    }

    private func waitingOnSheet(task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Text("Waiting On")
                .font(.headline)

            TextField("Person or company name", text: $waitingOnText)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") { taskToSetWaiting = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Set") {
                    if !waitingOnText.trimmingCharacters(in: .whitespaces).isEmpty {
                        viewModel.setWaitingOn(task, name: waitingOnText.trimmingCharacters(in: .whitespaces))
                    }
                    taskToSetWaiting = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(waitingOnText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 320)
    }

    private func timeSpentSheet(task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Text("How long did you spend?")
                .font(.headline)

            Text("\"\(task.title)\"")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 8) {
                TextField("Minutes", text: $manualTimeMinutes)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .multilineTextAlignment(.center)
                    .onSubmit {
                        completeWithManualTime(task)
                    }
                Text("minutes")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Skip (no time)") {
                    viewModel.toggleCompletion(task)
                    taskToComplete = nil
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Log & Complete") {
                    completeWithManualTime(task)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(parsedMinutes <= 0)
            }
        }
        .padding(24)
        .frame(width: 340)
    }

    private func reminderSheet(task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Text("Set Reminder")
                .font(.headline)

            Text("\"\(task.title)\"")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            DatePicker("Time", selection: $reminderTime, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.stepperField)

            HStack {
                Button("Cancel") { taskToRemind = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Set Reminder") {
                    viewModel.setReminder(task, at: reminderTime)
                    taskToRemind = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 320)
    }

    private var parsedMinutes: Int {
        Int(manualTimeMinutes) ?? 0
    }

    private func completeWithManualTime(_ task: ProjectTask) {
        let minutes = parsedMinutes
        if minutes > 0 {
            viewModel.addManualTime(task, minutes: minutes)
        }
        viewModel.toggleCompletion(task)
        taskToComplete = nil
    }

    // MARK: - Edit Task Sheet

    private func editTaskSheet(task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Text("Edit Task")
                .font(.headline)

            TextField("Title", text: $editTitle)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 16) {
                Picker("Estimate:", selection: $editEstimatedMinutes) {
                    Text("None").tag(0)
                    Text("15 min").tag(15)
                    Text("30 min").tag(30)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                    Text("4 hours").tag(240)
                }
                .frame(width: 180)
            }

            HStack(spacing: 16) {
                Picker("Owner", selection: $editOwner) {
                    ForEach(TaskOwner.allCases, id: \.self) { owner in
                        Label(owner.label, systemImage: owner.icon).tag(owner)
                    }
                }
                .frame(width: 180)

                Picker("Progress", selection: $editProgress) {
                    ForEach(TaskProgress.allCases, id: \.self) { progress in
                        Label(progress.label, systemImage: progress.icon).tag(progress)
                    }
                }
                .frame(width: 180)
            }

            HStack(spacing: 16) {
                Toggle("Recurring", isOn: $editIsRecurring)
                Toggle("Urgent", isOn: $editIsUrgent)
            }
            .toggleStyle(.checkbox)

            HStack {
                Button("Cancel") { taskToEdit = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    let trimmed = editTitle.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        viewModel.updateTask(
                            task,
                            title: trimmed,
                            estimatedMinutes: editEstimatedMinutes,
                            isRecurring: editIsRecurring,
                            isUrgent: editIsUrgent,
                            isAITask: editOwner == .ai,
                            owner: editOwner,
                            progress: editProgress
                        )
                    }
                    taskToEdit = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(editTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    // MARK: - Queue Preferences Sheet

    private func queuePreferencesSheet(task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Text("Queue Preferences")
                .font(.headline)

            Text("\"\(task.title)\"")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Output Format")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Format", selection: $queueOutputFormat) {
                    ForEach(OutputFormat.allCases, id: \.self) { format in
                        Label(format.label, systemImage: format.icon).tag(format)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("AI Provider")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Provider", selection: $queueProvider) {
                    ForEach(LLMProvider.overnightProviders, id: \.self) { provider in
                        Label(provider.label, systemImage: provider.icon).tag(provider)
                    }
                }
                .pickerStyle(.menu)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Notes / Instructions (optional)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $queueNotes)
                    .font(.body)
                    .frame(minHeight: 60, maxHeight: 80)
                    .border(Color.secondary.opacity(0.3))
            }

            HStack {
                Button("Use Defaults") {
                    postQueueRequest(task: task, executionType: queueExecutionType)
                    taskToQueue = nil
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Queue It") {
                    postQueueRequest(
                        task: task,
                        executionType: queueExecutionType,
                        outputFormat: queueOutputFormat,
                        provider: queueProvider,
                        notes: queueNotes.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    taskToQueue = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    // MARK: - Chat

    private func openChatForTask(_ task: ProjectTask) {
        openWindow(id: "main")
        AppActivation.showInDock()
        NotificationCenter.default.post(
            name: .openTaskChat,
            object: nil,
            userInfo: ["taskID": task.id]
        )
    }

    // MARK: - Helpers

    private func addTask() {
        let title = newTaskTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        viewModel.addTask(title: title, isRecurring: newTaskIsRecurring, estimatedMinutes: newTaskEstimatedMinutes)
        newTaskTitle = ""
        newTaskIsRecurring = false
        newTaskEstimatedMinutes = 0
        isNewTaskFocused = true
    }

    private func recurringHelp(_ task: ProjectTask) -> String {
        var parts: [String] = []
        if task.isRecurring { parts.append("Recurring weekly") }
        if task.estimatedMinutes > 0 { parts.append("Est. \(TimeFormatting.duration(minutes: task.estimatedMinutes))") }
        return parts.isEmpty ? "Set recurring / estimate" : parts.joined(separator: " | ")
    }

    // MARK: - Progress Badge Helpers

    private func progressBadge(_ task: ProjectTask) -> String? {
        switch task.progress {
        case .fresh: "New"
        case .investigating: "Investigating"
        case .awaitingReview: "Review"
        case .awaitingHuman: "Needs Answer"
        case .paused: "Paused"
        case .inProgress, .done: nil
        }
    }

    private func progressBadgeColor(_ task: ProjectTask) -> Color {
        switch task.progress {
        case .fresh: .blue
        case .investigating: .purple
        case .awaitingReview, .awaitingHuman: .orange
        case .paused: .yellow
        case .inProgress, .done: .clear
        }
    }
}
