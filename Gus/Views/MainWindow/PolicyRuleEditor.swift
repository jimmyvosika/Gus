import SwiftUI

struct PolicyRuleEditor: View {
    @Environment(\.dismiss) var dismiss
    let viewModel: AutopilotViewModel
    let existingRule: PolicyRule?

    @State private var name: String = ""
    @State private var scope: PolicyScope = .global
    @State private var agent: AgentType = .any
    @State private var toolPattern: String = "*"
    @State private var commandPattern: String = ""
    @State private var pathPattern: String = ""
    @State private var riskLevel: RiskLevel = .medium
    @State private var action: PolicyAction = .ask
    @State private var priority: Int = 50

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(existingRule != nil ? "Edit Rule" : "New Rule")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Rule Name
                    EditorSection("Rule Name") {
                        TextField("e.g. Allow test commands", text: $name)
                            .textFieldStyle(.roundedBorder)
                    }

                    // Scope & Agent
                    EditorSection("Scope & Agent") {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Scope")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $scope) {
                                    ForEach(PolicyScope.allCases, id: \.self) { s in
                                        Text(s.rawValue.capitalized).tag(s)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 120)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Agent")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $agent) {
                                    ForEach(AgentType.allCases, id: \.self) { a in
                                        Text(a.label).tag(a)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 160)
                            }
                        }
                    }

                    // Pattern Matching
                    EditorSection("Pattern Matching", help: "Use * for wildcard. Tool patterns match tool names. Command patterns are regex for Bash commands. Path patterns are regex for file paths.") {
                        VStack(spacing: 8) {
                            LabeledField("Tool Pattern", text: $toolPattern, placeholder: "Write|Edit|Bash|*")
                            LabeledField("Command Pattern", text: $commandPattern, placeholder: "^git (status|log|diff)")
                            LabeledField("Path Pattern", text: $pathPattern, placeholder: ".*\\.(swift|ts)$")
                        }
                    }

                    // Risk & Action
                    EditorSection("Risk Level & Action") {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Risk Level")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 4) {
                                    ForEach(RiskLevel.allCases, id: \.self) { level in
                                        Button {
                                            riskLevel = level
                                        } label: {
                                            Text(level.label)
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(riskLevel == level ? Color(hex: level.color).opacity(0.2) : Color.primary.opacity(0.05))
                                                .foregroundStyle(riskLevel == level ? Color(hex: level.color) : .secondary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Spacer()

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Action")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $action) {
                                    ForEach(PolicyAction.allCases, id: \.self) { a in
                                        Text(a.label).tag(a)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 140)
                            }
                        }
                    }

                    // Priority
                    EditorSection("Priority", help: "Higher priority rules are evaluated first (0–200).") {
                        HStack(spacing: 8) {
                            Text("\(priority)")
                                .font(.body.monospacedDigit())
                                .frame(width: 40, alignment: .trailing)
                            Stepper("", value: $priority, in: 0...200, step: 10)
                                .labelsHidden()
                        }
                    }
                }
                .padding(24)
            }

            Divider()

            // Footer
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(existingRule != nil ? "Save" : "Create") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .frame(width: 500, height: 520)
        .onAppear { loadExisting() }
    }

    private func loadExisting() {
        guard let rule = existingRule else { return }
        name = rule.name
        scope = rule.scope
        agent = rule.agent
        toolPattern = rule.toolPattern
        commandPattern = rule.commandPattern
        pathPattern = rule.pathPattern
        riskLevel = rule.riskLevel
        action = rule.action
        priority = rule.priority
    }

    private func save() {
        if let rule = existingRule {
            viewModel.updateRule(
                rule,
                name: name,
                scope: scope,
                agent: agent,
                toolPattern: toolPattern,
                commandPattern: commandPattern,
                pathPattern: pathPattern,
                riskLevel: riskLevel,
                action: action,
                priority: priority
            )
        } else {
            viewModel.createRule(
                name: name,
                scope: scope,
                agent: agent,
                toolPattern: toolPattern,
                commandPattern: commandPattern,
                pathPattern: pathPattern,
                riskLevel: riskLevel,
                action: action,
                priority: priority
            )
        }
        dismiss()
    }
}

// MARK: - Labeled Field Helper

private struct LabeledField: View {
    let label: String
    @Binding var text: String
    let placeholder: String

    init(_ label: String, text: Binding<String>, placeholder: String = "") {
        self.label = label
        self._text = text
        self.placeholder = placeholder
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .trailing)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospaced())
        }
    }
}
