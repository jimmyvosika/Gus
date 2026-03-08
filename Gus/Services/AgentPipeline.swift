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
    var whatsAppService: WhatsAppService?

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
        var prompt = """
        Analyze the following task and provide a brief investigation summary.
        Return your response as JSON with this exact format:
        {"summary": "A concise summary of what this task involves and how to approach it", "questions": ["question1", "question2"]}

        If you have no questions, return an empty questions array.
        Only include questions if you genuinely need clarification to proceed.

        Task title: \(task.title)
        Task notes: \(task.project?.name ?? "No project")
        """

        if !task.agentNotes.isEmpty {
            prompt += "\n\nUser instructions: \(task.agentNotes)"
        }
        prompt += "\n\nPreferred output format: \(task.agentOutputFormat.label)"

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

        // 1. Fetch task
        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == tid }
        )
        guard let task = try? modelContext.fetch(taskDescriptor).first else {
            logger.error("Task not found for decomposition: \(self.taskID)")
            phase = .failed
            postMessage(content: "Decomposition failed: task not found", type: .error)
            return
        }

        // 2. Gather context from investigation messages
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == tid && $0.messageTypeRaw == "summary" },
            sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
        )
        let investigationContext = (try? modelContext.fetch(msgDescriptor).first?.content) ?? ""

        // 3. Find an API key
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
            // Fallback: create a single default step
            createFallbackStep(for: task)
            return
        }

        // 4. Build decomposition prompt
        var prompt = """
        Break the following task into executable steps.
        Return a JSON array with this exact format:
        [{"title": "Step title", "instruction": "Detailed instruction for this step", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"}]

        Valid resourceWeight values: "lightweight", "moderate", "heavyweight"
        Valid executionType values: "api", "cli"

        Keep it practical — typically 2-6 steps. Each step should be independently executable.

        Task: \(task.title)
        Investigation context: \(investigationContext)
        """

        if !task.agentNotes.isEmpty {
            prompt += "\n\nUser instructions: \(task.agentNotes)"
        }
        prompt += "\n\nPreferred output format: \(task.agentOutputFormat.label)"

        // 5. Call LLM
        do {
            let result = try await APIProviderExecutor.execute(
                provider: provider,
                prompt: prompt,
                model: nil,
                apiKey: apiKey,
                outputPath: "",
                outputFormat: .plain,
                label: "decompose-\(tid.uuidString.prefix(8))"
            )

            guard result.exitCode == 0 else {
                logger.warning("Decomposition LLM call returned non-zero exit")
                createFallbackStep(for: task)
                recordTokenUsage(provider: provider, usage: result.usage, label: "decompose")
                return
            }

            // 6. Parse JSON steps
            var steps: [AgentStep] = []

            if let jsonData = result.output.data(using: .utf8),
               let jsonArray = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] {
                for (index, stepDict) in jsonArray.enumerated() {
                    let title = stepDict["title"] as? String ?? "Step \(index + 1)"
                    let instruction = stepDict["instruction"] as? String ?? ""
                    let weightRaw = stepDict["resourceWeight"] as? String ?? "lightweight"
                    let weight = ResourceWeight(rawValue: weightRaw) ?? .lightweight
                    let minutes = stepDict["estimatedMinutes"] as? Int ?? 5
                    let execType = stepDict["executionType"] as? String ?? "api"

                    let step = AgentStep(
                        taskID: taskID,
                        stepNumber: index + 1,
                        title: title,
                        instruction: instruction,
                        resourceWeight: weight,
                        estimatedMinutes: minutes,
                        executionType: execType
                    )
                    modelContext.insert(step)
                    steps.append(step)
                }
            }

            // If parsing yielded no steps, create fallback
            if steps.isEmpty {
                createFallbackStep(for: task)
            } else {
                try? modelContext.save()

                // 7. Post plan summary
                let planLines = steps.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
                let planMessage = "Plan:\n" + planLines.joined(separator: "\n")
                postMessage(content: planMessage, type: .status)
            }

            // 8. Set task progress
            task.progressRaw = TaskProgress.inProgress.rawValue
            try? modelContext.save()

            // 9. Record token usage
            recordTokenUsage(provider: provider, usage: result.usage, label: "decompose")

        } catch {
            logger.error("Decomposition LLM call failed: \(error.localizedDescription)")
            postMessage(content: "Decomposition error: \(error.localizedDescription)", type: .error)
            createFallbackStep(for: task)
            task.progressRaw = TaskProgress.inProgress.rawValue
            try? modelContext.save()
        }
    }

    private func executeSteps() async {
        logger.info("Executing steps for task \(self.taskID)")

        // 1. Fetch all AgentSteps for this task, sorted by stepNumber
        let tid = taskID
        let descriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == tid },
            sortBy: [SortDescriptor(\AgentStep.stepNumber)]
        )
        guard let steps = try? modelContext.fetch(descriptor), !steps.isEmpty else {
            logger.warning("No steps found for task \(self.taskID)")
            postMessage(content: "No execution steps found", type: .error)
            phase = .failed
            return
        }

        for step in steps {
            // a. Check if paused
            guard !isPaused else {
                postMessage(content: "Pipeline paused at step: \(step.title)", type: .status)
                return
            }

            // b. Check daily cost budget
            if costGuard.isDailyOverBudget() {
                isPaused = true
                postMessage(content: "Daily cost budget exceeded — pipeline paused", type: .status)
                return
            }

            // c. Check circuit breaker
            if circuitBreaker.isTripped && !circuitBreaker.canProbe {
                postMessage(content: "Circuit breaker tripped — skipping step: \(step.title)", type: .status)
                step.status = .skipped
                try? modelContext.save()
                continue
            }

            // Skip already-completed or failed steps
            guard step.status == .pending || step.status == .paused else { continue }

            // d. Set step to running
            step.status = .running
            step.startedAt = Date()
            try? modelContext.save()

            postMessage(content: "Running step \(step.stepNumber): \(step.title)", type: .status)

            // e. Resolve API key
            let providerOrder: [(LLMProvider, KeychainHelper.Key)] = [
                (.gemini, .geminiAPIKey),
                (.openai, .openaiAPIKey),
                (.grok, .grokAPIKey),
            ]

            var chosenProvider: LLMProvider?
            var chosenAPIKey: String?

            // If step has a specific provider, try that first
            if let stepProvider = step.provider, let keychainKey = stepProvider.apiKeychainKey {
                if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                    chosenProvider = stepProvider
                    chosenAPIKey = key
                }
            }

            // Otherwise fall through provider order
            if chosenProvider == nil {
                for (provider, keychainKey) in providerOrder {
                    if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                        chosenProvider = provider
                        chosenAPIKey = key
                        break
                    }
                }
            }

            guard let provider = chosenProvider, let apiKey = chosenAPIKey else {
                step.status = .failed
                step.errorMessage = "No API key available"
                step.completedAt = Date()
                try? modelContext.save()
                postMessage(content: "Step \(step.stepNumber) failed: no API key available", type: .error)
                continue
            }

            // f. Execute with retry logic
            var succeeded = false
            let maxRetries = step.maxAttempts

            while step.attemptCount < maxRetries {
                step.attemptCount += 1
                try? modelContext.save()

                do {
                    let result = try await APIProviderExecutor.execute(
                        provider: provider,
                        prompt: step.instruction,
                        model: step.model.isEmpty ? nil : step.model,
                        apiKey: apiKey,
                        outputPath: "",
                        outputFormat: .plain,
                        label: "step-\(step.stepNumber)-\(tid.uuidString.prefix(8))"
                    )

                    if result.exitCode == 0 {
                        // g. Success
                        step.status = .completed
                        step.completedAt = Date()
                        step.output = result.output
                        step.inputTokens = result.usage.inputTokens
                        step.outputTokens = result.usage.outputTokens
                        step.totalTokens = result.usage.totalTokens

                        let costCents = TokenCost.estimateCents(
                            provider: provider,
                            model: step.model.isEmpty ? provider.defaultModel : step.model,
                            inputTokens: result.usage.inputTokens,
                            outputTokens: result.usage.outputTokens
                        )
                        step.estimatedCostCents = costCents
                        try? modelContext.save()

                        circuitBreaker.recordSuccess()
                        costGuard.recordCost(taskID: taskID, cents: costCents)
                        recordTokenUsage(provider: provider, usage: result.usage, label: "step-\(step.stepNumber)")

                        postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status)
                        succeeded = true
                        break
                    } else {
                        // Non-zero exit but no throw — treat as failure
                        step.errorMessage = result.output
                        circuitBreaker.recordFailure()
                    }
                } catch {
                    step.errorMessage = error.localizedDescription
                    circuitBreaker.recordFailure()
                    logger.warning("Step \(step.stepNumber) attempt \(step.attemptCount) failed: \(error.localizedDescription)")
                }

                // h. Retry with exponential backoff if attempts remain
                if step.attemptCount < maxRetries {
                    let backoffSeconds = UInt64(pow(2.0, Double(step.attemptCount - 1)))
                    try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                }
            }

            if !succeeded {
                // i. Max retries exhausted
                step.status = .failed
                step.completedAt = Date()
                try? modelContext.save()

                let questionContent = "Step \(step.stepNumber) '\(step.title)' failed after \(step.attemptCount) attempts. Error: \(step.errorMessage). How should I proceed?"
                let msg = TaskMessage(taskID: taskID, content: questionContent, sender: .ai, messageType: .question)
                msg.awaitingReply = true
                modelContext.insert(msg)
                try? modelContext.save()

                questionRouter.ask(taskID: taskID, messageID: msg.id, content: questionContent)
                isPaused = true
                postMessage(content: "Pipeline paused — step \(step.stepNumber) needs human help", type: .status)
                return
            }
        }
    }

    private func deliver() async {
        logger.info("Delivering task \(self.taskID)")

        // 1. Fetch the task
        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == tid }
        )
        let task = try? modelContext.fetch(taskDescriptor).first

        // 2. Fetch all completed steps
        let completedRaw = AgentStepStatus.completed.rawValue
        let stepsDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == tid && $0.statusRaw == completedRaw },
            sortBy: [SortDescriptor(\AgentStep.stepNumber)]
        )
        let completedSteps = (try? modelContext.fetch(stepsDescriptor)) ?? []

        // 3. Collect outputs and artifact paths
        var allOutputs: [String] = []
        var allArtifacts: [String] = []
        for step in completedSteps {
            if !step.output.isEmpty {
                allOutputs.append("Step \(step.stepNumber) (\(step.title)): \(String(step.output.prefix(200)))")
            }
            allArtifacts.append(contentsOf: step.artifactPaths)
        }

        // 4. Build completion summary
        let taskTitle = task?.title ?? "Unknown task"
        let summaryParts = [
            "Task complete! \(completedSteps.count) step(s) executed.",
            "Summary:",
        ] + allOutputs

        let summaryContent = summaryParts.joined(separator: "\n")

        // 5. Post summary message with artifacts
        let msg = TaskMessage(taskID: taskID, content: summaryContent, sender: .ai, messageType: .summary)
        if !allArtifacts.isEmpty {
            msg.artifactPaths = allArtifacts
        }
        modelContext.insert(msg)
        try? modelContext.save()

        // 6. Set task to awaiting review
        task?.progressRaw = TaskProgress.awaitingReview.rawValue
        try? modelContext.save()

        // 7. Send notification via questionRouter
        let notifyContent = "Task '\(taskTitle)' is ready for review"
        let notifyMsg = TaskMessage(taskID: taskID, content: notifyContent, sender: .ai, messageType: .status)
        modelContext.insert(notifyMsg)
        try? modelContext.save()

        questionRouter.ask(taskID: taskID, messageID: notifyMsg.id, content: notifyContent)

        // 8. Send WhatsApp notification
        if let service = whatsAppService, service.isEnabled {
            let projectName = task?.project?.name ?? "Unknown"
            Task { await service.sendAgentTaskCompleted(title: taskTitle, projectName: projectName) }
        }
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
