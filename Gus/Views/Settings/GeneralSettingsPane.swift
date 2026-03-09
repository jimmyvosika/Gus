import SwiftUI

struct GeneralSettingsPane: View {
    var scheduler: AgentScheduler?
    var idleDetectionService: IdleDetectionService?
    var calendarService: CalendarService?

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

                // Idle Detection
                if let idle = idleDetectionService {
                    Section("Idle Detection") {
                        HStack {
                            Text("Idle Threshold")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { idle.thresholdMinutes },
                                set: { idle.thresholdMinutes = $0 }
                            )) {
                                ForEach([1, 2, 3, 5, 10, 15], id: \.self) { min in
                                    Text("\(min) min").tag(min)
                                }
                            }
                            .frame(width: 100)
                        }

                        HStack {
                            Text("Status:")
                                .foregroundStyle(.secondary)
                            Image(systemName: idle.idleLevel.icon)
                            Text(idle.idleLevel.label)
                                .foregroundStyle(idle.isIdle ? .orange : .green)
                        }
                        .font(.caption)

                        Text("When idle, GUS runs moderate and heavyweight tasks. Work pauses when you return.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Calendar
                if let cal = calendarService {
                    Section("Calendar-Aware Scheduling") {
                        Toggle("Enable Calendar Awareness", isOn: Binding(
                            get: { cal.isEnabled },
                            set: { cal.isEnabled = $0 }
                        ))

                        if cal.isEnabled {
                            Picker("Pre-Meeting Buffer", selection: Binding(
                                get: { cal.bufferMinutes },
                                set: { cal.bufferMinutes = $0 }
                            )) {
                                Text("5 min").tag(5)
                                Text("10 min").tag(10)
                                Text("15 min").tag(15)
                                Text("30 min").tag(30)
                            }

                            TextField("Focus Keywords (comma-separated)", text: Binding(
                                get: { cal.focusKeywords.joined(separator: ", ") },
                                set: {
                                    cal.focusKeywords = $0.split(separator: ",")
                                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                                }
                            ))

                            if cal.isBusy, let event = cal.currentEvent {
                                HStack {
                                    Image(systemName: "calendar.badge.clock")
                                        .foregroundStyle(.red)
                                    Text("In meeting: \(event.title)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Text("During meetings and focus blocks, GUS suppresses notifications and pauses heavy work.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
