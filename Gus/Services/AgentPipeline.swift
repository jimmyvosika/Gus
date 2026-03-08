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
    var costGuard: CostGuard = CostGuard()
    var circuitBreaker: CircuitBreaker = CircuitBreaker()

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

    // MARK: - Phases

    private func investigate() async {
        logger.info("Investigating task \(self.taskID)")

        // 1. Fetch the ProjectTask
        let tid = taskID
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == tid }
        )
        guard let task = try? modelContext.fetch(descriptor).first else {
            logger.error("Task not found: \(self.taskID)")
            phase = .failed
            postMessage(content: "Investigation failed: task not found", type: .error)
            return
        }

        // 2. Set progress to investigating
        task.progressRaw = TaskProgress.investigating.rawValue
        try? modelContext.save()

        // 3. Post initial status
        postMessage(content: "Investigating task: \(task.title)", type: .status)

        // 4. Find an API key — prefer Gemini Flash as cheapest
        let providerOrder: [(LLMProvider, KeychainHelper.Key)] = [
            (.gemini, .geminiAPIKey),
            (.openai, .openaiAPIKey),
            (.grok, .grokAPIKey),
        ]

        var chosenProvider: LLMProvider?
        var chosenAPIKey: String?
        for (provider, keychainKey) in providerOrder {
            if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                chosenProvider = provider
                chosenAPIKey = key
                break
            }
        }

        guard let provider = chosenProvider, let apiKey = chosenAPIKey else {
            postMessage(content: "No API keys configured — waiting for human setup", type: .status)
            return
        }

        // 5. Build investigation prompt
        let prompt = """
        Analyze the following task and provide a brief investigation summary.
        Return your response as JSON with this exact format:
        {"summary": "A concise summary of what this task involves and how to approach it", "questions": ["question1", "question2"]}

        If you have no questions, return an empty questions array.
        Only include questions if you genuinely need clarification to proceed.

        Task title: \(task.title)
        Task notes: \(task.project?.name ?? "No project")
        """

        // 6. Call LLM
        do {
            let result = try await APIProviderExecutor.execute(
                provider: provider,
                prompt: prompt,
                model: nil,
                apiKey: apiKey,
                outputPath: "",
                outputFormat: .plain,
                label: "investigate-\(tid.uuidString.prefix(8))"
            )

            guard result.exitCode == 0 else {
                logger.warning("Investigation LLM call returned non-zero exit: \(result.exitCode)")
                postMessage(content: "Investigation note: \(result.output)", type: .summary)
                recordTokenUsage(provider: provider, usage: result.usage, label: "investigate")
                return
            }

            // 7. Parse JSON response
            let summary: String
            let questions: [String]

            if let jsonData = result.output.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                summary = json["summary"] as? String ?? result.output
                questions = json["questions"] as? [String] ?? []
            } else {
                // JSON parsing failed — use raw output as summary
                summary = result.output
                questions = []
            }

            // 8. Post summary
            postMessage(content: summary, type: .summary)

            // 9. Handle questions
            if !questions.isEmpty {
                for question in questions {
                    let msg = TaskMessage(taskID: taskID, content: question, sender: .ai, messageType: .question)
                    msg.awaitingReply = true
                    modelContext.insert(msg)
                    try? modelContext.save()

                    questionRouter.ask(taskID: taskID, messageID: msg.id, content: question)
                }
                phase = .awaitingHuman
            }

            // 10. Record token usage
            recordTokenUsage(provider: provider, usage: result.usage, label: "investigate")

        } catch {
            logger.error("Investigation LLM call failed: \(error.localizedDescription)")
            postMessage(content: "Investigation encountered an error: \(error.localizedDescription)", type: .error)
        }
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

    private func recordTokenUsage(provider: LLMProvider, usage: APIProviderExecutor.TokenUsage, label: String) {
        let costCents = TokenCost.estimateCents(
            provider: provider,
            model: provider.defaultModel,
            inputTokens: usage.inputTokens,
            outputTokens: usage.outputTokens
        )
        let record = TokenUsageRecord(
            provider: provider,
            model: provider.defaultModel,
            inputTokens: usage.inputTokens,
            outputTokens: usage.outputTokens,
            totalTokens: usage.totalTokens,
            estimatedCostCents: costCents,
            contextLabel: "\(label)-\(taskID.uuidString.prefix(8))"
        )
        modelContext.insert(record)
        try? modelContext.save()
    }

    private func createFallbackStep(for task: ProjectTask) {
        let step = AgentStep(
            taskID: taskID,
            stepNumber: 1,
            title: "Execute task as instructed",
            instruction: task.title,
            resourceWeight: .lightweight,
            estimatedMinutes: 10,
            executionType: "api"
        )
        modelContext.insert(step)
        try? modelContext.save()
        postMessage(content: "Plan:\n1. Execute task as instructed", type: .status)
    }
}
