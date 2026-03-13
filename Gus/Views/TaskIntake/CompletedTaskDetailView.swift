import SwiftUI
import AppKit

/// Full detail view shown when a task completes.
///
/// Displays the execution summary without truncation and provides expandable
/// sections for all backend data: attachments, Q&A history, task spec,
/// agent steps with outputs, and generated artifacts.
struct CompletedTaskDetailView: View {
    @Bindable var viewModel: TaskIntakeViewModel

    @State private var showAttachments = false
    @State private var showQA = false
    @State private var showSpec = false
    @State private var showSteps = false
    @State private var showArtifacts = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Header
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(.green)

                    Text("Task Complete!")
                        .font(.title2.bold())
                }
                .padding(.top, 20)

                // Full summary — no truncation
                summarySection

                // Stats bar
                statsBar

                // Expandable detail sections
                VStack(spacing: 1) {
                    attachmentsSection
                    qaSection
                    specSection
                    stepsSection
                    artifactsSection
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
                )
                .padding(.horizontal)

                // Action buttons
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
                        Label("Start New Task", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Summary

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let summary = viewModel.fetchExecutionSummary(), !summary.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text.fill")
                            .font(.caption)
                        Text("Execution Summary")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.purple)

                    Text(summary)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: 560, alignment: .leading)
                .background(Color.purple.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.purple.opacity(0.15), lineWidth: 1)
                )
            }

            if let spec = viewModel.taskSpec, !spec.deliverables.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Deliverables", systemImage: "checklist")
                        .font(.caption.bold())
                        .foregroundStyle(.blue)
                    ForEach(spec.deliverables, id: \.self) { item in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.caption)
                            Text(item)
                                .font(.callout)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: 560, alignment: .leading)
                .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal)
    }

    // MARK: - Stats

    private var statsBar: some View {
        HStack(spacing: 16) {
            Label("\(viewModel.totalTokens) tokens", systemImage: "number")
            Label("$\(String(format: "%.4f", viewModel.totalCostCents / 100))", systemImage: "dollarsign.circle")
            if let start = viewModel.startTime {
                let elapsed = Date().timeIntervalSince(start)
                Label("\(String(format: "%.0f", elapsed))s", systemImage: "clock")
            }
        }
        .font(.caption)
        .foregroundStyle(.tertiary)
    }

    // MARK: - Attachments Section

    @ViewBuilder
    private var attachmentsSection: some View {
        let paths = viewModel.currentTask?.intakeAttachmentPaths ?? []
        if !paths.isEmpty {
            disclosureSection(
                title: "Attached Files",
                icon: "paperclip",
                color: .blue,
                count: paths.count,
                isExpanded: $showAttachments
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(paths, id: \.self) { path in
                        let url = URL(fileURLWithPath: path)
                        HStack(spacing: 6) {
                            Image(systemName: iconForFile(url))
                                .font(.caption)
                                .foregroundStyle(.blue)
                                .frame(width: 16)
                            Text(url.lastPathComponent)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(fileSizeString(url))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Q&A Section

    @ViewBuilder
    private var qaSection: some View {
        if !viewModel.allAnsweredQuestions.isEmpty {
            disclosureSection(
                title: "Q&A History",
                icon: "questionmark.bubble",
                color: .orange,
                count: viewModel.allAnsweredQuestions.count,
                isExpanded: $showQA
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(viewModel.allAnsweredQuestions, id: \.id) { q in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(q.question)
                                .font(.callout.weight(.medium))
                            HStack(spacing: 4) {
                                Image(systemName: q.isSkipped ? "forward.fill" : "arrow.turn.down.right")
                                    .font(.caption2)
                                    .foregroundStyle(q.isSkipped ? .orange : .green)
                                Text(q.resolvedAnswer)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            if q.isAutoFilled {
                                Text("Auto-filled from \(q.autoFilledFrom)")
                                    .font(.caption2)
                                    .foregroundStyle(.purple)
                            }
                        }
                        if q.id != viewModel.allAnsweredQuestions.last?.id {
                            Divider()
                        }
                    }

                    if !viewModel.additionalNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Additional Notes", systemImage: "text.bubble")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            Text(viewModel.additionalNotes)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Spec Section

    @ViewBuilder
    private var specSection: some View {
        if let spec = viewModel.taskSpec {
            disclosureSection(
                title: "Task Specification",
                icon: "doc.plaintext",
                color: .indigo,
                count: nil,
                isExpanded: $showSpec
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    // Scope
                    HStack(spacing: 6) {
                        Image(systemName: spec.scope.icon)
                            .font(.caption)
                        Text("\(spec.scope.label) — ~\(spec.estimatedMinutes) min")
                            .font(.callout)
                    }
                    .foregroundStyle(.secondary)

                    // Context summary
                    if !spec.contextSummary.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Context", systemImage: "doc.text")
                                .font(.caption.bold())
                                .foregroundStyle(.purple)
                            Text(spec.contextSummary)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }

                    // Success criteria
                    if !spec.successCriteria.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Success Criteria", systemImage: "checkmark.seal")
                                .font(.caption.bold())
                                .foregroundStyle(.green)
                            ForEach(spec.successCriteria, id: \.self) { c in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "checkmark")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                        .padding(.top, 3)
                                    Text(c)
                                        .font(.callout)
                                }
                            }
                        }
                    }

                    // Tech decisions
                    if !spec.techDecisions.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Technical Decisions", systemImage: "wrench.and.screwdriver")
                                .font(.caption.bold())
                                .foregroundStyle(.teal)
                            ForEach(spec.techDecisions.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                                HStack(spacing: 6) {
                                    Text(key)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Text(value)
                                        .font(.callout)
                                }
                            }
                        }
                    }

                    // User preferences
                    if !spec.userPreferences.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Preferences", systemImage: "slider.horizontal.3")
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                            ForEach(spec.userPreferences.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                                HStack(spacing: 6) {
                                    Text(key)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Text(value)
                                        .font(.callout)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Steps Section

    @ViewBuilder
    private var stepsSection: some View {
        let steps = viewModel.fetchAgentSteps()
        if !steps.isEmpty {
            disclosureSection(
                title: "Execution Steps",
                icon: "list.number",
                color: .blue,
                count: steps.count,
                isExpanded: $showSteps
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(steps, id: \.id) { step in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: stepStatusIcon(step.status))
                                    .font(.caption)
                                    .foregroundStyle(stepStatusColor(step.status))
                                Text("Step \(step.stepNumber + 1): \(step.title)")
                                    .font(.callout.weight(.medium))
                            }

                            if !step.output.isEmpty {
                                Text(step.output)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(6)
                            }

                            if !step.errorMessage.isEmpty {
                                Text(step.errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .lineLimit(3)
                            }

                            if !step.artifactPaths.isEmpty {
                                HStack(spacing: 4) {
                                    ForEach(step.artifactPaths, id: \.self) { path in
                                        Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.green.opacity(0.1), in: Capsule())
                                    }
                                }
                            }

                            if step.totalTokens > 0 {
                                HStack(spacing: 8) {
                                    Text("\(step.totalTokens) tokens")
                                    if let provider = step.provider {
                                        Text(provider.label)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                        }

                        if step.id != steps.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Artifacts Section

    @ViewBuilder
    private var artifactsSection: some View {
        let allArtifacts = viewModel.fetchAllArtifactPaths()
        if !allArtifacts.isEmpty {
            disclosureSection(
                title: "Generated Artifacts",
                icon: "doc.on.doc",
                color: .green,
                count: allArtifacts.count,
                isExpanded: $showArtifacts
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(allArtifacts, id: \.self) { path in
                        let url = URL(fileURLWithPath: path)
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                                .frame(width: 16)
                            Text(url.lastPathComponent)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(url.deletingLastPathComponent().lastPathComponent)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Disclosure Section Builder

    private func disclosureSection<Content: View>(
        title: String,
        icon: String,
        color: Color,
        count: Int?,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(color)
                        .frame(width: 16)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    if let count {
                        Text("\(count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(color.opacity(0.7), in: Capsule())
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.controlBackgroundColor))
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                Divider()
                content()
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.windowBackgroundColor))
            }
        }
    }

    // MARK: - Helpers

    private func iconForFile(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "tiff":
            return "photo"
        case "pdf":
            return "doc.fill"
        case "swift", "ts", "js", "py", "rb", "go", "rs", "java", "kt", "cs":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt", "rtf":
            return "doc.text"
        case "json", "xml", "yaml", "yml", "toml":
            return "curlybraces"
        default:
            return "doc"
        }
    }

    private func fileSizeString(_ url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else { return "" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    private func stepStatusIcon(_ status: AgentStepStatus) -> String {
        switch status {
        case .pending: "circle"
        case .running: "circle.fill"
        case .completed: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .skipped: "forward.fill"
        case .paused: "pause.circle.fill"
        }
    }

    private func stepStatusColor(_ status: AgentStepStatus) -> Color {
        switch status {
        case .pending: .secondary
        case .running: .blue
        case .completed: .green
        case .failed: .red
        case .skipped: .orange
        case .paused: .yellow
        }
    }
}
