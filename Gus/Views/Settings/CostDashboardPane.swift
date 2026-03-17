import SwiftUI
import SwiftData
import Charts

struct CostDashboardPane: View {
    @Environment(\.modelContext) private var modelContext
    @State private var service: CostTrendingService?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    StatCard(title: "Today", actual: service?.todaySpendCents ?? 0, projected: nil)
                    StatCard(title: "This Week", actual: service?.weekSpendCents ?? 0, projected: service?.projectedWeeklyCents)
                    StatCard(title: "This Month", actual: service?.monthSpendCents ?? 0, projected: service?.projectedMonthlyCents)
                }

                HStack(alignment: .top, spacing: 12) {
                    if let agents = service?.perAgentBreakdown, !agents.isEmpty {
                        GroupBox("Per-Agent") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(agents) { entry in
                                    HStack {
                                        Text(entry.agentName)
                                            .font(.caption.weight(.medium))
                                        Spacer()
                                        Text("\(entry.taskCount) tasks")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text(formatCents(entry.totalCostCents))
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 60, alignment: .trailing)
                                    }
                                }
                            }
                            .padding(4)
                        }
                    }

                    if let models = service?.perModelBreakdown, !models.isEmpty {
                        GroupBox("Per-Model") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(models) { entry in
                                    HStack {
                                        Text("\(entry.provider):\(entry.model)")
                                            .font(.caption.monospaced())
                                        Spacer()
                                        Text("\(entry.totalTokens) tokens")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(formatCents(entry.totalCostCents))
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 60, alignment: .trailing)
                                    }
                                }
                            }
                            .padding(4)
                        }
                    }
                }

                if let history = service?.dailyHistory, !history.isEmpty {
                    GroupBox("Last 30 Days") {
                        let avgCost = Double(history.reduce(0) { $0 + $1.costCents }) / Double(max(1, history.count)) / 100.0
                        Chart {
                            ForEach(history) { entry in
                                LineMark(
                                    x: .value("Date", entry.dateString),
                                    y: .value("Cost", Double(entry.costCents) / 100.0)
                                )
                                .foregroundStyle(.blue)
                                .interpolationMethod(.catmullRom)
                            }
                            RuleMark(y: .value("Average", avgCost))
                                .foregroundStyle(.orange.opacity(0.6))
                                .lineStyle(StrokeStyle(dash: [5, 3]))
                                .annotation(position: .top, alignment: .trailing) {
                                    Text("avg \(String(format: "$%.2f", avgCost))")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                        }
                        .chartYAxisLabel("Cost ($)")
                        .frame(height: 200)
                        .padding(4)
                    }
                }
            }
            .padding()
        }
        .onAppear {
            if service == nil {
                service = CostTrendingService(modelContext: modelContext)
            }
            service?.refresh()
        }
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}

private struct StatCard: View {
    let title: String
    let actual: Int
    let projected: Int?

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(String(format: "$%.2f", Double(actual) / 100.0))
                .font(.title2.weight(.semibold))
            if let proj = projected {
                Text("proj. \(String(format: "$%.2f", Double(proj) / 100.0))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(.quaternary.opacity(0.5))
        .cornerRadius(8)
    }
}
