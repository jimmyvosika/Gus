import SwiftUI
import SwiftData

/// Task Chat Hub — sidebar | chat thread | optional file preview.
struct TaskChatView: View {
    @State private var viewModel: TaskChatViewModel
    @Binding var pendingTaskID: UUID?
    @State private var isCreatingTask = false
    @State private var newTaskTitle = ""

    var councilOrchestrator: CouncilOrchestrator?
    var personalityRegistry: PersonalityRegistry?

    init(
        modelContext: ModelContext,
        pendingTaskID: Binding<UUID?>,
        councilOrchestrator: CouncilOrchestrator? = nil,
        personalityRegistry: PersonalityRegistry? = nil
    ) {
        _viewModel = State(initialValue: TaskChatViewModel(modelContext: modelContext))
        _pendingTaskID = pendingTaskID
        self.councilOrchestrator = councilOrchestrator
        self.personalityRegistry = personalityRegistry
    }

    var body: some View {
        HSplitView {
            taskChatSidebar
                .frame(minWidth: 240, maxWidth: 300)

            chatThread
                .frame(minWidth: 400)

            if viewModel.selectedArtifactPath != nil {
                FilePreviewView(filePath: viewModel.selectedArtifactPath)
                    .frame(minWidth: 250, maxWidth: 350)
            }
        }
        .onChange(of: pendingTaskID) { _, newID in
            if let taskID = newID {
                viewModel.selectTask(taskID)
                pendingTaskID = nil
            }
        }
    }

    // MARK: - Sidebar

    private var taskChatSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Task Chat")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(12)

