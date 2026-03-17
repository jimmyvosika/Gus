import Foundation
import SwiftData
import os

struct BudgetAlert: Sendable {
    let taskID: UUID
    let taskTitle: String
    let estimatedTokens: Int
    let actualTokens: Int
    let utilizationPercent: Double
    let threshold: Int
    let timestamp: Date
}

@Observable
final class TokenBudgetMonitor: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "TokenBudgetMonitor")

    var warningThresholds: [Int] {
        get { (UserDefaults.standard.array(forKey: "tokenBudget.warningThresholds") as? [Int]) ?? [80, 100, 150] }
        set { UserDefaults.standard.set(newValue, forKey: "tokenBudget.warningThresholds") }
    }

    var pauseThreshold: Int {
        get { UserDefaults.standard.integer(forKey: "tokenBudget.pauseThreshold").nonZero ?? 200 }
        set { UserDefaults.standard.set(newValue, forKey: "tokenBudget.pauseThreshold") }
    }

    var absoluteCeilingTokens: Int {
        get { UserDefaults.standard.integer(forKey: "tokenBudget.absoluteCeiling").nonZero ?? 2_000_000 }
        set { UserDefaults.standard.set(newValue, forKey: "tokenBudget.absoluteCeiling") }
    }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func actualTokens(for taskID: UUID) -> Int {
        let desc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate<TokenUsageRecord> { $0.taskID == taskID }
        )
        guard let records = try? modelContext.fetch(desc) else { return 0 }
        return records.reduce(0) { $0 + $1.totalTokens }
    }

    func utilizationPercent(for taskID: UUID, estimatedTokens: Int) -> Double {
        guard estimatedTokens > 0 else { return 0 }
        let actual = actualTokens(for: taskID)
        return Double(actual) / Double(estimatedTokens) * 100.0
    }

    func shouldWarn(for taskID: UUID, estimatedTokens: Int, taskTitle: String) -> BudgetAlert? {
        guard estimatedTokens > 0 else { return nil }
        let util = utilizationPercent(for: taskID, estimatedTokens: estimatedTokens)
        let actual = actualTokens(for: taskID)

        let firedDesc = FetchDescriptor<BudgetAlertRecord>(
            predicate: #Predicate<BudgetAlertRecord> { $0.taskID == taskID }
        )
        let firedThresholds = Set((try? modelContext.fetch(firedDesc))?.map(\.threshold) ?? [])

        for threshold in warningThresholds.sorted() {
            guard util >= Double(threshold), !firedThresholds.contains(threshold) else { continue }

            let alertRecord = BudgetAlertRecord(taskID: taskID, threshold: threshold)
            modelContext.insert(alertRecord)
            try? modelContext.save()

            return BudgetAlert(
                taskID: taskID,
                taskTitle: taskTitle,
                estimatedTokens: estimatedTokens,
                actualTokens: actual,
                utilizationPercent: util,
                threshold: threshold,
                timestamp: Date()
            )
        }

        return nil
    }

    func shouldPause(for taskID: UUID, estimatedTokens: Int) -> Bool {
        let actual = actualTokens(for: taskID)

        if actual >= absoluteCeilingTokens {
            logger.warning("Task \(taskID) hit absolute ceiling: \(actual) >= \(self.absoluteCeilingTokens)")
            return true
        }

        if estimatedTokens > 0 {
            let util = Double(actual) / Double(estimatedTokens) * 100.0
            if util >= Double(pauseThreshold) {
                logger.warning("Task \(taskID) hit pause threshold: \(util)% >= \(self.pauseThreshold)%")
                return true
            }
        }

        return false
    }
}

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
