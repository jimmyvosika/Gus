import SwiftUI
import SwiftData

struct CostSummaryWidget: View {
    var costTrendingService: CostTrendingService?

    var body: some View {
        if let svc = costTrendingService, svc.todaySpendCents > 0 || svc.weekSpendCents > 0 {
            HStack {
                Image(systemName: "dollarsign.circle")
                    .foregroundStyle(.green)
                Text("Today: \(formatCents(svc.todaySpendCents))")
                    .font(.caption)
                Text("|")
                    .foregroundStyle(.tertiary)
                Text("This week: \(formatCents(svc.weekSpendCents))")
                    .font(.caption)
                if svc.projectedWeeklyCents > 0 {
                    Text("(proj. \(formatCents(svc.projectedWeeklyCents)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.3))
            .cornerRadius(8)
        }
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}