            // New Task button
            Button {
                isCreatingTask = true
            } label: {
                Label("New Task", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.horizontal, 12)

            if isCreatingTask {
                HStack {
                    TextField("What needs doing?", text: $newTaskTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            viewModel.createTaskAndOpenChat(title: newTaskTitle, project: nil)
                            newTaskTitle = ""
                            isCreatingTask = false
                        }
                    Button("Cancel") {
                        isCreatingTask = false
                        newTaskTitle = ""
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
            }

            // Search bar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Search tasks...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                        viewModel.refresh()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .onChange(of: viewModel.searchText) {
                viewModel.refresh()
            }

            Divider()

            if viewModel.sections.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("No Task Chats")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Conversations appear here once agents start working")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .padding(.horizontal, 20)
            } else {
                List(selection: Binding(
                    get: { viewModel.selectedTaskID },
                    set: { id in
                        if let id { viewModel.loadMessages(for: id) }
                    }
                )) {
                    ForEach(viewModel.sections) { section in
                        Section {
                            ForEach(section.items) { item in
                                TaskSidebarRowView(item: item)
                                    .tag(item.id)
                                    .contextMenu {
                                        if item.progress == .paused {
                                            Button {
                                                viewModel.resumeTask(item.id)
                                            } label: {
                                                Label("Resume Task", systemImage: "play.fill")
                                            }
                                        } else if item.progress != .done {
                                            Button {
                                                viewModel.pauseTask(item.id)
                                            } label: {
                                                Label("Pause Task", systemImage: "pause.fill")
                                            }
                                        }

                                        Divider()

                                        Button(role: .destructive) {
                                            viewModel.deleteTaskChat(item.id)
                                        } label: {
                                            Label("Clear Chat", systemImage: "bubble.left.and.bubble.right")
                                        }

                                        Button(role: .destructive) {
                                            viewModel.deleteTask(item.id)
                                        } label: {
                                            Label("Delete Task", systemImage: "trash")
                                        }
                                    }
                            }
                        } header: {
                            sectionHeader(section)
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    // MARK: - Section Header

    @ViewBuilder
    private func sectionHeader(_ section: TaskChatSidebarSection) -> some View {
        if section.id == SidebarSectionType.needsAttention.rawValue {
            Label("Needs Attention", systemImage: "exclamationmark.bubble.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.orange)
        } else if section.id == SidebarSectionType.active.rawValue {
            Label("Active", systemImage: "bolt.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.green)
        } else if section.id == SidebarSectionType.queued.rawValue {
            Label("Queued", systemImage: "clock")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
        } else if section.id == SidebarSectionType.completed.rawValue {
            Label("Completed", systemImage: "checkmark.circle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary.opacity(0.6))
        } else if let project = section.project {
            HStack(spacing: 6) {
                ProjectIconView(project: project, size: 14)
                Text(section.title)
                    .font(.subheadline.bold())
            }
        } else {
            Text(section.title)
                .font(.subheadline.bold())
        }
    }

    // MARK: - Chat Thread

    private var chatThread: some View {
        VStack(spacing: 0) {
            if let task = viewModel.selectedTask {
                HStack(spacing: 8) {
                    TaskChatHeaderView(
                        task: task,
                        onPause: { viewModel.pauseTask(task.id) },
                        onResume: { viewModel.resumeTask(task.id) },
                        onDelete: { viewModel.deleteTask(task.id) },
                        onExportJSON: { viewModel.exportChatJSON() },
                        onCopyClipboard: { viewModel.copyToClipboard() }
                    )
                    Toggle(isOn: $viewModel.showDevDetails) {
                        Label("Dev", systemImage: "wrench.and.screwdriver")
                            .font(.caption)
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .padding(.trailing, 12)
                }
                Divider()

                // "Run Now" banner for stuck tasks
                if isTaskStuck(task) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(stuckBannerText(task))
                            .font(.callout)
                            .foregroundStyle(.primary)
                        Spacer()
                        Button("Run Now") {
                            runStuckTask(task)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.orange.opacity(0.08))
                }

                if viewModel.filteredMessages.isEmpty {
                    emptyTaskState(task)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(viewModel.filteredMessages, id: \.id) { message in
                                    // Council events with a session are grouped -- only render councilDecision,
                                    // which pulls in siblings via CouncilBlockView.
                                    // Non-council events and councilDecision render normally.
                                    if message.councilSessionID == nil ||
                                       message.resolvedEventType == .councilDecision ||
                                       ![TimelineEventType.councilStart, .councilProposal, .councilCritique, .councilVote].contains(message.resolvedEventType) {
                                        TimelineEventView(
                                            message: message,
                                            allMessages: viewModel.filteredMessages,
                                            onAnswer: { msg, answer in viewModel.answerQuestion(message: msg, answer: answer) },
                                            onArtifactPreview: { path in viewModel.selectedArtifactPath = path }
                                        )
                                        .id(message.id)
                                    }
                                }
                            }
                            .padding()
                        }
                        .background(Color(.windowBackgroundColor))
                        .onChange(of: viewModel.scrollToMessageIndex) { _, index in
                            if let index, index < viewModel.filteredMessages.count {
                                withAnimation {
                                    proxy.scrollTo(viewModel.filteredMessages[index].id, anchor: .top)
                                }
                            }
                        }
                        .onChange(of: viewModel.filteredMessages.count) {
                            if let last = viewModel.filteredMessages.last {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
                            }
                        }
                    }
                }

                Divider()
                inputBar
                statsBar
            } else {
                // No task selected
                VStack(spacing: 16) {
                    Spacer()
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("Select a Task")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Choose a task from the sidebar to view its conversation")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Empty State

    @ViewBuilder
    private func emptyTaskState(_ task: ProjectTask) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "text.bubble")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(task.title)
                .font(.title3)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("The execution plan will appear here when the task starts.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Stats Bar

    @ViewBuilder
    private var statsBar: some View {
        let stats = viewModel.perModelStats
        if !stats.isEmpty {
            HStack(spacing: 12) {
                ForEach(stats, id: \.model) { stat in
                    Text("\(stat.provider) (\(stat.model)): \(stat.inputTokens + stat.outputTokens) tok")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                let totalCost = stats.reduce(0.0) { $0 + $1.cost }
                Text("$\(String(format: "%.4f", totalCost))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: - Input Bar

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Reply...", text: $viewModel.replyText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...8)
                .onKeyPress(.return, phases: .down) { press in
                    // Shift+Return inserts newline (let it through), plain Return sends
                    if press.modifiers.contains(.shift) {
                        return .ignored
                    }
                    viewModel.sendReply()
                    return .handled
                }

            Button {
                viewModel.sendReply()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(viewModel.replyText.isEmpty ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.replyText.isEmpty)
        }
        .padding(12)
    }

    // MARK: - Stuck Task Helpers

    /// A task is "stuck" if it's ready to run but nothing is driving it forward.
    private func isTaskStuck(_ task: ProjectTask) -> Bool {
        // Fresh task with intake completed but not running
        if task.progress == .fresh && task.intakeCompleted {
            return true
        }
        // awaitingHuman but no unanswered questions remain
        if task.progress == .awaitingHuman {
            let hasUnanswered = viewModel.messages.contains { $0.messageType == .question && $0.awaitingReply }
            return !hasUnanswered
        }
        return false
    }

    private func stuckBannerText(_ task: ProjectTask) -> String {
        if task.progress == .fresh && task.intakeCompleted {
            return "This task is ready to run."
        }
        return "All questions answered — ready to resume."
    }

    private func runStuckTask(_ task: ProjectTask) {
        task.progress = .inProgress
        try? task.modelContext?.save()
        viewModel.selectedTask = task
        viewModel.refresh()

        NotificationCenter.default.post(
            name: .resumeAgentPipelineRequested,
            object: nil,
            userInfo: ["taskID": task.id]
        )
    }
}
