import SwiftUI

struct AuditLogView: View {
    let entries: [PolicyAuditEntry]
    var onSelect: ((PolicyAuditEntry) -> Void)? = nil

    var body: some View {
        if entries.isEmpty {
            Text("No audit entries yet.")
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        } else {
            VStack(spacing: 2) {
                ForEach(entries, id: \.id) { entry in
                    Button {
                        onSelect?(entry)
                    } label: {
                        auditRow(entry)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func auditRow(_ entry: PolicyAuditEntry) -> some View {
        HStack(spacing: 8) {
            // Agent icon
            Image(systemName: agentIcon(entry.agent))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            // Tool name
            Text(entry.tool)
                .font(.caption.weight(.semibold).monospaced())
                .lineLimit(1)
                .frame(width: 60, alignment: .leading)

            // Arguments summary
            Text(entry.argumentsSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Risk pill
            Text(entry.riskLevel.label)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(hex: entry.riskLevel.color).opacity(0.15))
                .foregroundStyle(Color(hex: entry.riskLevel.color))
                .clipShape(Capsule())

            // Decision icon
            Image(systemName: entry.decision.icon)
                .font(.caption)
                .foregroundStyle(decisionColor(entry.decision))
                .frame(width: 16)

            // Relative timestamp
            Text(relativeTime(entry.timestamp))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.02))
        .cornerRadius(4)
    }

    private func agentIcon(_ agent: AgentType) -> String {
        switch agent {
        case .claudeCode: "terminal"
        case .desktopCommander: "desktopcomputer"
        case .codex: "doc.text"
        case .custom: "gearshape"
        case .any: "circle"
        }
    }

    private func decisionColor(_ decision: AuditDecision) -> Color {
        switch decision {
        case .approved: .green
        case .denied: .red
        case .asked: .orange
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }
}
