import SwiftUI

struct TriageItemRow: View {
    let item: TriageItem
    var onReply: (() -> Void)?
    var onOpenChat: (() -> Void)?
    var onMarkReviewed: (() -> Void)?
    var onRetry: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Status indicator
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.projectName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: item.projectColorHex))
                    Text(kindLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(item.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Text(item.subtitle)
                    .font(.caption)
                    .lineLimit(2)
                    .foregroundStyle(.secondary)

                // Action buttons
                HStack(spacing: 8) {
                    switch item.kind {
                    case .question:
                        actionButton("Reply", icon: "arrowshape.turn.up.left.fill", action: onReply)
                        actionButton("Open Chat", icon: "bubble.left.fill", action: onOpenChat)
                    case .awaitingReview:
                        actionButton("Mark Reviewed", icon: "checkmark.circle.fill", action: onMarkReviewed)
                        actionButton("Open Chat", icon: "bubble.left.fill", action: onOpenChat)
                    case .failedStep:
                        actionButton("Retry", icon: "arrow.clockwise", action: onRetry)
                        actionButton("Open Chat", icon: "bubble.left.fill", action: onOpenChat)
                        actionButton("Dismiss", icon: "xmark", action: onDismiss)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    private func actionButton(_ label: String, icon: String, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            Label(label, systemImage: icon)
                .font(.caption2)
        }
        .buttonStyle(.borderless)
        .tint(item.kind == .failedStep && label == "Dismiss" ? .secondary : .accentColor)
    }

    private var statusColor: Color {
        switch item.kind {
        case .question: .yellow
        case .awaitingReview: .green
        case .failedStep: .red
        }
    }

    private var kindLabel: String {
        switch item.kind {
        case .question: "needs reply"
        case .awaitingReview: "completed"
        case .failedStep: "failed"
        }
    }
}
