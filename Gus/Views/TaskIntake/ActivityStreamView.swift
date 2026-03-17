import SwiftUI

/// Live execution activity stream with clean user-facing view and dev toggle.
///
/// Shows milestone cards, step progress, question bar, and stats.
/// Dev details are hidden by default behind a toggle button.
struct ActivityStreamView: View {
    @Bindable var viewModel: TaskIntakeViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                if viewModel.isRunning {
                    ProgressView()
                        .controlSize(.small)
                    Text(phaseLabel)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(viewModel.state == .completed ? "Completed" : "Execution")
                        .font(.headline)
                }

                Spacer()

                Toggle(isOn: $viewModel.showDevDetails) {
                    Label("Dev", systemImage: "wrench.and.screwdriver")
                        .font(.caption)
                }
                .toggleStyle(.button)
                .controlSize(.small)

                if viewModel.isRunning {
                    Button("Cancel") {
                        viewModel.cancelRun()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.red)
                }
            }
            .padding()

            Divider()

            // Activity log
            ScrollViewReader { proxy in
                List(filteredEntries) { entry in
                    activityRow(entry)
                        .id(entry.id)
                }
                .listStyle(.plain)
                .onChange(of: viewModel.activityLog.count) { _, _ in
                    if let last = filteredEntries.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            // Pipeline question bar
            if viewModel.pendingPipelineQuestion != nil {
                Divider()
                pipelineQuestionBar
            }

            // Stats footer
            Divider()
            statsBar
        }
    }

    // MARK: - Filtered Entries

    private var filteredEntries: [ActivityLogEntry] {
        if viewModel.showDevDetails {
            return viewModel.activityLog
        } else {
            return viewModel.activityLog.filter { $0.category != .dev }
        }
    }

    // MARK: - Phase Label

    private var phaseLabel: String {
        switch viewModel.currentPhase {
        case .intake: "Preparing..."
        case .recruitment: "Staffing..."
        case .intelligence: "Researching..."
        case .plan: "Planning..."
        case .implement: "Building..."
        case .verify: "Verifying..."
        case .handoff: "Finishing..."
        case .completed: "Done!"
        case .paused: "Paused"
        case .failed: "Failed"
        case .awaitingHuman: "Needs input..."
        case .waitingOnSubtasks: "Running subtasks..."
        case nil: "Starting..."
        }
    }

    // MARK: - Activity Row

    private func activityRow(_ entry: ActivityLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: entry.icon)
                    .foregroundStyle(Color(hex: entry.accentColorHex))
                    .frame(width: 16)

                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)

                Text(entry.userMessage)
                    .font(.callout)
                    .lineLimit(3)

                Spacer()
            }

            if viewModel.showDevDetails, let detail = entry.devDetail, !detail.isEmpty {
                Text(detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.controlBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Pipeline Question Bar

    private var pipelineQuestionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(.orange)
                Text("Gus needs your input:")
                    .font(.headline)
            }

            if let question = viewModel.pendingPipelineQuestion {
                Text(question)
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                TextField("Type your answer...", text: $viewModel.pipelineAnswerText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .onSubmit { viewModel.submitPipelineAnswer() }

                Button("Submit") {
                    viewModel.submitPipelineAnswer()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.pipelineAnswerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding()
        .background(Color.orange.opacity(0.04))
    }

    // MARK: - Stats Bar

    private var statsBar: some View {
        HStack {
            if let start = viewModel.startTime {
                Label(elapsedString(from: start), systemImage: "clock")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Label("\(viewModel.totalTokens) tokens", systemImage: "number")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Divider().frame(height: 12)

            Label("$\(String(format: "%.4f", viewModel.totalCostCents / 100))", systemImage: "dollarsign.circle")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Divider().frame(height: 12)

            Label("\(viewModel.activityLog.count) events", systemImage: "list.bullet")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func elapsedString(from start: Date) -> String {
        let elapsed = Date().timeIntervalSince(start)
        if elapsed < 60 {
            return "\(String(format: "%.0f", elapsed))s"
        } else {
            let minutes = Int(elapsed) / 60
            let seconds = Int(elapsed) % 60
            return "\(minutes)m \(seconds)s"
        }
    }
}
