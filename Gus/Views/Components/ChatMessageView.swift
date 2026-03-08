import SwiftUI

struct ChatMessageView: View {
    let message: TaskMessage
    var onArtifactTap: ((String) -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.sender == .ai {
                aiAvatar
                messageContent
                Spacer(minLength: 40)
            } else {
                Spacer(minLength: 40)
                messageContent
                humanAvatar
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var aiAvatar: some View {
        Image(systemName: "sparkle")
            .font(.caption)
            .foregroundStyle(.purple)
            .frame(width: 24, height: 24)
            .background(.purple.opacity(0.1))
            .clipShape(Circle())
    }

    private var humanAvatar: some View {
        Image(systemName: "person.fill")
            .font(.caption)
            .foregroundStyle(.blue)
            .frame(width: 24, height: 24)
            .background(.blue.opacity(0.1))
            .clipShape(Circle())
    }

    @ViewBuilder
    private var messageContent: some View {
        VStack(alignment: message.sender == .ai ? .leading : .trailing, spacing: 4) {
            // Type badge
            if message.messageType != .text {
                Text(message.messageType.label)
                    .font(.caption2)
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(badgeColor.opacity(0.1))
                    .clipShape(Capsule())
            }

            // Content
            Text(message.content)
                .font(.body)
                .textSelection(.enabled)
                .padding(10)
                .background(bubbleColor)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            // Awaiting reply indicator
            if message.awaitingReply {
                Label("Reply needed", systemImage: "exclamationmark.bubble")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            // Artifact chips
            if !message.artifactPaths.isEmpty {
                HStack(spacing: 4) {
                    ForEach(message.artifactPaths, id: \.self) { path in
                        Button {
                            onArtifactTap?(path)
                        } label: {
                            Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc")
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.secondary.opacity(0.1))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Timestamp
            Text(message.createdAt, style: .time)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var bubbleColor: Color {
        message.sender == .ai ? Color(.controlBackgroundColor) : .blue.opacity(0.15)
    }

    private var badgeColor: Color {
        switch message.messageType {
        case .summary: .purple
        case .question: .orange
        case .status: .blue
        case .error: .red
        case .artifact: .green
        case .text: .secondary
        }
    }
}
