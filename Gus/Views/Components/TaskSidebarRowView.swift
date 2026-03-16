import SwiftUI

/// Enriched sidebar row showing live status, progress bar, personality avatars, and local/cloud counts.
struct TaskSidebarRowView: View {
    let item: TaskChatSidebarItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Title + unread badge
            HStack {
                Text(item.taskTitle)
                    .font(.system(size: 12, weight: item.unreadCount > 0 ? .bold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if item.unreadCount > 0 {
                    Text("\(item.unreadCount)")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
            }

            // Live status line
            if !item.liveStatus.isEmpty {
                Text(item.liveStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // Progress bar (only during execution)
            if item.totalSteps > 0 {
                ProgressView(value: Double(item.completedSteps), total: Double(item.totalSteps))
                    .progressViewStyle(.linear)
                    .tint(.blue)
                HStack {
                    Text("Step \(item.completedSteps)/\(item.totalSteps)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

            // Personality avatars + local/cloud counts
            HStack {
                // Personality emoji circles
                HStack(spacing: 2) {
                    ForEach(item.personalityEmojis.prefix(5), id: \.self) { emoji in
                        ZStack {
                            Circle()
                                .fill(Color.purple.opacity(0.15))
                                .frame(width: 18, height: 18)
                            Text(emoji)
                                .font(.system(size: 9))
                        }
                    }
                    if item.personalityEmojis.count > 5 {
                        Text("+\(item.personalityEmojis.count - 5)")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                // Local/cloud counters
                HStack(spacing: 4) {
                    if item.localCallCount > 0 {
                        Text("\(item.localCallCount) local")
                            .font(.system(size: 9))
                            .foregroundStyle(.purple)
                    }
                    if item.localCallCount > 0 && item.cloudCallCount > 0 {
                        Text("·")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    if item.cloudCallCount > 0 {
                        Text("\(item.cloudCallCount) cloud")
                            .font(.system(size: 9))
                            .foregroundStyle(.green)
                    }
                    if item.localCallCount == 0 && item.cloudCallCount == 0 {
                        Text("no calls yet")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(8)
    }
}
