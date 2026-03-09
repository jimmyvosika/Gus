import SwiftUI
import SwiftData

struct EmailFilterRuleEditor: View {
    let modelContext: ModelContext
    @State private var rules: [EmailFilterRule] = []
    @State private var editingRule: EmailFilterRule?
    @State private var showingEditor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Filter Rules")
                    .font(.headline)
                Spacer()
                Button("Add Rule") {
                    let rule = EmailFilterRule(name: "New Rule")
                    rule.priority = (rules.map(\.priority).max() ?? 0) + 1
                    modelContext.insert(rule)
                    editingRule = rule
                    showingEditor = true
                    refreshRules()
                }
            }

            if rules.isEmpty {
                ContentUnavailableView(
                    "No Filter Rules",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Create rules to automatically organize incoming emails.")
                )
            } else {
                List {
                    ForEach(rules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(rule.name)
                                        .font(.body)
                                    if !rule.isActive {
                                        Text("Disabled")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(.secondary.opacity(0.1))
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(ruleSummary(rule))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Text(rule.action.label)
                                .font(.caption)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.secondary.opacity(0.1))
                                .clipShape(Capsule())

                            Button {
                                editingRule = rule
                                showingEditor = true
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.plain)

                            Button {
                                modelContext.delete(rule)
                                try? modelContext.save()
                                refreshRules()
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            if let rule = editingRule {
                FilterRuleEditSheet(rule: rule, modelContext: modelContext) {
                    showingEditor = false
                    editingRule = nil
                    refreshRules()
                }
            }
        }
        .onAppear { refreshRules() }
    }

    private func refreshRules() {
        let descriptor = FetchDescriptor<EmailFilterRule>(
            sortBy: [SortDescriptor(\.priority)]
        )
        rules = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func ruleSummary(_ rule: EmailFilterRule) -> String {
        var parts: [String] = []
        if !rule.fromPattern.isEmpty { parts.append("From: \(rule.fromPattern)") }
        if !rule.subjectPattern.isEmpty { parts.append("Subject: \(rule.subjectPattern)") }
        if !rule.senderDomain.isEmpty { parts.append("Domain: \(rule.senderDomain)") }
        return parts.isEmpty ? "No conditions" : parts.joined(separator: " • ")
    }
}

private struct FilterRuleEditSheet: View {
    @Bindable var rule: EmailFilterRule
    let modelContext: ModelContext
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var fromPattern: String = ""
    @State private var subjectPattern: String = ""
    @State private var bodyPattern: String = ""
    @State private var senderDomain: String = ""
    @State private var actionRaw: String = "archive"
    @State private var targetLabel: String = ""
    @State private var priority: Int = 0
    @State private var isActive: Bool = true

    var body: some View {
        VStack(spacing: 16) {
            Text("Edit Filter Rule")
                .font(.headline)

            Form {
                TextField("Name", text: $name)

                Section("Conditions (LIKE patterns: % = any, _ = single char)") {
                    TextField("From Pattern", text: $fromPattern, prompt: Text("e.g. %@newsletter.com"))
                    TextField("Subject Pattern", text: $subjectPattern, prompt: Text("e.g. %Weekly%"))
                    TextField("Body Pattern", text: $bodyPattern, prompt: Text("e.g. %unsubscribe%"))
                    TextField("Sender Domain", text: $senderDomain, prompt: Text("e.g. marketing.com"))
                }

                Section("Action") {
                    Picker("Action", selection: $actionRaw) {
                        ForEach(EmailFilterAction.allCases, id: \.rawValue) { action in
                            Text(action.label).tag(action.rawValue)
                        }
                    }
                    if actionRaw == "label" {
                        TextField("Label", text: $targetLabel)
                    }
                }

                Section {
                    Stepper("Priority: \(priority)", value: $priority, in: 0...100)
                    Toggle("Active", isOn: $isActive)
                }
            }

            HStack {
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    rule.name = name
                    rule.fromPattern = fromPattern
                    rule.subjectPattern = subjectPattern
                    rule.bodyPattern = bodyPattern
                    rule.senderDomain = senderDomain
                    rule.actionRaw = actionRaw
                    rule.targetLabel = targetLabel
                    rule.priority = priority
                    rule.isActive = isActive
                    try? modelContext.save()
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 450)
        .onAppear {
            name = rule.name
            fromPattern = rule.fromPattern
            subjectPattern = rule.subjectPattern
            bodyPattern = rule.bodyPattern
            senderDomain = rule.senderDomain
            actionRaw = rule.actionRaw
            targetLabel = rule.targetLabel
            priority = rule.priority
            isActive = rule.isActive
        }
    }
}
