import SwiftUI
import SwiftData

struct SafetySettingsPane: View {
    @Environment(\.modelContext) private var modelContext
    var deadManSwitch: DeadManSwitch?
    var tokenBudgetMonitor: TokenBudgetMonitor?

    @Query private var contacts: [EmergencyContact]

    @State private var newContactName = ""
    @State private var newContactPhone = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox("Dead Man's Switch") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Enabled", isOn: Binding(
                            get: { deadManSwitch?.isArmed ?? true },
                            set: { deadManSwitch?.isArmed = $0 }
                        ))

                        HStack {
                            Text("Inactivity threshold:")
                            Stepper(
                                "\(deadManSwitch?.inactivityThresholdHours ?? 48) hours",
                                value: Binding(
                                    get: { deadManSwitch?.inactivityThresholdHours ?? 48 },
                                    set: { deadManSwitch?.inactivityThresholdHours = $0 }
                                ),
                                in: 12...168,
                                step: 12
                            )
                        }

                        if deadManSwitch?.hasTripped == true {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                Text("Switch has tripped — agents are paused")
                                Spacer()
                                Button("Reset & Resume") {
                                    deadManSwitch?.reset()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .padding(4)
                }

                GroupBox("Emergency Contacts") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(contacts) { contact in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(contact.name).font(.caption.weight(.semibold))
                                    Text(contact.phone).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { contact.isEnabled },
                                    set: { contact.isEnabled = $0; try? modelContext.save() }
                                ))
                                .labelsHidden()
                                Button(role: .destructive) {
                                    modelContext.delete(contact)
                                    try? modelContext.save()
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }

                        Divider()

                        HStack {
                            TextField("Name", text: $newContactName)
                                .frame(width: 120)
                            TextField("Phone (+1...)", text: $newContactPhone)
                                .frame(width: 150)
                            Button("Add") {
                                guard !newContactName.isEmpty, !newContactPhone.isEmpty else { return }
                                let contact = EmergencyContact(name: newContactName, phone: newContactPhone)
                                modelContext.insert(contact)
                                try? modelContext.save()
                                newContactName = ""
                                newContactPhone = ""
                            }
                            .disabled(newContactName.isEmpty || newContactPhone.isEmpty)
                        }
                    }
                    .padding(4)
                }

                GroupBox("Token Budget Thresholds") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Pause at:")
                            Stepper(
                                "\(tokenBudgetMonitor?.pauseThreshold ?? 200)% of estimate",
                                value: Binding(
                                    get: { tokenBudgetMonitor?.pauseThreshold ?? 200 },
                                    set: { tokenBudgetMonitor?.pauseThreshold = $0 }
                                ),
                                in: 100...500,
                                step: 25
                            )
                        }

                        HStack {
                            Text("Absolute ceiling:")
                            TextField("Tokens", value: Binding(
                                get: { tokenBudgetMonitor?.absoluteCeilingTokens ?? 2_000_000 },
                                set: { tokenBudgetMonitor?.absoluteCeilingTokens = $0 }
                            ), format: .number)
                            .frame(width: 120)
                        }
                    }
                    .padding(4)
                }
            }
            .padding()
        }
    }
}
