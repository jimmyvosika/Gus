import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

struct AutopilotAnalyticsView: View {
    @Bindable var viewModel: AutopilotViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            summaryCards
            decisionTrendChart
            HStack(alignment: .top, spacing: 16) {
                riskDistributionChart
                agentActivityChart
            }
            exportSection
        }
    }

    // MARK: - Summary Cards

    private var summaryCards: some View {
        HStack(spacing: 12) {
            MetricCard(
                title: "Today",
                value: "\(viewModel.todayMetrics?.totalDecisions ?? viewModel.policyEngine.decisionsToday)",
                subtitle: "decisions"
            )
            MetricCard(
                title: "Approval Rate",
                value: String(format: "%.0f%%", viewModel.weekApprovalRate),
                subtitle: "this week"
            )
            MetricCard(
                title: "Avg Risk",
                value: avgRiskLabel,
                subtitle: "last 30 days"
            )
            MetricCard(
                title: "Top Agent",
                value: topAgent,
                subtitle: "most active"
            )
        }
    }

    private var avgRiskLabel: String {
        let avg = viewModel.policyMetrics.isEmpty ? 0 :
            viewModel.policyMetrics.map(\.avgRiskScore).reduce(0, +) / Double(viewModel.policyMetrics.count)
        switch avg {
        case ..<0.5: return "Low"
        case ..<1.5: return "Med"
        case ..<2.5: return "High"
        default: return "Crit"
        }
    }

    private var topAgent: String {
        var counts: [String: Int] = [:]
        for m in viewModel.policyMetrics {
            for (agent, count) in m.byAgent { counts[agent, default: 0] += count }
        }
        let top = counts.max(by: { $0.value < $1.value })
        return (AgentType(rawValue: top?.key ?? "")?.label ?? "None").components(separatedBy: " ").first ?? "None"
    }

    // MARK: - Decision Trend

    private var decisionTrendChart: some View {
        EditorSection("Decision Trend (30 days)") {
            Chart {
                ForEach(viewModel.policyMetrics, id: \.id) { m in
                    LineMark(x: .value("Date", m.date), y: .value("Count", m.totalApproved))
                        .foregroundStyle(.green)
                    LineMark(x: .value("Date", m.date), y: .value("Count", m.totalDenied))
                        .foregroundStyle(.red)
                    LineMark(x: .value("Date", m.date), y: .value("Count", m.totalAsked))
                        .foregroundStyle(.orange)
                }
            }
            .chartForegroundStyleScale(["Approved": .green, "Denied": .red, "Asked": .orange])
            .frame(height: 180)
        }
    }

    // MARK: - Risk Distribution

    private var riskDistributionChart: some View {
        EditorSection("Risk Distribution") {
            let dist = aggregateRisk
            if dist.isEmpty {
                Text("No data yet").font(.caption).foregroundStyle(.secondary)
                    .frame(height: 160)
            } else {
                Chart(dist, id: \.0) { item in
                    SectorMark(angle: .value("Count", item.1))
                        .foregroundStyle(Color(hex: (RiskLevel(rawValue: item.0) ?? .medium).color))
                }
                .frame(height: 160)
            }
        }
    }

    private var aggregateRisk: [(String, Int)] {
        var combined: [String: Int] = [:]
        for m in viewModel.policyMetrics {
            for (k, v) in m.byRisk { combined[k, default: 0] += v }
        }
        return RiskLevel.allCases.compactMap { level in
            let count = combined[level.rawValue] ?? 0
            return count > 0 ? (level.rawValue, count) : nil
        }
    }

    // MARK: - Agent Activity

    private var agentActivityChart: some View {
        EditorSection("Agent Activity") {
            let activity = aggregateAgents
            if activity.isEmpty {
                Text("No data yet").font(.caption).foregroundStyle(.secondary)
                    .frame(height: 160)
            } else {
                Chart(activity, id: \.0) { item in
                    BarMark(x: .value("Count", item.1), y: .value("Agent", item.0))
                        .foregroundStyle(.blue)
                }
                .frame(height: 160)
            }
        }
    }

    private var aggregateAgents: [(String, Int)] {
        var combined: [String: Int] = [:]
        for m in viewModel.policyMetrics {
            for (k, v) in m.byAgent { combined[k, default: 0] += v }
        }
        return combined.map { (AgentType(rawValue: $0.key)?.label ?? $0.key, $0.value) }
            .sorted { $0.1 > $1.1 }
    }

    // MARK: - Export

    private var exportSection: some View {
        HStack {
            Spacer()
            Button("Export Audit CSV") {
                exportCSV()
            }
            .font(.caption)
        }
    }

    private func exportCSV() {
        let header = "timestamp,agent,tool,risk,decision,arguments\n"
        let rows = viewModel.auditEntries.map { e in
            "\(e.timestamp.ISO8601Format()),\(e.agentRaw),\(e.tool),\(e.riskLevelRaw),\(e.decisionRaw),\"\(e.argumentsSummary.replacingOccurrences(of: "\"", with: "\"\""))\""
        }.joined(separator: "\n")

        let csv = header + rows
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "autopilot-audit-\(Date().ISO8601Format().prefix(10)).csv"
        if panel.runModal() == .OK, let url = panel.url {
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - MetricCard

private struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(8)
    }
}
