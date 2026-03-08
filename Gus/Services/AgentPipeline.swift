import Foundation
import SwiftData
import os

@Observable
final class AgentPipeline: @unchecked Sendable {
    let taskID: UUID
    private let modelContext: ModelContext
    private let questionRouter: QuestionRouter
    private let logger = Logger(subsystem: "com.gus", category: "AgentPipeline")

    private(set) var phase: Phase = .investigating
    var isPaused: Bool = false

    // MARK: - Types

    enum Phase: String, Sendable {
        case investigating
        case decomposing
        case executing
        case delivering
        case completed
        case paused
        case failed
        case awaitingHuman = "awaiting_human"
    }

    // MARK: - Circuit Breaker

    class CircuitBreaker: @unchecked Sendable {
        let maxFailures: Int
        let windowSize: Int
        let cooldownSeconds: Int
        private var results: [Bool] = []
        private(set) var trippedAt: Date?

        init(maxFailures: Int = 5, windowSize: Int = 10, cooldownSeconds: Int = 900) {
            self.maxFailures = maxFailures
            self.windowSize = windowSize
            self.cooldownSeconds = cooldownSeconds
        }

        func recordSuccess() { results.append(true); trimWindow() }
        func recordFailure() { results.append(false); trimWindow(); checkTrip() }

        var isTripped: Bool {
            let failures = results.suffix(windowSize).filter { !$0 }.count
            return failures > windowSize / 2
        }

        var canProbe: Bool {
            guard let tripped = trippedAt else { return true }
            return Date().timeIntervalSince(tripped) >= Double(cooldownSeconds)
        }

        private func trimWindow() {
            if results.count > windowSize { results.removeFirst(results.count - windowSize) }
        }

        private func checkTrip() {
            if isTripped && trippedAt == nil { trippedAt = Date() }
            if !isTripped { trippedAt = nil }
        }
    }

    // MARK: - Cost Guard

    class CostGuard: @unchecked Sendable {
        let maxCentsPerTask: Int
        let maxDailyCents: Int
        var taskCosts: [UUID: Int] = [:]
        var dailyCosts: Int = 0
        var dailyResetDate: Date = Date()

        init(maxCentsPerTask: Int = 500, maxDailyCents: Int = 5000) {
            self.maxCentsPerTask = maxCentsPerTask
            self.maxDailyCents = maxDailyCents
        }

        func recordCost(taskID: UUID, cents: Int) {
            resetDailyIfNeeded()
            taskCosts[taskID, default: 0] += cents
            dailyCosts += cents
        }

        func isTaskOverBudget(taskID: UUID, maxCents: Int) -> Bool {
            (taskCosts[taskID] ?? 0) >= maxCents
        }

        func isDailyOverBudget() -> Bool {
            resetDailyIfNeeded()
            return dailyCosts >= maxDailyCents
        }

        private func resetDailyIfNeeded() {
            if !Calendar.current.isDateInToday(dailyResetDate) {
                dailyCosts = 0
                dailyResetDate = Date()
            }
        }
    }

    // MARK: - Init

    init(taskID: UUID, modelContext: ModelContext, questionRouter: QuestionRouter) {
        self.taskID = taskID
        self.modelContext = modelContext
        self.questionRouter = questionRouter
    }

    // MARK: - Run

    func run() async {
        phase = .investigating
        await investigate()
        guard !isPaused && phase != .failed && phase != .awaitingHuman else { return }

        phase = .decomposing
        await decompose()
        guard !isPaused && phase != .failed else { return }

        phase = .executing
        await executeSteps()
        guard !isPaused && phase != .failed else { return }

        phase = .delivering
        await deliver()
        phase = .completed
    }

    // MARK: - Phases (stubs — full implementation in Tasks 12-15)

    private func investigate() async {
        logger.info("Investigating task \(self.taskID)")
    }

    private func decompose() async {
        logger.info("Decomposing task \(self.taskID)")
    }

    private func executeSteps() async {
        logger.info("Executing steps for task \(self.taskID)")
    }

    private func deliver() async {
        logger.info("Delivering task \(self.taskID)")
    }

    // MARK: - Helpers

    func postMessage(content: String, type: TaskMessageType = .text) {
        let msg = TaskMessage(taskID: taskID, content: content, sender: .ai, messageType: type)
        modelContext.insert(msg)
        try? modelContext.save()
    }
}
