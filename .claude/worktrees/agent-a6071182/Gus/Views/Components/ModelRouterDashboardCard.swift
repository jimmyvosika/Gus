import SwiftUI
import SwiftData

struct ModelRouterDashboardCard: View {
    let healthTracker: ProviderHealthTracker
    let modelContext: ModelContext

    @State private var healthStates: [LLMProvider: ProviderHealthTracker.HealthState] = [:]
    @State private var todaysCost: Double = 0
    @State private var todaysCallCount: Int = 0
    @State private var todaysRetryRate: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(.blue)
                Text("Model Router")
                    .font(.caption.weight(.semibold))
                Spacer()
            }

            // Provider health dots
            HStack(spacing: 6) {
                ForEach(Array(healthStates.keys.sorted(by: { $0.rawValue < $1.rawValue })), id: \.rawValue) { provider in
                    HStack(spacing: 3) {
                        Circle()
                            .fill(colorForState(healthStates[provider] ?? .healthy))
                            .frame(width: 8, height: 8)
                        Text(provider.rawValue)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Today's stats
            HStack(spacing: 12) {
                statItem(label: "Calls", value: "\(todaysCallCount)")
                statItem(label: "Cost", value: String(format: "$%.2f", todaysCost))
                if todaysRetryRate > 0 {
                    statItem(label: "Retries", value: String(format: "%.0f%%", todaysRetryRate * 100))
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.blue.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.blue.opacity(0.15), lineWidth: 1)
        )
        .task {
            refreshStats()
        }
    }

    private func statItem(label: String, value: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
            Text(label)
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
        }
    }

    private func colorForState(_ state: ProviderHealthTracker.HealthState) -> Color {
        switch state {
        case .healthy: .green
        case .degraded: .yellow
        case .dead: .red
        }
    }

    private func refreshStats() {
        healthStates = healthTracker.allHealthStates()

        // Query today's TokenUsageRecords — use in-memory filter to avoid #Predicate crash
        let descriptor = FetchDescriptor<TokenUsageRecord>()
        if let records = try? modelContext.fetch(descriptor) {
            let startOfDay = Calendar.current.startOfDay(for: Date())
            let todayRecords = records.filter { $0.createdAt >= startOfDay }
            todaysCallCount = todayRecords.count
            todaysCost = todayRecords.reduce(0.0) { $0 + $1.estimatedCostDollars }
            let retried = todayRecords.filter(\.didRetry).count
            todaysRetryRate = todayRecords.isEmpty ? 0 : Double(retried) / Double(todayRecords.count)
        }
    }
}
