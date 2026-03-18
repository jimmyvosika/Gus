import SwiftUI

struct RuleTemplateSheet: View {
    let viewModel: AutopilotViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTemplate: RuleTemplate?
    @State private var selectedRuleIDs: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Rule Templates")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            if let template = selectedTemplate {
                templateDetail(template)
            } else {
                templateList
            }

            Divider()

            HStack {
                if selectedTemplate != nil {
                    Button("Back") { selectedTemplate = nil; selectedRuleIDs = [] }
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .frame(width: 500, height: 450)
    }

    private var templateList: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(RuleTemplateProvider.templates) { template in
                    Button {
                        selectedTemplate = template
                        selectedRuleIDs = Set(template.rules.map(\.id))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name)
                                    .font(.body.weight(.medium))
                                Text(template.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(template.rules.count) rules")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.03))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
    }

    private func templateDetail(_ template: RuleTemplate) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(template.name)
                        .font(.title3.weight(.semibold))
                    Text(template.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 8)

                    ForEach(template.rules) { rule in
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(
                                get: { selectedRuleIDs.contains(rule.id) },
                                set: { isOn in
                                    if isOn { selectedRuleIDs.insert(rule.id) }
                                    else { selectedRuleIDs.remove(rule.id) }
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()

                            Text(rule.name)
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(rule.toolPattern)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)

                            Text(rule.action.label)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.1))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                    }
                }
                .padding(24)
            }

            Divider()

            HStack {
                Button("Select All") { selectedRuleIDs = Set(template.rules.map(\.id)) }
                    .font(.caption)
                Button("Select None") { selectedRuleIDs = [] }
                    .font(.caption)
                Spacer()
                Button("Apply \(selectedRuleIDs.count) Rules") {
                    let selected = template.rules.filter { selectedRuleIDs.contains($0.id) }
                    for rule in selected {
                        viewModel.applyTemplateRule(rule)
                    }
                    dismiss()
                }
                .disabled(selectedRuleIDs.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
    }
}
