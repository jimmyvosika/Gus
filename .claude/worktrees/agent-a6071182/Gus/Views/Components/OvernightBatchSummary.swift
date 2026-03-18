import SwiftUI

struct OvernightBatchSummary: View {
    let tasks: [ProjectTask]
    var onMarkAllReviewed: (() -> Void)?
    @Binding var isCollapsed: Bool

    var body: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button {
                        withAnimation { isCollapsed.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.caption2)
                            Text("Completed Today (\(tasks.count))")
                                .font(.caption.weight(.medium))
                        }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)

                    Spacer()

                    if !isCollapsed {
                        Button("All Reviewed") {
                            onMarkAllReviewed?()
                        }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                    }
                }

                if !isCollapsed {
                    ForEach(tasks, id: \.id) { task in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                            Text(task.project?.name ?? "Unknown")
                                .font(.caption)
                                .foregroundStyle(Color(hex: task.project?.colorHex ?? "#888"))
                            Text("— \(task.title)")
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let completed = task.completedAt {
                                Text(completed, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
