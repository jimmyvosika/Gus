import SwiftUI
import SwiftData

struct MenuBarView: View {
    @Bindable var viewModel: MenuBarViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Current block header
            if !viewModel.runner.state.isIdle {
                currentBlockSection
                Divider()
            }

            // Controls
            if viewModel.runner.state.isRunning || viewModel.runner.state.isPaused {
                controlsSection
                Divider()
            }

            // Next suggestion (only when idle)
            if let next = viewModel.planner.nextBlock, viewModel.runner.state.isIdle {
                nextSuggestionSection(next)
                Divider()
            }

            // Switch/Start project
            projectSwitchSection
            Divider()

            // Footer
            footerSection
        }
        .frame(width: 280)
        .padding(.vertical, 4)
    }

    // MARK: - Sections

    private var currentBlockSection: some View {
        HStack {
            Circle()
                .fill(Color(hex: viewModel.currentProjectColor ?? "#888"))
                .frame(width: 10, height: 10)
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
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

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
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Button(action: { viewModel.showingNoteField.toggle() }) {
                Label("Quick Note...", systemImage: "note.text")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            if viewModel.showingNoteField {
                TextField("Note", text: Bindable(viewModel.runner).currentNote)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
        }
    }

    private func nextSuggestionSection(_ suggestion: BlockSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Suggested next:")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)

            Button(action: viewModel.startNextSuggestion) {
                HStack {
                    Circle()
                        .fill(Color(hex: suggestion.projectColorHex))
                        .frame(width: 8, height: 8)
                    Text(suggestion.projectName)
                    Text("(\(TimeFormatting.duration(minutes: suggestion.durationMinutes)))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .padding(.vertical, 4)
    }

    private var projectSwitchSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(viewModel.runner.state.isIdle ? "Start:" : "Switch to:")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)

            ForEach(viewModel.allProjects, id: \.id) { project in
                Button(action: {
                    if viewModel.runner.state.isIdle {
                        viewModel.startBlock(project: project)
                    } else {
                        viewModel.switchProject(project)
                    }
                }) {
                    HStack {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 8, height: 8)
                        Text(project.name)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
            }
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button("Open FlowShift") {
                NSApp.activate(ignoringOtherApps: true)
                for window in NSApp.windows {
                    if window.title == "FlowShift" || window.identifier?.rawValue == "main" {
                        window.makeKeyAndOrderFront(nil)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }
}
