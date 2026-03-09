import SwiftUI

/// Main tab view for managing workbench sessions.
/// Agents run commands in isolated tmux sessions monitored by Gus.
struct WorkbenchView: View {
    @Bindable var viewModel: WorkbenchViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Status bar
                statusBar

                // tmux setup banner (shown if tmux not installed)
                if !viewModel.tmuxAvailable {
                    tmuxSetupBanner
                }

                // Active sessions
                if !viewModel.activeSessions.isEmpty {
                    activeSessionsSection
                }

                // Recent sessions
                if !viewModel.recentSessions.isEmpty {
                    recentSessionsSection
                }

                // Empty state
                if viewModel.sessions.isEmpty {
                    emptyState
                }

                // New session button
                HStack {
                    Spacer()
                    Button {
                        viewModel.showingNewSessionSheet = true
                    } label: {
                        Label("New Session", systemImage: "plus.circle")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                }
                .padding(.top, 8)
            }
            .padding(16)
        }
        .onAppear { viewModel.refresh() }
        .sheet(isPresented: $viewModel.showingNewSessionSheet) {
            newSessionSheet
        }
        .sheet(isPresented: $viewModel.showingLogViewer) {
            if let session = viewModel.selectedSession {
                SessionLogView(
                    session: session,
                    workbenchManager: viewModel.workbenchManager,
                    onSendInput: { text in
                        viewModel.sendInput(text, to: session)
                    },
                    onStop: {
                        viewModel.stopSession(session)
                    }
                )
                .frame(minWidth: 600, minHeight: 400)
            }
        }
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            // tmux indicator
            HStack(spacing: 4) {
                Circle()
                    .fill(viewModel.tmuxAvailable ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(viewModel.tmuxAvailable ? "tmux" : "process mode")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Active count
            if viewModel.activeSessionCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "play.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(viewModel.activeSessionCount) active")
                        .font(.caption.weight(.medium))
                }
            }

            // Total sessions
            Text("\(viewModel.sessions.count) total")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()
        }
    }

    // MARK: - tmux Setup Banner

    private var tmuxSetupBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)

            VStack(alignment: .leading, spacing: 4) {
                Text("tmux not installed")
                    .font(.subheadline.weight(.semibold))
                Text("Sessions will run without isolation. Install tmux for full workbench support:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text("brew install tmux")
                        .font(.caption.monospaced())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary)
                        .clipShape(RoundedRectangle(cornerRadius: 4))

                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("brew install tmux", forType: .string)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Recheck") {
                        viewModel.workbenchManager.checkTmuxAvailability()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Active Sessions

    private var activeSessionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Active Sessions")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(viewModel.activeSessions, id: \.id) { session in
                sessionRow(session, isActive: true)
            }
        }
    }

    // MARK: - Recent Sessions

    private var recentSessionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Sessions")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(viewModel.recentSessions.prefix(20), id: \.id) { session in
                sessionRow(session, isActive: false)
            }
        }
    }

    // MARK: - Session Row

    private func sessionRow(_ session: WorkbenchSession, isActive: Bool) -> some View {
        HStack(spacing: 8) {
            // Status dot
            Image(systemName: session.status.icon)
                .foregroundStyle(Color(hex: session.status.colorHex))
                .font(.caption)
                .frame(width: 16)

            // Label + timestamp stacked
            VStack(alignment: .leading, spacing: 1) {
                Text(session.label)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(formatSessionDate(session.startedAt ?? session.createdAt))
                    .font(.system(.caption2))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: 120, alignment: .leading)

            // Command
            Text(session.commandSummary)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            // Duration
            Text(session.durationFormatted)
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .frame(width: 60, alignment: .trailing)

            // Output size
            if session.outputBytes > 0 {
                Text(formatBytes(session.outputBytes))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(width: 50, alignment: .trailing)
            }

            // Actions
            if isActive {
                Button {
                    viewModel.stopSession(session)
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
                .help("Stop session")
            } else {
                Button {
                    viewModel.deleteSession(session)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete session")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isActive ? Color.green.opacity(0.04) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectSession(session)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.largeTitle)
                .foregroundStyle(.quaternary)
            Text("No workbench sessions")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Create a session to run agent commands in isolation")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - New Session Sheet

    private var newSessionSheet: some View {
        VStack(spacing: 16) {
            Text("New Workbench Session")
                .font(.headline)

            VStack(alignment: .leading, spacing: 12) {
                // Command
                VStack(alignment: .leading, spacing: 4) {
                    Text("Command")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("e.g. npm test, swift build, python script.py", text: $viewModel.newCommand)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }

                // Working directory
                VStack(alignment: .leading, spacing: 4) {
                    Text("Working Directory")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("~/", text: $viewModel.newWorkingDirectory)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        Button("Browse...") {
                            viewModel.pickWorkingDirectory()
                        }
                        .controlSize(.small)
                    }
                }

                // Label
                VStack(alignment: .leading, spacing: 4) {
                    Text("Label (optional)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Session label", text: $viewModel.newLabel)
                        .textFieldStyle(.roundedBorder)
                }

                // Project picker
                VStack(alignment: .leading, spacing: 4) {
                    Text("Project (optional)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $viewModel.selectedProjectID) {
                        Text("None").tag(UUID?.none)
                        ForEach(viewModel.availableProjects, id: \.id) { project in
                            Text(project.name).tag(Optional(project.id))
                        }
                    }
                    .labelsHidden()
                }
            }

            HStack {
                Button("Cancel") {
                    viewModel.showingNewSessionSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Start Session") {
                    viewModel.startSession()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(viewModel.newCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 450)
    }

    // MARK: - Helpers

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }

    private func formatSessionDate(_ date: Date) -> String {
        let calendar = Calendar.current
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "h:mm a"

        if calendar.isDateInToday(date) {
            return "Today \(timeFormatter.string(from: date))"
        } else if calendar.isDateInYesterday(date) {
            return "Yesterday \(timeFormatter.string(from: date))"
        } else {
            let dayFormatter = DateFormatter()
            dayFormatter.dateFormat = "MMM d, h:mm a"
            return dayFormatter.string(from: date)
        }
    }
}
