import SwiftUI

/// Settings component for the overnight batch scheduler.
/// Embedded as an EditorSection in WorkGraphView.
struct OvernightSettingsView: View {
    @Bindable var scheduler: OvernightScheduler

    var body: some View {
        EditorSection("Overnight Execution") {
            // Enable toggle + status
            HStack {
                Toggle("Enable Overnight Execution", isOn: $scheduler.isEnabled)
                    .toggleStyle(.switch)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: scheduler.batchState.icon)
                        .foregroundStyle(batchStateColor)
                    Text(scheduler.batchState.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if scheduler.isEnabled {
                // Time window
                HStack(spacing: 16) {
                    HStack(spacing: 6) {
                        Text("Start:")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Picker("", selection: $scheduler.startHour) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }
                        .frame(width: 100)
                    }

                    HStack(spacing: 6) {
                        Text("End:")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Picker("", selection: $scheduler.endHour) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }
                        .frame(width: 100)
                    }

                    HStack(spacing: 6) {
                        Text("Concurrent:")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Stepper("\(scheduler.maxConcurrentSessions)", value: $scheduler.maxConcurrentSessions, in: 1...5)
                    }
                }

                // Next run + Run Now
                HStack {
                    if let nextRun = scheduler.nextScheduledRun {
                        Label("Next run: \(nextRun, style: .relative)", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if scheduler.batchState == .running {
                        Label("Batch running...", systemImage: "moon.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    Button("Run Now") {
                        scheduler.runNow()
                    }
                    .disabled(scheduler.batchState == .running)
                    .font(.callout)
                }
            }

            Text("Auto-execute WorkItems marked with ⚡ during the overnight window. Items run in isolated sessions with stricter policy rules.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    private func formatHour(_ hour: Int) -> String {
        let period = hour >= 12 ? "PM" : "AM"
        let displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return "\(displayHour) \(period)"
    }

    private var batchStateColor: Color {
        switch scheduler.batchState {
        case .idle: Color.secondary
        case .running: Color.orange
        case .completed: Color.green
        case .failed: Color.red
        case .reviewed: Color.blue
        }
    }
}
