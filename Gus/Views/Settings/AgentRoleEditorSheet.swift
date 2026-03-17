import SwiftUI

struct AgentRoleEditorSheet: View {
    let role: AgentRole
    var onSave: (_ systemPrompt: String, _ temperature: Double, _ priorities: [String], _ negativeConstraints: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editedPrompt: String = ""
    @State private var editedTemperature: Double = 0.7
    @State private var editedPriorities: [String] = []
    @State private var editedConstraints: [String] = []
    @State private var newPriority: String = ""
    @State private var newConstraint: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Edit \(role.name)")
                    .font(.title3.bold())
                Spacer()
                Text("Saving creates \(AgentRole.nextVersionTag(from: role.versionTag))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // System Prompt
                    VStack(alignment: .leading, spacing: 4) {
                        Text("System Prompt")
                            .font(.subheadline.bold())
                        TextEditor(text: $editedPrompt)
                            .font(.body.monospaced())
                            .frame(minHeight: 200)
                            .border(.separator)
                    }

                    // Temperature
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Temperature: \(String(format: "%.1f", editedTemperature))")
                            .font(.subheadline.bold())
                        Slider(value: $editedTemperature, in: 0...2, step: 0.1)
                    }

                    // Priorities
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Priorities")
                            .font(.subheadline.bold())
                        ForEach(editedPriorities.indices, id: \.self) { i in
                            HStack {
                                Text(editedPriorities[i])
                                    .font(.subheadline)
                                Spacer()
                                Button(role: .destructive) {
                                    editedPriorities.remove(at: i)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack {
                            TextField("Add priority", text: $newPriority)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addPriority() }
                            Button("Add") { addPriority() }
                                .disabled(newPriority.isEmpty)
                        }
                    }

                    // Negative Constraints
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Negative Constraints")
                            .font(.subheadline.bold())
                        ForEach(editedConstraints.indices, id: \.self) { i in
                            HStack {
                                Text(editedConstraints[i])
                                    .font(.subheadline)
                                Spacer()
                                Button(role: .destructive) {
                                    editedConstraints.remove(at: i)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack {
                            TextField("Add constraint", text: $newConstraint)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addConstraint() }
                            Button("Add") { addConstraint() }
                                .disabled(newConstraint.isEmpty)
                        }
                    }
                }
                .padding()
            }

            Divider()

            // Footer
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save as \(AgentRole.nextVersionTag(from: role.versionTag))") {
                    onSave(editedPrompt, editedTemperature, editedPriorities, editedConstraints)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(editedPrompt.isEmpty)
            }
            .padding()
        }
        .frame(minWidth: 550, minHeight: 500)
        .onAppear {
            editedPrompt = role.systemPrompt
            editedTemperature = role.temperature
            editedPriorities = role.priorities
            editedConstraints = role.negativeConstraints
        }
    }

    private func addPriority() {
        guard !newPriority.isEmpty else { return }
        editedPriorities.append(newPriority)
        newPriority = ""
    }

    private func addConstraint() {
        guard !newConstraint.isEmpty else { return }
        editedConstraints.append(newConstraint)
        newConstraint = ""
    }
}
