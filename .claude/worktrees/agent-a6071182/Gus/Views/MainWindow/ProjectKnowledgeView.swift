import SwiftUI
import SwiftData
import AppKit

/// Project Knowledge view for viewing and editing `.gus/gus.md` and browsing per-task notes.
///
/// Two-panel layout: left shows the main knowledge file editor, right shows
/// a list of per-task notes files with inline preview.
struct ProjectKnowledgeView: View {
    @State var viewModel: ProjectKnowledgeViewModel

    var body: some View {
        Group {
            if !viewModel.hasLocalFolder {
                noFolderState
            } else {
                HSplitView {
                    // Left: Knowledge editor
                    knowledgeEditor
                        .frame(minWidth: 300)

                    // Right: Task notes browser
                    taskNotesBrowser
                        .frame(minWidth: 220, maxWidth: 320)
                }
            }
        }
        .onAppear { viewModel.load() }
    }

    // MARK: - No Folder State

    private var noFolderState: some View {
        ContentUnavailableView(
            "No Local Folder",
            systemImage: "folder.badge.questionmark",
            description: Text("Link a local folder to this project in Settings to enable knowledge files.")
        )
    }

    // MARK: - Knowledge Editor (Left Panel)

    private var knowledgeEditor: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(.purple)
                Text("Project Knowledge")
                    .font(.headline)

                Spacer()

                if viewModel.hasKnowledgeFile {
                    Button {
                        viewModel.openInFinder()
                    } label: {
                        Image(systemName: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help("Open .gus/ folder in Finder")
                }
            }
            .padding(12)

            Divider()

            if viewModel.hasKnowledgeFile {
                if viewModel.isEditing {
                    editingView
                } else {
                    readOnlyView
                }
            } else {
                emptyKnowledgeState
            }

            // Error banner
            if let error = viewModel.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") {
                        viewModel.errorMessage = nil
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: - Read-Only View

    private var readOnlyView: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(viewModel.knowledgeContent)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }

            Divider()

            // Action bar
            HStack {
                Text(".gus/gus.md")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Spacer()

                Button {
                    viewModel.startEditing()
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .controlSize(.small)
            }
            .padding(10)
        }
    }

    // MARK: - Editing View

    private var editingView: some View {
        VStack(spacing: 0) {
            TextEditor(text: $viewModel.editBuffer)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)

            Divider()

            // Save / Cancel bar
            HStack {
                Text("Editing .gus/gus.md")
                    .font(.caption)
                    .foregroundStyle(.orange)

                Spacer()

                Button("Cancel") {
                    viewModel.cancelEditing()
                }
                .controlSize(.small)

                Button {
                    viewModel.saveKnowledge()
                } label: {
                    Label("Save", systemImage: "checkmark.circle")
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSaving)
            }
            .padding(10)
        }
    }

    // MARK: - Empty Knowledge State

    private var emptyKnowledgeState: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)

            Text("No knowledge file yet")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("Knowledge is automatically compiled when Gus completes tasks. You can also create one manually.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            Button {
                viewModel.createKnowledgeFile()
            } label: {
                Label("Create gus.md", systemImage: "plus.circle")
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Task Notes Browser (Right Panel)

    private var taskNotesBrowser: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Image(systemName: "doc.on.doc")
                    .foregroundStyle(.secondary)
                Text("Task Notes")
                    .font(.headline)
                Spacer()
                Text("\(viewModel.taskNotes.count)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)

            Divider()

            if viewModel.taskNotes.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "tray")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text("No task notes")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                    Text("Notes are saved automatically when tasks complete through the intake flow.")
                        .font(.caption)
                        .foregroundStyle(.quaternary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 200)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(selection: Binding(
                    get: { viewModel.selectedTaskNoteID },
                    set: { id in
                        if let id, let item = viewModel.taskNotes.first(where: { $0.id == id }) {
                            viewModel.selectTaskNote(item)
                        } else {
                            viewModel.clearTaskNoteSelection()
                        }
                    }
                )) {
                    ForEach(viewModel.taskNotes) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.taskTitle)
                                .font(.callout)
                                .lineLimit(1)

                            HStack(spacing: 6) {
                                Text(item.createdAt, style: .date)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            Text(item.snippet)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 2)
                        .tag(item.id)
                    }
                }
                .listStyle(.sidebar)

                // Selected task note preview
                if let content = viewModel.selectedTaskNoteContent {
                    Divider()

                    ScrollView {
                        Text(content)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(maxHeight: 200)
                    .background(Color(.controlBackgroundColor))
                }
            }
        }
    }
}
