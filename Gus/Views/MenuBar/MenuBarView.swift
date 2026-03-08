import SwiftUI
import SwiftData

// MARK: - Hover Button Style

struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuRowButtonContent(configuration: configuration)
    }
}

private struct MenuRowButtonContent: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isHovered ? Color.accentColor.opacity(0.15) : Color.clear)
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

// MARK: - Menu Bar View

struct MenuBarView: View {
    @Bindable var viewModel: MenuBarViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Active reminders (top priority — must acknowledge)
            if viewModel.reminderService.hasActiveReminders {
                remindersSection
                Divider()
            }

            // Current block header + top tasks
            if !viewModel.runner.state.isIdle {
                currentBlockSection
                let runningTasks = viewModel.topTasksForRunningProject()
                if !runningTasks.isEmpty {
                    runningTasksSection(runningTasks)
                }
                Divider()
            }

            // Task timer header (when no focus block but a task timer is running)
            if viewModel.runner.state.isIdle && viewModel.isTaskTimerRunning {
                taskTimingSection
                Divider()
            }

            // Active agent pipelines
            if viewModel.activePipelineCount > 0 {
                HStack {
                    Image(systemName: "cpu")
                        .foregroundStyle(.blue)
                    Text("\(viewModel.activePipelineCount) agent\(viewModel.activePipelineCount == 1 ? "" : "s") running")
                        .font(.caption)
                    Spacer()
                    if let summary = viewModel.activePipelineSummary {
                        Text(summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                Divider()
            }

            // Controls
            if viewModel.runner.state.isRunning || viewModel.runner.state.isPaused {
                controlsSection
                Divider()
            }

            // Next suggestion (only when idle and no task timer)
            if let next = viewModel.planner.nextBlock,
               viewModel.runner.state.isIdle,
               !viewModel.isTaskTimerRunning {
                nextSuggestionSection(next)
                Divider()
            }

            // Projects (start/switch + today's remaining)
            projectsSection
            Divider()

            // Footer
            footerSection
        }
        .frame(width: 280)
        .padding(.vertical, 4)
    }

    // MARK: - Sections

    private var taskTimingSection: some View {
        HStack {
            ProjectIconView(
                iconType: viewModel.taskTimingIconType,
                colorHex: viewModel.taskTimingProjectColorHex ?? "#888",
                emoji: viewModel.taskTimingIconEmoji,
                logoData: viewModel.taskTimingLogoData,
                size: 14
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.taskTimingProjectName ?? "Working")
                    .font(.headline)
                Text("Task timer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(TimeFormatting.countdown(seconds: viewModel.taskTimingElapsed))
                .font(.system(.title2, design: .monospaced))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var currentBlockSection: some View {
        let activeProject = viewModel.runner.state.currentProjectID.flatMap { viewModel.fetchProject(id: $0) }
        return HStack {
            if let project = activeProject {
                ProjectIconView(project: project, size: 14)
            } else {
                Circle()
                    .fill(Color(hex: viewModel.currentProjectColor ?? "#888"))
                    .frame(width: 14, height: 14)
            }
            Text(viewModel.currentProjectName ?? "Working")
                .font(.headline)
            Spacer()
            Text(TimeFormatting.countdown(seconds: viewModel.runner.state.remainingSeconds ?? 0))
                .font(.system(.title2, design: .monospaced))
                .foregroundStyle(viewModel.runner.blockCompleted ? .red : .primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: viewModel.pauseResume) {
                Label(
                    viewModel.runner.state.isRunning ? "Pause" : "Resume",
                    systemImage: viewModel.runner.state.isRunning ? "pause" : "play"
                )
            }
            .buttonStyle(MenuRowButtonStyle())

            HStack(spacing: 8) {
                Button("+10m") { viewModel.extend(minutes: 10) }
                Button("+15m") { viewModel.extend(minutes: 15) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Button(action: viewModel.finishBlock) {
                Label("Finish & Log", systemImage: "checkmark.circle")
            }
            .buttonStyle(MenuRowButtonStyle())

            Button(action: viewModel.cancelBlock) {
                Label("Cancel (no log)", systemImage: "xmark.circle")
            }
            .buttonStyle(MenuRowButtonStyle())
        }
    }

    private func runningTasksSection(_ tasks: [ProjectTask]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(tasks, id: \.id) { task in
                HStack(spacing: 6) {
                    Image(systemName: task.isUrgent ? "exclamationmark.circle.fill" : "circle")
                        .font(.caption2)
                        .foregroundStyle(task.isUrgent ? .red : .secondary)
                    Text(task.title)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    if task.estimatedMinutes > 0 {
                        Text(TimeFormatting.duration(minutes: task.estimatedMinutes))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func nextSuggestionSection(_ suggestion: BlockSuggestion) -> some View {
        let suggestedProject = viewModel.fetchProject(id: suggestion.projectID)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Suggested next:")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)

            Button(action: viewModel.startNextSuggestion) {
                HStack {
                    if let project = suggestedProject {
                        ProjectIconView(project: project, size: 8)
                    } else {
                        Circle()
                            .fill(Color(hex: suggestion.projectColorHex))
                            .frame(width: 8, height: 8)
                    }
                    Text(suggestion.projectName)
                    Text("(\(TimeFormatting.duration(minutes: suggestion.durationMinutes)))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "play.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(MenuRowButtonStyle())
        }
        .padding(.vertical, 4)
    }

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Projects")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)

            ForEach(viewModel.allProjects, id: \.id) { project in
                let summary = viewModel.todaySummary(for: project.id)
                projectRow(project: project, summary: summary)
            }
        }
    }

    private func projectRow(project: Project, summary: ProjectDaySummary?) -> some View {
        let taskCount = viewModel.incompleteTaskCount(for: project)
        let hasUrgent = viewModel.hasUrgentTasks(for: project)

        return HStack(spacing: 6) {
            // Clicking name/row opens tasks window
            Button(action: {
                openWindow(id: "tasks", value: project.id)
                AppActivation.showInDock()
            }) {
                HStack(spacing: 6) {
                    ProjectIconView(project: project, size: 10)
                    Text(project.name)
                    if taskCount > 0 {
                        Text("(\(taskCount))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if hasUrgent {
                        Text("🚨")
                            .font(.caption2)
                    }
                    Spacer()
                    if let summary {
                        if summary.remainingMinutes > 0 {
                            Text(TimeFormatting.duration(minutes: summary.remainingMinutes))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(summary.isScheduledNow ? .primary : .tertiary)
                            if summary.isScheduledNow {
                                Circle()
                                    .fill(.green)
                                    .frame(width: 6, height: 6)
                            }
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.caption)
                        }
                    }
                }
            }
            .buttonStyle(MenuRowButtonStyle())
            .help(viewModel.taskTooltip(for: project))

            // Trailing action: context-sensitive
            if viewModel.runner.state.isIdle {
                // Idle: play button for all projects
                Button(action: { viewModel.startBlock(project: project) }) {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Start timer")
            } else if viewModel.runner.state.currentProjectID == project.id {
                // This is the running project: show active indicator
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(Color(hex: project.colorHex))
                    .frame(width: 24, height: 24)
            } else {
                // Other project while running: swap icon in project color
                Button(action: { viewModel.switchProject(project) }) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(Color(hex: project.colorHex))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Switch to this project")
            }
        }
        .padding(.trailing, 8)
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "bell.fill")
                    .foregroundStyle(.orange)
                Text("Reminders")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            ForEach(viewModel.reminderService.firedReminders) { reminder in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ProjectIconView(
                            iconType: reminder.projectIconType,
                            colorHex: reminder.projectColorHex,
                            emoji: reminder.projectIconEmoji,
                            logoData: reminder.projectLogoData,
                            size: 10
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(reminder.taskTitle)
                                .font(.body)
                                .fontWeight(.medium)
                            Text(reminder.projectName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    HStack(spacing: 6) {
                        Button("Done") {
                            viewModel.reminderService.acknowledge(reminder)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)

                        Menu {
                            Button("5 min") { viewModel.reminderService.snooze(reminder, minutes: 5) }
                            Button("10 min") { viewModel.reminderService.snooze(reminder, minutes: 10) }
                            Button("15 min") { viewModel.reminderService.snooze(reminder, minutes: 15) }
                            Button("30 min") { viewModel.reminderService.snooze(reminder, minutes: 30) }
                        } label: {
                            Label("Snooze", systemImage: "clock.arrow.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button(action: { viewModel.reminderService.cancel(reminder) }) {
                            Image(systemName: "xmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Dismiss reminder")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.12))
                        .padding(.horizontal, 6)
                )
            }
        }
        .padding(.bottom, 4)
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: {
                openWindow(id: "main")
                AppActivation.bringAllWindowsToFront()
            }) {
                HStack {
                    Label("Dashboard", systemImage: "macwindow")
                    Spacer()
                    let pendingCount = viewModel.pendingAgentQuestionCount
                    if pendingCount > 0 {
                        Text("\(pendingCount)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.red, in: Capsule())
                    }
                }
            }
            .buttonStyle(MenuRowButtonStyle())

            Button(action: {
                NSApplication.shared.terminate(nil)
            }) {
                Label("Quit", systemImage: "power")
            }
            .buttonStyle(MenuRowButtonStyle())
        }
    }
}
