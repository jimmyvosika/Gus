import SwiftUI

/// Sidebar row for a task in the Task Chat hub.
struct TaskChatRowView: View {
    let item: TaskChatSidebarItem

    var body: some View {
        HStack(spacing: 10) {
            // Project color accent bar
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(hex: item.projectColorHex))
                .frame(width: 4, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                // Title + timestamp
                HStack(alignment: .firstTextBaseline) {
                    Text(item.taskTitle)
                        .font(.callout)
                        .fontWeight(item.unreadCount > 0 ? .semibold : .regular)
                        .lineLimit(1)

                    Spacer()

                    Text(relativeTimestamp(item.lastMessageDate))
                        .font(.caption2)
                        .foregroundStyle(item.unreadCount > 0 ? Color.accentColor : .secondary)
                }

                // Preview + badges
                HStack(spacing: 6) {
                    // Progress icon
                    Image(systemName: item.progress.icon)
                        .font(.system(size: 9))
                        .foregroundStyle(progressColor)

                    Text(item.lastMessageContent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    Spacer(minLength: 4)

                    if item.hasAwaitingReply {
                        Image(systemName: "exclamationmark.bubble.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    if item.unreadCount > 0 {
                        Text("\(item.unreadCount)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Color.accentColor, in: Circle())
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var progressColor: Color {
        switch item.progress {
        case .done: .green
        case .inProgress, .investigating: .blue
        case .awaitingReview, .awaitingHuman: .orange
        case .paused: .yellow
        case .fresh: .secondary
        }
    }

    private func relativeTimestamp(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
