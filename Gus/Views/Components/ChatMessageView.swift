import SwiftUI

struct ChatMessageView: View {
    let message: TaskMessage
    var onArtifactTap: ((String) -> Void)?

    @State private var isExpanded: Bool = false

    var body: some View {
        switch message.messageType {
        case .status:
            statusView
        case .error:
            errorView
        case .summary:
            summaryCard
        case .question:
            questionCard
        case .artifact:
            artifactView
        case .text:
            chatBubble
        case .plan:
            statusView
        case .verification:
            statusView
        }
    }

    // MARK: - Status (centered inline label, like iMessage date dividers)

    private var statusView: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.caption2)
            Text(message.content)
                .font(.caption)
                .fontWeight(.medium)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.5), in: Capsule())
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    // MARK: - Error (red inline warning banner)

    private var errorView: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)

            VStack(alignment: .leading, spacing: 2) {
                Text("Error")
                    .font(.caption.bold())
                    .foregroundStyle(.red)
                expandableText
                    .foregroundStyle(.primary.opacity(0.85))
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.red.opacity(0.2), lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }

    // MARK: - Summary (purple-tinted card)

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "doc.text.fill")
                    .font(.caption)
                Text("Summary")
                    .font(.caption.bold())
                Spacer()
                Text(message.createdAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.purple)

            Divider()

            expandableText

            artifactChips
        }
        .padding(12)
        .background(Color.purple.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.purple.opacity(0.15), lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }

    // MARK: - Question (orange card with reply needed badge)

    private var questionCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "questionmark.circle.fill")
                    .font(.caption)
                Text("Question")
                    .font(.caption.bold())
                Spacer()
                if message.awaitingReply {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(.orange)
                            .frame(width: 6, height: 6)
                        Text("Reply needed")
                            .font(.caption2.bold())
                    }
                    .foregroundStyle(.orange)
                }
            }
            .foregroundStyle(.orange)

            Divider()

            expandableText

            Text(message.createdAt, style: .time)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.orange.opacity(0.2), lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }

    // MARK: - Artifact (green file chips)

    private var artifactView: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !message.content.isEmpty {
                Text(message.content)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            artifactChips
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }

    // MARK: - Text (iMessage-style bubbles)

    private var chatBubble: some View {
        let isAI = message.sender == .ai || message.sender == .system
        return HStack(alignment: .top, spacing: 8) {
            if isAI {
                avatar(icon: "sparkle", color: .purple)
            } else {
                Spacer(minLength: 60)
            }

            VStack(alignment: isAI ? .leading : .trailing, spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    expandableText
                    artifactChips
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    isAI ? Color(.controlBackgroundColor) : Color.blue.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 14)
                )

                Text(message.createdAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.quaternary)
            }

            if isAI {
                Spacer(minLength: 60)
            } else {
                avatar(icon: "person.fill", color: .blue)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }

    // MARK: - Shared Components

    private func avatar(icon: String, color: Color) -> some View {
        Image(systemName: icon)
            .font(.caption)
            .foregroundStyle(color)
            .frame(width: 26, height: 26)
            .background(color.opacity(0.1))
            .clipShape(Circle())
    }

    @ViewBuilder
    private var expandableText: some View {
        if isLongMessage && !isExpanded {
            Text(String(message.content.prefix(300)) + "...")
                .font(.callout)
                .textSelection(.enabled)

            Button("Show more") { isExpanded = true }
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                .buttonStyle(.plain)
        } else {
            Text(message.content)
                .font(.callout)
                .textSelection(.enabled)

            if isLongMessage {
                Button("Show less") { isExpanded = false }
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var artifactChips: some View {
        if !message.artifactPaths.isEmpty {
            HStack(spacing: 4) {
                ForEach(message.artifactPaths, id: \.self) { path in
                    Button {
                        onArtifactTap?(path)
                    } label: {
                        Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var isLongMessage: Bool {
        message.content.count > 400
    }
}
