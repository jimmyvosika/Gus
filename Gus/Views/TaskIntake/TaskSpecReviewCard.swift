import SwiftUI
import AppKit

/// Scope review card showing the TaskSpec for approval before execution.
///
/// Displays scope badge, estimated time, deliverables, success criteria,
/// tech decisions, user preferences, Q&A history, uploaded attachments,
/// and actions (Run Now / Queue for Later / Edit / Export JSON).
struct TaskSpecReviewCard: View {
    let spec: TaskSpec
    let onRunNow: () -> Void
    let onQueueLater: () -> Void
    let onEdit: () -> Void
    var onRevise: ((String) -> Void)?
    var isRevising: Bool = false

    // Additional data for full visibility
    var answeredQuestions: [IntakeQuestion] = []
    var attachmentPaths: [String] = []
    var additionalNotes: String = ""
    var taskDescription: String = ""
    var projectName: String = ""

    @State private var feedbackText: String = ""
    @State private var showQA = false
    @State private var showAttachments = false
    @State private var showPreferences = false
    @State private var showContext = false
    @State private var copiedJSON = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 20)

                // Header
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.accentColor)

                    Text("Task Plan Ready")
                        .font(.title2.bold())

                    Text("Review the scope and deliverables before starting")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Spec card — core plan data
                specCard

                // Expandable detail sections
                detailSections

                // Feedback / Revision section
                revisionSection

                // Actions
                actionButtons

                Spacer(minLength: 20)
            }
        }
    }

    // MARK: - Spec Card (Core Plan)

    private var specCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Scope badge + time + export
            HStack {
                scopeBadge
                Spacer()
                Label("~\(spec.estimatedMinutes) min", systemImage: "clock")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Button {
                    copyPlanJSON()
                } label: {
                    Label(copiedJSON ? "Copied!" : "Export", systemImage: copiedJSON ? "checkmark" : "doc.on.clipboard")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(copiedJSON ? .green : nil)
            }

            Divider()

            // Task description
            if !taskDescription.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Task")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Text(taskDescription)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }

            // Context summary
            if !spec.contextSummary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Context")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Text(spec.contextSummary)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }

            // Deliverables
            if !spec.deliverables.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Deliverables")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(spec.deliverables, id: \.self) { item in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "square")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(item)
                                .font(.callout)
                        }
                    }
                }
            }

            // Success criteria
            if !spec.successCriteria.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Success Criteria")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(spec.successCriteria, id: \.self) { item in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "checkmark.circle")
                                .font(.caption)
                                .foregroundStyle(.green)
                            Text(item)
                                .font(.callout)
                        }
                    }
                }
            }

            // Tech decisions
            if !spec.techDecisions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tech Decisions")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(spec.techDecisions.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                            HStack(spacing: 3) {
                                Text(key)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(value)
                                    .font(.caption2.bold())
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.08), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .padding(.horizontal)
    }

    // MARK: - Detail Sections (Expandable)

    private var detailSections: some View {
        VStack(spacing: 1) {
            // Q&A History
            if !answeredQuestions.isEmpty {
                disclosureSection(
                    title: "Q&A History",
                    icon: "questionmark.bubble",
                    color: .orange,
                    count: answeredQuestions.count,
                    isExpanded: $showQA
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(answeredQuestions, id: \.id) { q in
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
                                        .textSelection(.enabled)
                                }
                                if q.isAutoFilled {
                                    Text("Auto-filled from \(q.autoFilledFrom)")
                                        .font(.caption2)
                                        .foregroundStyle(.purple)
                                }
                            }
                            if q.id != answeredQuestions.last?.id {
                                Divider()
                            }
                        }

                        if !additionalNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Additional Notes", systemImage: "text.bubble")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                Text(additionalNotes)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }

            // Attached Files
            if !attachmentPaths.isEmpty {
                disclosureSection(
                    title: "Attached Files",
                    icon: "paperclip",
                    color: .blue,
                    count: attachmentPaths.count,
                    isExpanded: $showAttachments
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(attachmentPaths, id: \.self) { path in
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

            // User Preferences
            if !spec.userPreferences.isEmpty {
                disclosureSection(
                    title: "User Preferences",
                    icon: "slider.horizontal.3",
                    color: .purple,
                    count: spec.userPreferences.count,
                    isExpanded: $showPreferences
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(spec.userPreferences.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                            HStack(spacing: 6) {
                                Text(key)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 60, alignment: .trailing)
                                Text(value)
                                    .font(.callout)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .padding(.horizontal)
    }

    // MARK: - Revision Section

    @ViewBuilder
    private var revisionSection: some View {
        if let onRevise {
            VStack(alignment: .leading, spacing: 8) {
                Text("Refine the plan")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                TextEditor(text: $feedbackText)
                    .font(.body)
                    .frame(minHeight: 40, maxHeight: 80)
                    .padding(6)
                    .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                    .overlay(alignment: .topLeading) {
                        if feedbackText.isEmpty {
                            Text("Add context or request changes...")
                                .font(.body)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 12)
                                .allowsHitTesting(false)
                        }
                    }
                    .disabled(isRevising)

                HStack {
                    if isRevising {
                        ProgressView()
                            .controlSize(.small)
                        Text("Revising plan...")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                    }

                    Spacer()

                    Button {
                        let text = feedbackText
                        feedbackText = ""
                        onRevise(text)
                    } label: {
                        Label("Revise Plan", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .disabled(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRevising)
                }
            }
            .padding(.horizontal)
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                onEdit()
            } label: {
                Label("Edit Answers", systemImage: "pencil")
            }
            .buttonStyle(.bordered)
            .disabled(isRevising)

            Spacer()

            Button {
                onQueueLater()
            } label: {
                Label("Queue for Later", systemImage: "moon")
            }
            .buttonStyle(.bordered)
            .disabled(isRevising)

            Button {
                onRunNow()
            } label: {
                Label("Run Now", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRevising)
        }
        .padding(.horizontal)
    }

    // MARK: - JSON Export

    private func copyPlanJSON() {
        let fmt = ISO8601DateFormatter()

        var export: [String: Any] = [
            "exportedAt": fmt.string(from: Date()),
            "project": projectName,
            "taskDescription": taskDescription,
        ]

        // TaskSpec
        var specDict: [String: Any] = [
            "scope": spec.scope.rawValue,
            "estimatedMinutes": spec.estimatedMinutes,
            "deliverables": spec.deliverables,
            "successCriteria": spec.successCriteria,
            "techDecisions": spec.techDecisions,
            "contextSummary": spec.contextSummary,
            "userPreferences": spec.userPreferences,
        ]
        export["taskSpec"] = specDict

        // Q&A
        if !answeredQuestions.isEmpty {
            let qaArray: [[String: Any]] = answeredQuestions.map { q in
                [
                    "question": q.question,
                    "answer": q.resolvedAnswer,
                    "round": q.round,
                    "isAutoFilled": q.isAutoFilled,
                    "autoFilledFrom": q.autoFilledFrom,
                    "isSkipped": q.isSkipped,
                    "reason": q.reason,
                ]
            }
            export["questions"] = qaArray
        }

        // Attachments
        if !attachmentPaths.isEmpty {
            export["attachments"] = attachmentPaths
        }

        // Additional notes
        if !additionalNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            export["additionalNotes"] = additionalNotes
        }

        if let data = try? JSONSerialization.data(withJSONObject: export, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(json, forType: .string)
            copiedJSON = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                copiedJSON = false
            }
        }
    }

    // MARK: - Scope Badge

    private var scopeBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: spec.scope.icon)
            Text(spec.scope.label)
                .fontWeight(.semibold)
            Text("(\(spec.scope.estimateDescription))")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(scopeColor.opacity(0.1), in: Capsule())
        .foregroundStyle(scopeColor)
    }

    private var scopeColor: Color {
        switch spec.scope {
        case .quick: .green
        case .overnight: .blue
        case .multiDay: .purple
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

    // MARK: - File Helpers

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
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

// MARK: - Flow Layout

/// Simple flow layout for wrapping pill tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private struct ArrangeResult {
        var size: CGSize
        var positions: [CGPoint]
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> ArrangeResult {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            totalHeight = y + rowHeight
        }

        return ArrangeResult(size: CGSize(width: maxWidth, height: totalHeight), positions: positions)
    }
}
