import Foundation
import SwiftData
import os

struct AgentCostEntry: Identifiable, Sendable {
    var id: String { agentName }
    let agentName: String
    let taskCount: Int
    let totalCostCents: Int
    let avgCostPerTaskCents: Int
}

struct ModelCostEntry: Identifiable, Sendable {
    var id: String { "\(provider):\(model)" }
    let provider: String
    let model: String
    let totalTokens: Int
    let totalCostCents: Int
}

struct DailyCostEntry: Identifiable, Sendable {
    var id: String { dateString }
    let dateString: String
    let costCents: Int
}

@Observable
final class CostTrendingService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "CostTrendingService")

    var todaySpendCents: Int = 0
    var weekSpendCents: Int = 0
    var monthSpendCents: Int = 0
    var projectedWeeklyCents: Int = 0
    var projectedMonthlyCents: Int = 0

    var perAgentBreakdown: [AgentCostEntry] = []
    var perModelBreakdown: [ModelCostEntry] = []
    var dailyHistory: [DailyCostEntry] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func refresh() {
        let calendar = Calendar.current
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)
        let startOfWeek = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
        let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now

        let desc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate<TokenUsageRecord> { $0.createdAt >= startOfMonth },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        let records = (try? modelContext.fetch(desc)) ?? []

        todaySpendCents = records.filter { $0.createdAt >= startOfDay }.reduce(0) { $0 + $1.estimatedCostCents }
        weekSpendCents = records.filter { $0.createdAt >= startOfWeek }.reduce(0) { $0 + $1.estimatedCostCents }
        monthSpendCents = records.reduce(0) { $0 + $1.estimatedCostCents }

        let daysElapsedWeek = max(1, calendar.dateComponents([.day], from: startOfWeek, to: now).day ?? 1)
        let daysElapsedMonth = max(1, calendar.dateComponents([.day], from: startOfMonth, to: now).day ?? 1)
        let daysInMonth = calendar.range(of: .day, in: .month, for: now)?.count ?? 30

        projectedWeeklyCents = weekSpendCents > 0 ? weekSpendCents * 7 / daysElapsedWeek : 0
        projectedMonthlyCents = monthSpendCents > 0 ? monthSpendCents * daysInMonth / daysElapsedMonth : 0

        // Per-agent breakdown
        var agentMap: [String: (tasks: Set<UUID>, cost: Int)] = [:]
        for r in records {
            let agentName = r.contextLabel.isEmpty ? "Unknown" : r.contextLabel
            var existing = agentMap[agentName] ?? (tasks: Set<UUID>(), cost: 0)
            if let taskID = r.taskID { existing.tasks.insert(taskID) }
            existing.cost += r.estimatedCostCents
            agentMap[agentName] = existing
        }
        perAgentBreakdown = agentMap.map { name, value in
            let taskCount = max(1, value.tasks.count)
            return AgentCostEntry(
                agentName: name,
                taskCount: taskCount,
                totalCostCents: value.cost,
                avgCostPerTaskCents: value.cost / taskCount
            )
        }.sorted { $0.totalCostCents > $1.totalCostCents }

        // Per-model breakdown
        var modelMap: [String: (tokens: Int, cost: Int)] = [:]
        for r in records {
            let key = "\(r.providerRaw):\(r.model)"
            let existing = modelMap[key] ?? (tokens: 0, cost: 0)
            modelMap[key] = (tokens: existing.tokens + r.totalTokens, cost: existing.cost + r.estimatedCostCents)
        }
        perModelBreakdown = modelMap.map { key, value in
            let parts = key.split(separator: ":", maxSplits: 1)
            return ModelCostEntry(
                provider: String(parts.first ?? ""),
                model: String(parts.last ?? ""),
                totalTokens: value.tokens,
                totalCostCents: value.cost
            )
        }.sorted { $0.totalCostCents > $1.totalCostCents }

        // Daily history (last 30 days)
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let allDesc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate<TokenUsageRecord> { $0.createdAt >= thirtyDaysAgo }
        )
        let allRecords = (try? modelContext.fetch(allDesc)) ?? []

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"

        var dailyMap: [String: Int] = [:]
        for r in allRecords {
            let key = dateFormatter.string(from: r.createdAt)
            dailyMap[key, default: 0] += r.estimatedCostCents
        }
        dailyHistory = dailyMap.map { DailyCostEntry(dateString: $0.key, costCents: $0.value) }
            .sorted { $0.dateString < $1.dateString }

        logger.info("Cost trending refreshed: today=$\(Double(self.todaySpendCents)/100.0, format: .fixed(precision: 2)), week=$\(Double(self.weekSpendCents)/100.0, format: .fixed(precision: 2))")
    }
}
