import SwiftUI
import SwiftData

struct AgentChatView: View {
    @State private var viewModel: AgentChatViewModel
    @Binding var pendingTaskID: UUID?

    init(modelContext: ModelContext, pendingTaskID: Binding<UUID?>) {
        _viewModel = State(initialValue: AgentChatViewModel(modelContext: modelContext))
        _pendingTaskID = pendingTaskID
    }

    var body: some View {
        HSplitView {
            // Left: Task list sidebar
            taskListSidebar
                .frame(minWidth: 200, maxWidth: 250)

            // Center: Chat thread
            chatThread
                .frame(minWidth: 350)

            // Right: File preview
            FilePreviewView(filePath: viewModel.selectedArtifactPath)
                .frame(minWidth: 200, maxWidth: 300)
        }
        .onChange(of: pendingTaskID) { _, newID in
            if let taskID = newID {
                viewModel.loadMessages(for: taskID)
                pendingTaskID = nil
            }
        }
    }

    // MARK: - Task List Sidebar

    private var taskListSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("AI Tasks")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
            }
            .padding(12)

            Divider()

            List(viewModel.aiTasks, id: \.id, selection: Binding(
                get: { viewModel.selectedTaskID },
                set: { id in
                    if let id { viewModel.loadMessages(for: id) }
                }
            )) { task in
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.body)
                        .lineLimit(2)
                    HStack(spacing: 4) {
                        Image(systemName: task.progress.icon)
                        Text(task.progress.label)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .tag(task.id)
            }
        }
    }

    // MARK: - Chat Thread

    private var chatThread: some View {
        VStack(spacing: 0) {
            if viewModel.selectedTaskID != nil {
                // Messages
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(viewModel.messages, id: \.id) { message in
                                ChatMessageView(message: message) { path in
                                    viewModel.selectedArtifactPath = path
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .onChange(of: viewModel.messages.count) {
                        if let last = viewModel.messages.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }

                Divider()

                // Input bar
                HStack(spacing: 8) {
                    TextField("Reply...", text: $viewModel.replyText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { viewModel.sendReply() }

                    Button {
                        viewModel.sendReply()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.replyText.isEmpty)
                }
                .padding(12)
            } else {
                ContentUnavailableView("Select a Task", systemImage: "bubble.left.and.bubble.right", description: Text("Choose an AI task from the sidebar to view its chat"))
            }
        }
    }
}
