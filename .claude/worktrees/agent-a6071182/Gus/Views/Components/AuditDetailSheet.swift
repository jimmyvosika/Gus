import SwiftUI

struct AuditDetailSheet: View {
    let entry: PolicyAuditEntry
    let viewModel: AutopilotViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Text("Audit Entry Detail")
                    .font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            // Summary
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tool").font(.caption).foregroundStyle(.secondary)
                    Text(entry.tool).font(.body.monospaced().weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Agent").font(.caption).foregroundStyle(.secondary)
                    Text(entry.agent.label).font(.body)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Risk").font(.caption).foregroundStyle(.secondary)
                    Text(entry.riskLevel.label)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color(hex: entry.riskLevel.color))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Decision").font(.caption).foregroundStyle(.secondary)
                    Label(entry.decision.label, systemImage: entry.decision.icon)
                        .font(.body)
                }
                Spacer()
            }

            // Matched Rule
            if let ruleID = entry.ruleID {
                let matchedRule = viewModel.rules.first { $0.id == ruleID }
                EditorSection("Matched Rule") {
                    if let rule = matchedRule {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.name).font(.body.weight(.medium))
                            Text("Pattern: \(rule.toolPattern)").font(.caption.monospaced())
                            if !rule.commandPattern.isEmpty {
                                Text("Command: \(rule.commandPattern)").font(.caption.monospaced())
                            }
                            Text("Action: \(rule.action.label)").font(.caption)
                        }
                    } else {
                        Text("Rule \(ruleID.uuidString.prefix(8))... (deleted)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                EditorSection("Matched Rule") {
                    Text("Default risk-based decision (\(entry.riskLevel.label) risk)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            // Full Arguments
            EditorSection("Arguments") {
                if let data = entry.fullArgumentsData,
                   let json = try? JSONSerialization.jsonObject(with: data),
                   let pretty = try? JSONSerialization.data(withJSONObject: json, options: .prettyPrinted),
                   let str = String(data: pretty, encoding: .utf8) {
                    ScrollView {
                        Text(str)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200)
                } else {
                    Text(entry.argumentsSummary.isEmpty ? "No arguments" : entry.argumentsSummary)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Actions
            HStack {
                Button("Create Rule from This") {
                    createRuleFromEntry()
                    dismiss()
                }

                Spacer()

                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 550)
        .frame(minHeight: 400)
    }

    private func createRuleFromEntry() {
        viewModel.editingRule = nil
        let command = extractCommand()
        viewModel.createRule(
            name: "Rule from \(entry.tool)",
            toolPattern: entry.tool,
            commandPattern: command,
            riskLevel: entry.riskLevel,
            action: .ask,
            priority: 50
        )
    }

    private func extractCommand() -> String {
        guard let data = entry.fullArgumentsData,
              let args = try? JSONDecoder().decode([String: String].self, from: data) else { return "" }
        return args["command"] ?? ""
    }
}
