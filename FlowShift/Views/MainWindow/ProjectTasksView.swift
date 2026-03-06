import SwiftUI
import SwiftData
import AppKit

struct ProjectTasksView: View {
    @Bindable var viewModel: ProjectTasksViewModel
    @State private var newTaskTitle: String = ""
    @State private var newTaskIsRecurring: Bool = false
    @FocusState private var isNewTaskFocused: Bool

    // Snooze custom date sheet
    @State private var taskToSnooze: ProjectTask?
    @State private var customSnoozeDate: Date = Date()

    // Waiting-on sheet
    @State private var taskToSetWaiting: ProjectTask?
    @State private var waitingOnText: String = ""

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

            // Recurring toggle
            Button(action: { newTaskIsRecurring.toggle() }) {
                Image(systemName: "arrow.2.squarepath")
                    .foregroundStyle(newTaskIsRecurring ? Color(hex: viewModel.project.colorHex) : .secondary)
                    .font(.body)
            }
            .buttonStyle(.borderless)
            .help(newTaskIsRecurring ? "Will repeat weekly (click to make one-time)" : "One-time task (click to make recurring)")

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
        case .snoozed: "moon.zzz"
        case .waitingOn: "person.crop.circle"
        case .completed: "checklist"
        case .all: "checklist"
        }
    }

    private var emptyStateMessage: String {
        switch viewModel.selectedFilter {
        case .active: "All tasks completed!"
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

                // Urgent indicator
                if task.isUrgent && !task.isCompleted {
                    Text("\u{1F6A8}")
                        .font(.caption)
                }

                // Recurring indicator
                if task.isRecurring {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: viewModel.project.colorHex))
                        .help("Recurring weekly task")
                }

                // Title
                Text(task.title)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .lineLimit(2)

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
        }
        .contentShape(Rectangle())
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

        // Recurring toggle
        Button(action: { viewModel.toggleRecurring(task) }) {
            Image(systemName: "arrow.2.squarepath")
                .foregroundStyle(task.isRecurring ? Color(hex: viewModel.project.colorHex) : .secondary)
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .help(task.isRecurring ? "Make one-time" : "Make recurring (weekly)")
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

    // MARK: - Helpers

    private func addTask() {
        let title = newTaskTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        viewModel.addTask(title: title, isRecurring: newTaskIsRecurring)
        newTaskTitle = ""
        newTaskIsRecurring = false
        isNewTaskFocused = true
    }
}
