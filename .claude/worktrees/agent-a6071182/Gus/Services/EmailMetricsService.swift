import Foundation
import SwiftData
import os

/// Computes and stores daily email metrics for analytics.
struct EmailMetricsService: Sendable {
    private static let logger = Logger(subsystem: "com.gus", category: "EmailMetricsService")

    /// Compute metrics for a given date and account.
    @MainActor
    static func computeDailyMetrics(for date: Date, accountID: UUID, modelContext: ModelContext) {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: date)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)!

        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.accountID == accountID &&
                $0.receivedAt >= startOfDay &&
                $0.receivedAt < endOfDay
            }
        )
        let messages = (try? modelContext.fetch(descriptor)) ?? []
        guard !messages.isEmpty else { return }

        // Find or create metrics entry
        let metricsDescriptor = FetchDescriptor<EmailMetrics>(
            predicate: #Predicate {
                $0.accountID == accountID &&
                $0.date >= startOfDay &&
                $0.date < endOfDay
            }
        )
        let existing = try? modelContext.fetch(metricsDescriptor)
        let metrics = existing?.first ?? EmailMetrics(date: startOfDay, accountID: accountID)
        if existing?.first == nil {
            modelContext.insert(metrics)
        }

        metrics.totalReceived = messages.count
        metrics.totalRead = messages.filter(\.isRead).count
        metrics.totalArchived = messages.filter(\.isArchived).count
        metrics.totalSpam = messages.filter(\.isSpam).count

        // Type distribution
        var typeCounts: [String: Int] = [:]
        for msg in messages {
            let typeKey = msg.emailTypeRaw.isEmpty ? "unknown" : msg.emailTypeRaw
            typeCounts[typeKey, default: 0] += 1
        }
        metrics.byType = typeCounts

        try? modelContext.save()
        logger.info("Computed metrics for \(startOfDay): \(messages.count) messages")
    }

    /// Fetch metrics in a date range.
    static func metrics(from startDate: Date, to endDate: Date, accountID: UUID?, modelContext: ModelContext) -> [EmailMetrics] {
        let predicate: Predicate<EmailMetrics>
        if let accountID = accountID {
            predicate = #Predicate {
                $0.date >= startDate && $0.date <= endDate && $0.accountID == accountID
            }
        } else {
            predicate = #Predicate {
                $0.date >= startDate && $0.date <= endDate
            }
        }
        let descriptor = FetchDescriptor<EmailMetrics>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.date)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Get volume trend (total received per day) for last N days.
    static func volumeTrend(days: Int, accountID: UUID?, modelContext: ModelContext) -> [(date: Date, count: Int)] {
        let calendar = Calendar.current
        let endDate = calendar.startOfDay(for: Date())
        let startDate = calendar.date(byAdding: .day, value: -days, to: endDate)!

        let allMetrics = metrics(from: startDate, to: endDate, accountID: accountID, modelContext: modelContext)

        return allMetrics.map { (date: $0.date, count: $0.totalReceived) }
    }

    /// Get aggregated type distribution across all metrics in range.
    static func typeDistribution(from startDate: Date, to endDate: Date, accountID: UUID?, modelContext: ModelContext) -> [String: Int] {
        let allMetrics = metrics(from: startDate, to: endDate, accountID: accountID, modelContext: modelContext)
        var combined: [String: Int] = [:]
        for m in allMetrics {
            for (key, value) in m.byType {
                combined[key, default: 0] += value
            }
        }
        return combined
    }
}
