import SwiftUI

/// Main view for the Task Intake & Smart Q&A flow.
///
/// Replaces the old SimulatorView. Switches layout based on the ViewModel's
/// state machine: project selection → describe → scan → Q&A → review → execute → done.
struct TaskIntakeView: View {
    @Bindable var viewModel: TaskIntakeViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Progress bar
            IntakeProgressBar(state: viewModel.state)
            Divider()

            // Content based on state
            switch viewModel.state {
            case .projectSelection:
                ProjectPickerGrid(
                    projects: viewModel.availableProjects,
                    onSelect: { viewModel.selectProject($0) },
                    pendingFolderProject: viewModel.pendingFolderProject,
                    onSetFolder: { path in viewModel.setFolderAndContinue(path: path) },
                    onCancelFolder: { viewModel.cancelFolderPrompt() }
                )

            case .taskDescription:
                taskDescriptionView

            case .scanning:
                scanningView

            case .questioning:
                QuestionFlowView(viewModel: viewModel)

            case .scopeReview:
                if let spec = viewModel.taskSpec {
                    TaskSpecReviewCard(
                        spec: spec,
                        onRunNow: { Task { await viewModel.runNow() } },
                        onQueueLater: { viewModel.queueForLater() },
                        onEdit: { viewModel.state = .questioning },
                        onRevise: { feedback in
                            Task { await viewModel.revisePlan(feedback: feedback) }
                        },
                        isRevising: viewModel.isRevisingPlan,
                        answeredQuestions: viewModel.allAnsweredQuestions,
                        attachmentPaths: viewModel.currentTask?.intakeAttachmentPaths ?? [],
                        additionalNotes: viewModel.additionalNotes,
                        taskDescription: viewModel.taskDescription,
                        projectName: viewModel.selectedProject?.name ?? ""
                    )
                } else if viewModel.isDeterminingScope {
                    scopeDeterminingView
                }

            case .queued:
                queuedView

            case .executing:
                ActivityStreamView(viewModel: viewModel)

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

            AttachmentDropZone(viewModel: viewModel)
                .frame(maxWidth: 500)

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
