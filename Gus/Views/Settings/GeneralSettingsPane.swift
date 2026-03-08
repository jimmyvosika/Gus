import SwiftUI

struct GeneralSettingsPane: View {
    var scheduler: OvernightScheduler?

    var body: some View {
        Form {
            if let scheduler {
                Section("Overnight Execution") {
                    Toggle("Enable Overnight Execution", isOn: Binding(
                        get: { scheduler.isEnabled },
                        set: { scheduler.isEnabled = $0 }
                    ))

                    if scheduler.isEnabled {
                        Picker("Start Hour", selection: Binding(
                            get: { scheduler.startHour },
                            set: { scheduler.startHour = $0 }
                        )) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }

                        Picker("End Hour", selection: Binding(
                            get: { scheduler.endHour },
                            set: { scheduler.endHour = $0 }
                        )) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }

                        Stepper("Max Concurrent Sessions: \(scheduler.maxConcurrentSessions)",
                                value: Binding(
                                    get: { scheduler.maxConcurrentSessions },
                                    set: { scheduler.maxConcurrentSessions = $0 }
                                ), in: 1...5)

                        Divider()

                        Toggle("Wake Mac for overnight execution", isOn: Binding(
                            get: { scheduler.powerScheduler.wakeEnabled },
                            set: { scheduler.setWakeEnabled($0) }
                        ))

                        Text("Wakes the computer at the start of the overnight window, even if the lid is closed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let error = scheduler.powerScheduler.lastScheduleError {
                            Text("Error: \(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        if let nextWake = scheduler.powerScheduler.nextScheduledWake {
                            Text("Next wake: \(nextWake, style: .relative)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Text("Auto-execute WorkItems marked with ⚡ during the overnight window. Items run in isolated sessions with stricter policy rules.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Overnight scheduler not available.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }

    private func formatHour(_ hour: Int) -> String {
        let period = hour >= 12 ? "PM" : "AM"
        let displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return "\(displayHour) \(period)"
    }
}
