import SwiftUI
import SwiftData

struct ChatMessageView: View {
    let message: TaskMessage
    var onAnswerQuestion: ((TaskMessage, String) -> Void)?
    var onArtifactTap: ((String) -> Void)?

    @State private var answerText = ""

    var body: some View {
        switch message.messageType {
        case .status:
            statusView
        case .error:
            messageRow(borderColor: .red)
        case .summary:
            messageRow()
        case .question:
            questionRow
        case .artifact:
            artifactView
        case .text:
            messageRow()
        case .plan:
            planView
        case .verification:
            verificationRow
        }
    }

    // MARK: - Provider Header

    @ViewBuilder
    private func providerHeader(overrideLabel: String? = nil) -> some View {
        HStack(spacing: 8) {
            // Provider logo
            providerIcon
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            // Provider name + model
            Text(overrideLabel ?? providerLabel)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(providerColor)

            Spacer()

            // Step number + timestamp
            HStack(spacing: 4) {
                if message.stepNumber > 0 {
                    Text("Step \(message.stepNumber)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(message.createdAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var providerIcon: some View {
        if let provider = message.provider, let logoName = provider.logoImageName, let img = NSImage(named: logoName) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else if message.sender == .human {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.blue)
        } else if message.sender == .system {
            Image(systemName: "gearshape.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
        } else {
            // Fallback: use SF Symbol from LLMProvider.icon
            let iconName = message.provider?.icon ?? "sparkle"
            Image(systemName: iconName)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(providerColor)
        }
    }

    private var providerLabel: String {
        if message.sender == .human { return "You" }
        if message.sender == .system { return "System" }
        let providerName = message.provider?.label ?? "Gus"
        let modelName = message.modelRaw.isEmpty ? "" : " · \(message.modelRaw)"
        return "\(providerName)\(modelName)"
    }

    private var providerColor: Color {
        if message.sender == .human { return .blue }
        if message.sender == .system { return .secondary }
        guard let provider = message.provider else { return .purple }
        return Color(hex: provider.brandColor)
    }

    // MARK: - Expandable Text State
    @State private var isExpanded: Bool = false
    private var isLongMessage: Bool { message.content.count > 400 }

    // MARK: - Message Row (generic)

    private func messageRow(borderColor: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader()

            VStack(alignment: .leading, spacing: 4) {
                Text(isExpanded || !isLongMessage ? message.content : String(message.content.prefix(400)) + "…")
                    .font(.body)
                    .textSelection(.enabled)
                if isLongMessage {
                    Button(isExpanded ? "Show less" : "Show more") {
                        withAnimation { isExpanded.toggle() }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                }
            }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(borderColor ?? .clear, lineWidth: borderColor != nil ? 1.5 : 0)
                )

            if !message.artifactPaths.isEmpty {
                artifactChips
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: - Card Background

    private var cardBackground: Color {
        switch message.sender {
        case .human: Color.blue.opacity(0.12)
        case .system: Color.secondary.opacity(0.08)
        case .ai: Color.primary.opacity(0.06)
        }
    }

    // MARK: - Status View

    private var statusView: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(message.content)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 16)
    }

    // MARK: - Question Row

    private var questionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader()

            VStack(alignment: .leading, spacing: 8) {
                if message.awaitingReply {
                    Label("Reply needed", systemImage: "exclamationmark.bubble")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.orange)
                }
                Text(message.content)
                    .font(.body)
                    .textSelection(.enabled)

                // Interactive answer input when awaiting reply
                if message.awaitingReply {
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("Type your answer...", text: $answerText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)
                            .onSubmit {
                                submitAnswer()
                            }

                        if !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Done") {
                                submitAnswer()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.orange.opacity(0.3), lineWidth: 1)
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func submitAnswer() {
        let trimmed = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAnswerQuestion?(message, trimmed)
        answerText = ""
    }

    // MARK: - Plan View

    private var planView: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader(overrideLabel: "Task Plan")

            Text(message.content)
                .font(.body)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.purple.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.purple.opacity(0.2), lineWidth: 1)
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: - Verification Row

    private var verificationRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader(overrideLabel: "Verification · \(message.modelRaw.isEmpty ? "check" : message.modelRaw)")

            Text(message.content)
                .font(.body)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(verificationBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(verificationBorderColor, lineWidth: 1.5)
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var verificationBackground: Color {
        if message.content.contains("✅") { return Color.green.opacity(0.06) }
        if message.content.contains("❌") { return Color.red.opacity(0.06) }
        return Color.orange.opacity(0.06)
    }

    private var verificationBorderColor: Color {
        if message.content.contains("✅") { return .green.opacity(0.3) }
        if message.content.contains("❌") { return .red.opacity(0.3) }
        return .orange.opacity(0.3)
    }

    // MARK: - Artifact View

    private var artifactView: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader()
            artifactChips
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var artifactChips: some View {
        FlowLayout(spacing: 6) {
            ForEach(message.artifactPaths, id: \.self) { path in
                Button {
                    onArtifactTap?(path)
                } label: {
                    Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc.fill")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - FlowLayout (moved from deleted TaskSpecReviewCard.swift)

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
