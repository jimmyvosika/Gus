import SwiftUI

/// Main view for the Task Intake & Smart Q&A flow.
///
/// Replaces the old SimulatorView. Switches layout based on the ViewModel's
/// state machine: project selection → describe → scan → Q&A → review → execute → done.
struct TaskIntakeView: View {
    @Bindable var viewModel: TaskIntakeViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Content based on state
            switch viewModel.state {
            case .projectSelection:
                projectSelectionView

            case .taskDescription:
                taskDescriptionView

            case .scanning:
                scanningView

            case .questioning:
                questioningPlaceholderView

            case .scopeReview:
                if let spec = viewModel.taskSpec {
                    scopeReviewView(spec: spec)
                } else if viewModel.isDeterminingScope {
                    scopeDeterminingView
                }

            case .queued:
                queuedView

            case .executing:
                executingView

            case .completed:
                completedView

            case .failed:
                failedView
            }
        }
        .task {
            viewModel.loadProjects()
        }
    }

    // MARK: - Task Description

    private var taskDescriptionView: some View {
        VStack(spacing: 20) {
            Spacer()

            // Project header
            if let project = viewModel.selectedProject {
                HStack(spacing: 8) {
                    if project.iconType == "emoji" && !project.iconEmoji.isEmpty {
                        Text(project.iconEmoji)
                            .font(.title2)
                    } else {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 24, height: 24)
                    }
                    Text(project.name)
                        .font(.headline)

                    Button {
                        viewModel.state = .projectSelection
                    } label: {
                        Text("Change")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                }
            }

            Text("What would you like to build?")
                .font(.title2.bold())

            TextEditor(text: $viewModel.taskDescription)
                .font(.body)
                .frame(maxWidth: 500, minHeight: 80, maxHeight: 150)
                .padding(8)
                .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )

            Button {
                Task { await viewModel.submitTaskDescription() }
            } label: {
                Label("Start", systemImage: "arrow.right.circle.fill")
                    .font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(viewModel.taskDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    // MARK: - Scanning

    private var scanningView: some View {
        VStack(spacing: 16) {
            Spacer()

            ProgressView()
                .controlSize(.large)

            Text("Scanning project context...")
                .font(.title3)
                .foregroundStyle(.secondary)

            if !viewModel.scanSummary.isEmpty {
                Text(viewModel.scanSummary)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Scope Determining

    private var scopeDeterminingView: some View {
        VStack(spacing: 16) {
            Spacer()

            ProgressView()
                .controlSize(.large)

            Text("Determining scope...")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("Analyzing your answers to create a task plan")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Queued

    private var queuedView: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "moon.fill")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("Task Queued")
                .font(.title2.bold())

            Text("This task will run during your next overnight session")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let spec = viewModel.taskSpec {
                HStack(spacing: 6) {
                    Image(systemName: spec.scope.icon)
                    Text("\(spec.scope.label) — ~\(spec.estimatedMinutes) min")
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }

            HStack(spacing: 12) {
                if let task = viewModel.currentTask {
                    Button {
                        NotificationCenter.default.post(
                            name: .openTaskChat,
                            object: nil,
                            userInfo: ["taskID": task.id]
                        )
                    } label: {
                        Label("View in Chat", systemImage: "bubble.left.and.bubble.right")
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    viewModel.resetForNewTask()
                } label: {
                    Label("Start Another Task", systemImage: "plus.circle")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 8)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Completed

    private var completedView: some View {
        CompletedTaskDetailView(viewModel: viewModel)
    }

    // MARK: - Project Selection (placeholder for removed ProjectPickerGrid)

    private var projectSelectionView: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Select a Project")
                .font(.title2.bold())

            ForEach(viewModel.availableProjects, id: \.id) { project in
                Button {
                    viewModel.selectProject(project)
                } label: {
                    HStack(spacing: 8) {
                        if project.iconType == "emoji" && !project.iconEmoji.isEmpty {
                            Text(project.iconEmoji)
                        } else {
                            Circle()
                                .fill(Color(hex: project.colorHex))
                                .frame(width: 16, height: 16)
                        }
                        Text(project.name)
                    }
                    .frame(maxWidth: 300, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            if let pending = viewModel.pendingFolderProject {
                Text("'\(pending.name)' needs a local folder path.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    // MARK: - Questioning (placeholder for removed QuestionFlowView)

    private var questioningPlaceholderView: some View {
        VStack(spacing: 16) {
            Spacer()
            if viewModel.isGeneratingQuestions {
                ProgressView()
                    .controlSize(.large)
                Text("Generating questions...")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            } else {
                Text("Questions are handled inline in chat.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Scope Review (placeholder for removed TaskSpecReviewCard)

    private func scopeReviewView(spec: TaskSpec) -> some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: spec.scope.icon)
                .font(.system(size: 36))
                .foregroundStyle(.blue)

            Text("Scope: \(spec.scope.label)")
                .font(.title2.bold())

            Text("Estimated: ~\(spec.estimatedMinutes) min")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if !spec.deliverables.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Deliverables:")
                        .font(.caption.bold())
                    ForEach(Array(spec.deliverables.enumerated()), id: \.offset) { idx, item in
                        Text("\(idx + 1). \(item)")
                            .font(.caption)
                    }
                }
                .padding()
                .frame(maxWidth: 400, alignment: .leading)
                .background(Color(.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.runNow() }
                } label: {
                    Label("Run Now", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    viewModel.queueForLater()
                } label: {
                    Label("Queue for Later", systemImage: "moon.fill")
                }
                .buttonStyle(.bordered)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Executing (placeholder for removed ActivityStreamView)

    private var executingView: some View {
        VStack(spacing: 16) {
            Spacer()

            ProgressView()
                .controlSize(.large)

            Text("Executing task...")
                .font(.title3)
                .foregroundStyle(.secondary)

            if let phase = viewModel.currentPhase {
                Text("Phase: \(phase.rawValue)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if viewModel.totalTokens > 0 {
                Text("Tokens: \(viewModel.totalTokens) | Cost: $\(String(format: "%.4f", viewModel.totalCostCents / 100))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Button {
                viewModel.cancelRun()
            } label: {
                Label("Cancel", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Failed

    private var failedView: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.red)

            Text("Task Failed")
                .font(.title2.bold())

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            Button {
                viewModel.resetForNewTask()
            } label: {
                Label("Try Again", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
