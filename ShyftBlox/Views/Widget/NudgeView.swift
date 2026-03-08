import SwiftUI

/// Floating "Next Up" panel shown when idle during work hours.
/// Displays the suggested project, top tasks, and play/snooze/dismiss controls.
struct NudgeView: View {
    let nudgeService: NudgeService
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Color bar at top
            if let project = nudgeService.suggestedProject {
                Color(hex: project.colorHex)
                    .frame(height: 4)
            }

            VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack {
                    Text("Next Up")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(action: nudgeService.dismiss) {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Dismiss until next idle period")
                }

                // Project info
                if let project = nudgeService.suggestedProject {
                    HStack(spacing: 10) {
                        ProjectIconView(project: project, size: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(project.name)
                                .font(.headline)
                            Text(TimeFormatting.duration(minutes: nudgeService.suggestedDuration) + " block")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Top tasks
                if !nudgeService.topTasks.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(nudgeService.topTasks, id: \.id) { task in
                            HStack(spacing: 6) {
                                Image(systemName: task.isUrgent ? "exclamationmark.circle.fill" : "circle")
                                    .font(.caption2)
                                    .foregroundStyle(task.isUrgent ? .red : .secondary)
                                Text(task.title)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                // Action buttons
                HStack(spacing: 8) {
                    Button(action: onStart) {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Menu {
                        Button("15 min") { nudgeService.snooze(minutes: 15) }
                        Button("30 min") { nudgeService.snooze(minutes: 30) }
                        Button("1 hour") { nudgeService.snooze(minutes: 60) }
                    } label: {
                        Label("Snooze", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()
                }
            }
            .padding(14)
        }
        .frame(width: 240)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }
}
