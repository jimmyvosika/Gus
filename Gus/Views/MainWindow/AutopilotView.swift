import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct AutopilotView: View {
    @Bindable var viewModel: AutopilotViewModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Status bar
            statusBar
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            // Segmented picker
            Picker("", selection: $viewModel.selectedSegment) {
                ForEach(AutopilotSegment.allCases, id: \.self) { seg in
                    Text(seg.rawValue).tag(seg)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch viewModel.selectedSegment {
                    case .rules:
                        policyRulesSection
                    case .patterns:
                        trustPatternStatsRow
                        trustPatternsSection
                        graduationHistorySection
                    case .analytics:
                        AutopilotAnalyticsView(viewModel: viewModel)
                    case .settings:
                        OvernightModeSettings(viewModel: viewModel)
                    }

                    // Audit log always visible
                    auditLogSection
                }
                .padding(16)
            }
        }
        .onAppear { viewModel.refresh() }
        .sheet(isPresented: $viewModel.showingAuditDetail) {
            if let entry = viewModel.selectedAuditEntry {
                AuditDetailSheet(entry: entry, viewModel: viewModel)
            }
        }
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            // Enable/disable toggle
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.policyEngine.isEnabled ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text(viewModel.policyEngine.isEnabled ? "Autopilot Active" : "Autopilot Off")
                    .font(.subheadline.weight(.semibold))
            }

            Button {
                viewModel.policyEngine.toggleEnabled()
            } label: {
                Text(viewModel.policyEngine.isEnabled ? "Disable" : "Enable")
                    .font(.caption)
            }

            Spacer()

            // Connected agents badge
            if viewModel.connectedAgentsCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption2)
                    Text("\(viewModel.connectedAgentsCount) agent\(viewModel.connectedAgentsCount == 1 ? "" : "s")")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            }

            // Decisions today
            HStack(spacing: 4) {
                Image(systemName: "shield.checkered")
                    .font(.caption2)
                Text("\(viewModel.policyEngine.decisionsToday) decisions")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Policy Rules

    private var policyRulesSection: some View {
        EditorSection("Policy Rules") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(RiskLevel.allCases, id: \.self) { risk in
                    let rulesForRisk = viewModel.rulesByRisk[risk] ?? []
                    if !rulesForRisk.isEmpty {
                        riskGroupHeader(risk)
                        ForEach(rulesForRisk, id: \.id) { rule in
                            ruleRow(rule)
                        }
                    }
                }

                if viewModel.rules.isEmpty {
                    Text("No rules configured. Use Templates or create a rule.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }

                HStack {
                    Button {
                        viewModel.showingTemplates = true
                    } label: {
                        Label("Templates", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .sheet(isPresented: $viewModel.showingTemplates) {
                        RuleTemplateSheet(viewModel: viewModel)
                    }

                    Button {
                        viewModel.editingRule = nil
                        viewModel.showingRuleEditor = true
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                            .font(.caption)
                    }
                    .sheet(isPresented: $viewModel.showingRuleEditor) {
                        PolicyRuleEditor(
                            viewModel: viewModel,
                            existingRule: viewModel.editingRule
                        )
                    }
                }
            }
        }
    }

    private func riskGroupHeader(_ risk: RiskLevel) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color(hex: risk.color))
                .frame(width: 6, height: 6)
            Text(risk.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(hex: risk.color))
        }
        .padding(.top, 4)
    }

    private func ruleRow(_ rule: PolicyRule) -> some View {
        let conflicts = viewModel.conflictsFor(rule)
        return HStack(spacing: 8) {
            // Enable toggle
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { _ in viewModel.toggleRule(rule) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)

            // Name
            Text(rule.name)
                .font(.caption)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Conflict warning
            if !conflicts.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                    .help("Conflicts with: \(conflicts.map(\.name).joined(separator: ", "))")
            }

            // Tool pattern
            Text(rule.toolPattern)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 80, alignment: .trailing)

            // Action pill
            actionPill(rule.action)

            // Context menu buttons
            Button {
                viewModel.editingRule = rule
                viewModel.showingRuleEditor = true
            } label: {
                Image(systemName: "pencil")
                    .font(.caption2)
            }
            .buttonStyle(.plain)

            Button {
                viewModel.deleteRule(rule)
            } label: {
                Image(systemName: "trash")
                    .font(.caption2)
                    .foregroundStyle(.red.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(rule.isEnabled ? Color.clear : Color.primary.opacity(0.03))
        .cornerRadius(4)
        .opacity(rule.isEnabled ? 1 : 0.5)
    }

    private func actionPill(_ action: PolicyAction) -> some View {
        Text(action.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(actionColor(action).opacity(0.15))
            .foregroundStyle(actionColor(action))
            .clipShape(Capsule())
    }

    private func actionColor(_ action: PolicyAction) -> Color {
        switch action {
        case .approve: .green
        case .deny: .red
        case .ask: .orange
        case .bundle: .blue
        case .sandbox: .purple
        }
    }

    // MARK: - Trust Patterns

    private var trustPatternsSection: some View {
        EditorSection("Trust Patterns", help: "Patterns that auto-approve after enough manual approvals.") {
            if viewModel.trustPatterns.isEmpty {
                Text("No trust patterns learned yet. Patterns form as you approve agent actions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 4) {
                    ForEach(viewModel.trustPatterns, id: \.id) { pattern in
                        trustPatternRow(pattern)
                    }
                }
            }
        }
    }

    private func trustPatternRow(_ pattern: TrustPattern) -> some View {
        HStack(spacing: 8) {
            // Tool signature
            Text(pattern.toolSignature)
                .font(.caption.monospaced())
                .lineLimit(1)

            // Agent
            Text(pattern.agent.label)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Spacer()

            // Approval progress
            HStack(spacing: 4) {
                ProgressView(value: Double(pattern.approvalCount), total: Double(pattern.autoApproveThreshold))
                    .frame(width: 40)
                Text("\(pattern.approvalCount)/\(pattern.autoApproveThreshold)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Auto-approved badge
            if pattern.isAutoApproved {
                Text("AUTO")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.green.opacity(0.15))
                    .foregroundStyle(.green)
                    .clipShape(Capsule())
            }

            // Reset/delete
            Button {
                viewModel.resetTrustPattern(pattern)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .help("Reset approval count")

            Button {
                viewModel.deleteTrustPattern(pattern)
            } label: {
                Image(systemName: "trash")
                    .font(.caption2)
                    .foregroundStyle(.red.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    // MARK: - Trust Pattern Analytics

    private var trustPatternStatsRow: some View {
        HStack {
            Text(viewModel.trustPatternSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Reset All") { viewModel.resetAllTrustPatterns() }
                .font(.caption)
            Button("Export") { exportPatterns() }
                .font(.caption)
        }
    }

    private var graduationHistorySection: some View {
        EditorSection("Recently Graduated") {
            let graduated = viewModel.graduatedPatterns.prefix(10)
            if graduated.isEmpty {
                Text("No patterns have graduated yet.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(graduated), id: \.id) { pattern in
                        HStack {
                            Text(pattern.toolSignature)
                                .font(.caption.monospaced())
                            Text(pattern.agent.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let date = pattern.graduatedAt {
                                Text(date, style: .date)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Text("AUTO")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.15))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private func exportPatterns() {
        guard let data = viewModel.exportTrustPatterns() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "trust-patterns.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url)
        }
    }

    // MARK: - Audit Log

    private var auditLogSection: some View {
        EditorSection("Audit Log") {
            VStack(alignment: .leading, spacing: 8) {
                // Filters
                HStack(spacing: 12) {
                    Picker("Agent", selection: $viewModel.auditAgentFilter) {
                        Text("All Agents").tag(AgentType?.none)
                        ForEach(AgentType.allCases, id: \.self) { a in
                            Text(a.label).tag(AgentType?.some(a))
                        }
                    }
                    .frame(width: 160)

                    Picker("Risk", selection: $viewModel.auditRiskFilter) {
                        Text("All Risks").tag(RiskLevel?.none)
                        ForEach(RiskLevel.allCases, id: \.self) { r in
                            Text(r.label).tag(RiskLevel?.some(r))
                        }
                    }
                    .frame(width: 120)

                    Spacer()
                }

                AuditLogView(entries: viewModel.filteredAuditEntries) { entry in
                    viewModel.selectedAuditEntry = entry
                    viewModel.showingAuditDetail = true
                }
            }
        }
    }
}
