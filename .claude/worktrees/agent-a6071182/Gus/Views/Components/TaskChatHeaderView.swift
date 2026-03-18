import SwiftUI

/// Sticky header above chat messages showing task context with colored badges and actions.
struct TaskChatHeaderView: View {
    let task: ProjectTask
    var onPause: (() -> Void)?
    var onResume: (() -> Void)?
    var onDelete: (() -> Void)?
    var onExportJSON: (() -> Void)?
    var onCopyClipboard: (() -> Void)?

    @State private var isTitleExpanded = false

    var body: some View {
        HStack(spacing: 10) {
            if let project = task.project {
                ProjectIconView(project: project, size: 28)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.headline)
                    .lineLimit(isTitleExpanded ? nil : 2)
                    .textSelection(.enabled)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isTitleExpanded.toggle()
                        }
                    }
                    .help(task.title)

                HStack(spacing: 8) {
                    if let project = task.project {
                        Text(project.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    progressBadge

                    if let spec = task.taskSpec {
                        scopeBadge(spec)
                    }
                }
            }

            Spacer()

            // Action buttons
            HStack(spacing: 6) {
                if task.progress == .paused {
                    Button {
                        onResume?()
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .tint(.green)
                    .controlSize(.small)
                } else if task.progress != .done {
                    if task.progress == .inProgress || task.progress == .investigating {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Button {
                        onPause?()
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Pause this task")
                }

                Menu {
                    if task.progress == .paused {
                        Button {
                            onResume?()
                        } label: {
                            Label("Resume Task", systemImage: "play.fill")
                        }
                    } else if task.progress != .done {
                        Button {
                            onPause?()
                        } label: {
                            Label("Pause Task", systemImage: "pause.fill")
                        }
                    }

                    Divider()

                    Button {
                        onExportJSON?()
                    } label: {
                        Label("Copy Chat as JSON", systemImage: "doc.on.clipboard")
                    }

                    Button {
                        onCopyClipboard?()
                    } label: {
                        Label("Copy Chat as Text", systemImage: "doc.on.doc")
                    }

                    Divider()

                    Button(role: .destructive) {
                        onDelete?()
                    } label: {
                        Label("Delete Task", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var progressBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: task.progress.icon)
                .font(.system(size: 9))
            Text(task.progress.label)
                .font(.caption)
        }
        .foregroundStyle(progressBadgeColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(progressBadgeColor.opacity(0.1), in: Capsule())
    }

    private func scopeBadge(_ spec: TaskSpec) -> some View {
        HStack(spacing: 3) {
            Image(systemName: spec.scope.icon)
                .font(.system(size: 9))
            Text(spec.scope.label)
                .font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Color.secondary.opacity(0.08), in: Capsule())
    }

    private var progressBadgeColor: Color {
        switch task.progress {
        case .done: .green
        case .inProgress: .blue
        case .investigating: .purple
        case .awaitingReview, .awaitingHuman: .orange
        case .paused: .yellow
        case .fresh: .secondary
        }
    }
}
