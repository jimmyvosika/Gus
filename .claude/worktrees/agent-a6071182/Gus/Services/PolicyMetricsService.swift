import Foundation
import SwiftData

struct PolicyMetricsService {

    /// Compute daily metrics from audit entries for a given date.
    static func computeDailyMetrics(for date: Date, modelContext: ModelContext) -> PolicyMetrics {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!

        let descriptor = FetchDescriptor<PolicyAuditEntry>(
            predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end }
        )
        let entries = (try? modelContext.fetch(descriptor)) ?? []

        let metrics = PolicyMetrics()
        metrics.date = start

        var riskCounts: [String: Int] = [:]
        var agentCounts: [String: Int] = [:]
        var riskSum = 0.0

        for entry in entries {
            switch entry.decision {
            case .approved: metrics.totalApproved += 1
            case .denied: metrics.totalDenied += 1
            case .asked: metrics.totalAsked += 1
            }

            riskCounts[entry.riskLevelRaw, default: 0] += 1
            agentCounts[entry.agentRaw, default: 0] += 1
            riskSum += Double(entry.riskLevel.sortOrder)
        }

        metrics.byRisk = riskCounts
        metrics.byAgent = agentCounts
        metrics.avgRiskScore = entries.isEmpty ? 0 : riskSum / Double(entries.count)

        return metrics
    }

    /// Fetch metrics for a date range.
    static func metrics(from start: Date, to end: Date, modelContext: ModelContext) -> [PolicyMetrics] {
        let descriptor = FetchDescriptor<PolicyMetrics>(
            predicate: #Predicate { $0.date >= start && $0.date <= end },
            sortBy: [SortDescriptor(\PolicyMetrics.date)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Decision trend: total approved/denied/asked per day for the last N days.
    static func decisionTrend(days: Int, modelContext: ModelContext) -> [PolicyMetrics] {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -days, to: end)!
        return metrics(from: start, to: end, modelContext: modelContext)
    }

    /// Risk distribution across all entries in a date range.
    static func riskDistribution(from start: Date, to end: Date, modelContext: ModelContext) -> [String: Int] {
        let allMetrics = metrics(from: start, to: end, modelContext: modelContext)
        var combined: [String: Int] = [:]
        for m in allMetrics {
            for (key, val) in m.byRisk {
                combined[key, default: 0] += val
            }
        }
        return combined
    }

    /// Agent activity across all entries in a date range.
    static func agentActivity(from start: Date, to end: Date, modelContext: ModelContext) -> [String: Int] {
        let allMetrics = metrics(from: start, to: end, modelContext: modelContext)
        var combined: [String: Int] = [:]
        for m in allMetrics {
            for (key, val) in m.byAgent {
                combined[key, default: 0] += val
            }
        }
        return combined
    }
}
