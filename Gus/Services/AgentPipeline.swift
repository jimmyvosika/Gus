import Foundation
import SwiftData
import os

@Observable
final class AgentPipeline: @unchecked Sendable {
    let taskID: UUID
    private let modelContext: ModelContext
    private let questionRouter: QuestionRouter
    private let logger = Logger(subsystem: "com.gus", category: "AgentPipeline")

    private(set) var phase: Phase = .intelligence {
        didSet {
            guard oldValue != phase, phase == .failed else { return }
            observer?.pipelineDidChangePhase(.failed, taskID: taskID)
        }
    }
    var isPaused: Bool = false
    var costGuard: CostGuard = CostGuard()
    var circuitBreaker: CircuitBreaker = CircuitBreaker()
    var whatsAppService: WhatsAppService?
    /// Blast radius guard for pre-execution safety scoring
    var blastRadiusGuard: BlastRadiusGuard?
    /// Token budget monitor for estimate-based budget tracking
    var tokenBudgetMonitor: TokenBudgetMonitor?
    /// Budget enforcement for per-personality monthly budget caps
    var budgetEnforcementService: BudgetEnforcementService?
    /// Event-sourced audit ledger for recording pipeline events
    var auditLedger: AuditLedgerService?
    /// Credential vault — allows pipeline steps to retrieve stored credentials for automation tasks.
    var credentialVault: CredentialVault?
    /// Smart model router — classifies steps and assigns best provider/model.
    var modelRouter: ModelRouter?
    /// Fallback chain executor — if nil, uses legacy manual fallback loops.
    var fallbackExecutor: FallbackChainExecutor?
    /// Optional step verifier — runs structural + content checks after step completion.
    var stepVerifier: StepVerifier?
    /// Optional observer for verbose logging.
    weak var observer: PipelineObserver?
    /// Optional project intelligence service — enriches task context with codebase intel.
    var intelService: ProjectIntelService?
    /// Optional intake engine — when set, the pipeline supports the `.intake` phase.
    var intakeEngine: IntakeEngine?
    /// Optional cognitive engine — when set, investigation/decomposition use the cognitive layer.
    var cognitiveEngine: CognitiveEngine?
    /// Optional policy engine — when set, evaluates commands before execution.
    var policyEngine: PolicyEngine?
    /// Lightweight metrics for runtime policy decisions (v1.6 M3C).
    private(set) var policyMetrics = PolicyRuntimeMetrics()
    /// Skip the intake phase (for overnight/scheduled tasks that already have a TaskSpec).
    var skipIntake: Bool = false
    /// Optional personality — when set, the personality's system prompt is injected into all LLM calls.
    var activePersonality: AgentPersonality?
    /// Personality registry — enables per-step personality assignment from the full team.
    var personalityRegistry: PersonalityRegistry?
    /// Calibration engine — maps personalities to their best-performing models.
    var calibrationEngine: PersonalityCalibrationEngine?
    /// Project context index — provides targeted code retrieval for step context enrichment.
    var contextIndex: ProjectContextIndex?
    /// MCP tool provider — enables agent steps to discover and invoke MCP tools.
    var toolProvider: MCPToolProvider?
    /// Optional SwiftData context for querying AgentRole models.
    var roleModelContext: ModelContext?
    /// Role recruitment service — staffs tasks with best-fit roles per phase.
    var roleRecruitmentService: RoleRecruitmentService?
    /// Calibrated model selector — recommends best local model per role when calibration data exists.
    var calibratedModelSelector: CalibratedModelSelector?
    /// Optional outcome tracker — when set, verification failures record inferred negative outcomes (Phase D learning).
    var outcomeTracker: OutcomeTracker?
    /// Parent task ID — set when this pipeline is running a subtask.
    var parentTaskID: UUID? = nil
    /// Set to true by decompose() when parallel subtasks are created instead of steps.
    private(set) var didSpawnSubtasks: Bool = false

    // MARK: - Types

    enum Phase: String, Sendable {
        case recruitment    // NEW — role staffing
        case intake
        case intelligence   // was: investigating
        case plan           // was: decomposing
        case implement      // was: executing
        case verify         // was: delivering (review subset)
        case handoff        // was: delivering (communication subset)
        case completed
        case paused
        case failed
        case awaitingHuman = "awaiting_human"
        case waitingOnSubtasks  // parent waiting for child subtasks to complete
    }

    // MARK: - Policy Runtime Metrics (v1.6 M3C)

    /// Lightweight metrics for runtime command policy decisions.
    struct PolicyRuntimeMetrics: Sendable {
        var approvals: Int = 0
        var denials: Int = 0
        var asks: Int = 0
        var failures: Int = 0  // Policy evaluation failures / fallback events
        
        var total: Int { approvals + denials + asks + failures }
    }

    // MARK: - Memory Constants

    /// Max chars to store in step.output (SwiftData). Full content remains in artifact files on disk.
    private static let maxStepOutputChars = 4000
    /// Max chars for a single chat message
    private static let maxMessageChars = 3000

    /// Prompt addition for AI-detected waiting states (suggest-and-confirm).
    private static let waitingDetectionPrompt = """

    If you determine this task cannot proceed because it requires input, approval, \
    or action from someone else, or must wait until a future date, include in your \
    response: [WAITING: type=human|external|schedule, name="the person or date", reason="why we're blocked"]
    """

    /// Truncate text with a marker if over limit.
    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n\n[… truncated — \(text.count - limit) chars omitted]"
    }

    // MARK: - Circuit Breaker

    class CircuitBreaker: @unchecked Sendable {
        let maxFailures: Int
        let windowSize: Int
        let cooldownSeconds: Int
        private var results: [Bool] = []
        private(set) var trippedAt: Date?
        private var tripped = false

        init(maxFailures: Int = 5, windowSize: Int = 10, cooldownSeconds: Int = 900) {
            self.maxFailures = maxFailures
            self.windowSize = windowSize
            self.cooldownSeconds = cooldownSeconds
        }

        func recordSuccess() { results.append(true); trimWindow() }
        func recordFailure(highRisk: Bool = false) {
            results.append(false)
            trimWindow()
            if highRisk {
                tripped = true
                trippedAt = Date()
            } else {
                checkTrip()
            }
        }

        var isTripped: Bool {
            if tripped { return true }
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
        // Recruitment phase — staff the task with best-fit roles
        if let recruiter = roleRecruitmentService {
            phase = .recruitment
            observer?.pipelineDidChangePhase(.recruitment, taskID: taskID)
            do {
                let tid = taskID
                let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
                let projectSlug = (try? modelContext.fetch(taskDescriptor).first)?
                    .project?.name.lowercased().replacingOccurrences(of: " ", with: "")
                let count = try await recruiter.staffTaskByID(tid, projectSlug: projectSlug)
                postMessage(content: "Staffed \(count) phase roles", type: .status)
            } catch {
                logger.warning("Recruitment failed, using default roles: \(error)")
            }
        }

        phase = .intelligence
        observer?.pipelineDidChangePhase(.intelligence, taskID: taskID)
        auditLedger?.record(.taskCreated(projectID: nil, source: parentTaskID != nil ? "subtask" : "pipeline"), taskID: taskID, personalityID: activePersonality?.id, modelID: nil, parentTaskID: parentTaskID)
        await investigate()
        guard !isPaused && phase != .failed && phase != .awaitingHuman else { return }

        phase = .plan
        observer?.pipelineDidChangePhase(.plan, taskID: taskID)
        await decompose()
        guard !isPaused && phase != .failed else { return }

        // Route steps to best available models
        if let router = modelRouter {
            let tid = taskID
            let stepDescriptor = FetchDescriptor<AgentStep>(
                predicate: #Predicate { $0.taskID == tid },
                sortBy: [SortDescriptor(\AgentStep.stepNumber)]
            )
            if let steps = try? modelContext.fetch(stepDescriptor), !steps.isEmpty {
                let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
                let scope = (try? modelContext.fetch(taskDescriptor).first)?.taskSpec?.scope ?? .overnight
                await router.assignProviders(steps: steps, taskScope: scope, modelContext: modelContext, personalityID: activePersonality?.id)
                postMessage(content: "Model routing complete — steps assigned to optimal providers", type: .status)
            }
        }

        // Post the full plan as a chat message (after decompose, before execution)
        let tid2 = taskID
        let taskDescriptor2 = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid2 })
        if let task = try? modelContext.fetch(taskDescriptor2).first {
            var planContent = "## Original Prompt\n\(task.title)\n"

            // User preferences from intake Q&A
            if let spec = task.taskSpec, !spec.userPreferences.isEmpty {
                planContent += "\n## Preferences\n"
                for (key, value) in spec.userPreferences {
                    planContent += "**\(key):** \(value)\n"
                }
            }

            // Q&A answers from intake
            let questionDescriptor = FetchDescriptor<IntakeQuestion>(
                predicate: #Predicate { $0.taskID == tid2 && $0.isSkipped == false },
                sortBy: [SortDescriptor(\IntakeQuestion.round)]
            )
            if let questions = try? modelContext.fetch(questionDescriptor), !questions.isEmpty {
                let answeredQuestions = questions.filter { $0.isAnswered }
                if !answeredQuestions.isEmpty {
                    planContent += "\n## Q&A Summary\n"
                    for q in answeredQuestions {
                        planContent += "**Q:** \(q.question)\n**A:** \(q.resolvedAnswer)\n\n"
                    }
                }
            }

            // Success criteria
            if let spec = task.taskSpec, !spec.successCriteria.isEmpty {
                planContent += "\n## Success Criteria\n"
                for criterion in spec.successCriteria {
                    planContent += "- \(criterion)\n"
                }
            }

            // Decomposed steps
            let stepDescriptor2 = FetchDescriptor<AgentStep>(
                predicate: #Predicate { $0.taskID == tid2 },
                sortBy: [SortDescriptor(\AgentStep.stepNumber)]
            )
            if let steps = try? modelContext.fetch(stepDescriptor2), !steps.isEmpty {
                planContent += "\n## Execution Plan\n"
                for step in steps {
                    let providerLabel = step.provider?.label ?? "Auto"
                    let modelLabel = step.model.isEmpty ? "default" : step.model
                    planContent += "**Step \(step.stepNumber): \(step.title)**\n"
                    planContent += "Provider: \(providerLabel) (\(modelLabel))\n"
                    planContent += "\(step.instruction.prefix(300))\n\n"
                }
            }

            postMessage(content: planContent, type: .plan)
        }

        // If decompose() created parallel subtasks, wait for them instead of executing steps
        if didSpawnSubtasks {
            phase = .waitingOnSubtasks
            observer?.pipelineDidChangePhase(.waitingOnSubtasks, taskID: taskID)
            return
        }

        phase = .implement
        observer?.pipelineDidChangePhase(.implement, taskID: taskID)
        await executeSteps()
        guard !isPaused && phase != .failed else { return }

        phase = .verify
        observer?.pipelineDidChangePhase(.verify, taskID: taskID)
        auditLedger?.record(.taskCompleted(stepCount: 0, totalCostCents: costGuard.taskCosts[taskID] ?? 0, durationSeconds: 0), taskID: taskID, personalityID: activePersonality?.id, modelID: nil)
        await deliver()

        phase = .handoff
        observer?.pipelineDidChangePhase(.handoff, taskID: taskID)

        // Persist the model ID used for this pipeline run so OutcomeTracker can attribute outcomes.
        let completedTid = taskID
        let completedTaskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == completedTid })
        if let completedTask = try? modelContext.fetch(completedTaskDescriptor).first {
            persistLastUsedModel(for: completedTask)
            try? modelContext.save()
        }

        phase = .completed
        observer?.pipelineDidChangePhase(.completed, taskID: taskID)
    }

    /// Resume the pipeline from where it left off after being paused (e.g., after a human answer).
    /// Unlike `run()`, this skips already-completed phases and resumes execution.
    func resume() async {
        isPaused = false

        // If we were awaiting human input during investigation, re-investigate would
        // just find the same summary. Skip to decompose.
        if phase == .awaitingHuman || phase == .intelligence {
            // Check if we already have steps — if so, skip straight to execution
            let tid = taskID
            let stepDescriptor = FetchDescriptor<AgentStep>(
                predicate: #Predicate { $0.taskID == tid }
            )
            let existingSteps = (try? modelContext.fetch(stepDescriptor)) ?? []

            if !existingSteps.isEmpty {
                // Steps exist — resume execution
                phase = .implement
                observer?.pipelineDidChangePhase(.implement, taskID: taskID)
                await executeSteps()
                guard !isPaused && phase != .failed else { return }
            } else {
                // No steps yet — decompose then execute
                phase = .plan
                observer?.pipelineDidChangePhase(.plan, taskID: taskID)
                await decompose()
                guard !isPaused && phase != .failed else { return }

                phase = .implement
                observer?.pipelineDidChangePhase(.implement, taskID: taskID)
                await executeSteps()
                guard !isPaused && phase != .failed else { return }
            }
        } else if phase == .plan {
            await decompose()
            guard !isPaused && phase != .failed else { return }

            phase = .implement
            observer?.pipelineDidChangePhase(.implement, taskID: taskID)
            await executeSteps()
            guard !isPaused && phase != .failed else { return }
        } else if phase == .implement || phase == .paused {
            phase = .implement
            observer?.pipelineDidChangePhase(.implement, taskID: taskID)
            await executeSteps()
            guard !isPaused && phase != .failed else { return }
        } else {
            return // Already completed or in verify/handoff
        }

        phase = .verify
        observer?.pipelineDidChangePhase(.verify, taskID: taskID)
        await deliver()

        phase = .handoff
        observer?.pipelineDidChangePhase(.handoff, taskID: taskID)

        // Persist the model ID used for this pipeline run so OutcomeTracker can attribute outcomes.
        let resumedTid = taskID
        let resumedTaskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == resumedTid })
        if let resumedTask = try? modelContext.fetch(resumedTaskDescriptor).first {
            persistLastUsedModel(for: resumedTask)
            try? modelContext.save()
        }

        phase = .completed
        observer?.pipelineDidChangePhase(.completed, taskID: taskID)
    }

    // MARK: - Attribution Helper

    /// Fetches the last completed AgentStep for the given task and writes its provider:model
    /// string to `task.lastPipelineModelID`. If no valid step is found the property is left
    /// unchanged — we deliberately do NOT fall back to a personality UUID because that would
    /// create unattributable CalibrationMatrix entries.
    private func persistLastUsedModel(for task: ProjectTask) {
        let taskID = task.id
        let completedRaw = AgentStepStatus.completed.rawValue
        let stepDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == taskID && $0.statusRaw == completedRaw }
        )
        let steps = (try? modelContext.fetch(stepDescriptor)) ?? []
        let lastStep = steps.sorted { $0.createdAt < $1.createdAt }.last

        if let s = lastStep, !s.providerRaw.isEmpty {
            task.lastPipelineModelID = "\(s.providerRaw):\(s.model.isEmpty ? "default" : s.model)"
        }
        // If no valid step found, leave lastPipelineModelID as "" — do NOT write personality UUID
        // as model ID since it would create unattributable CalibrationMatrix entries.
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
            postMessage(content: "Investigation failed: task not found", type: .error, timelineEvent: .error)
            return
        }

        // 2. Set progress to investigating
        task.progressRaw = TaskProgress.investigating.rawValue
        try? modelContext.save()

        // 3. Post initial status
        postMessage(content: "Investigating task: \(task.title)", type: .status, timelineEvent: .phaseTransition)

        // 4. Build ordered list of available providers with API keys
        let availableProviders = Self.resolveProviders()

        guard !availableProviders.isEmpty else {
            postMessage(content: "No API keys configured — waiting for human setup", type: .status)
            return
        }

        // 5. Build investigation prompt with full context
        let fullContext = buildTaskContext()
        var prompt = """
        Analyze the following task and provide a brief investigation summary.
        Return your response as JSON with this exact format:
        {"summary": "A concise summary of what this task involves and how to approach it", "questions": ["question1", "question2"]}

        If you have no questions, return an empty questions array.
        Only include questions if you genuinely need clarification to proceed.
        The user has already answered intake questions — only ask if truly needed.

        === FULL TASK CONTEXT ===
        \(fullContext)
        """

        // 6. Try cognitive path first if available
        var investigateResult: APIProviderExecutor.Result?
        var usedProvider: LLMProvider?
        var cognitiveRecord: DecisionRecord?

        if let cognitiveEngine = cognitiveEngine {
            logger.info("AgentPipeline: Using cognitive path for investigation")
            let cognitiveContext = buildCognitiveContext(for: task)
            let (output, record) = await cognitiveEngine.processTaskPipelineInterpretation(
                prompt: prompt,
                context: cognitiveContext,
                purpose: "investigate",
                affectedTaskID: taskID
            )
            cognitiveRecord = record

            if !output.isEmpty {
                // Convert cognitive output to APIProviderExecutor.Result format
                // Use DecisionRecord token data if available, otherwise estimate
                let totalTokens = record.actualTokensUsed ?? 0
                let estimatedInputTokens = max(1000, totalTokens * 2 / 3) // Rough estimate if not available
                let estimatedOutputTokens = max(output.count / 4, totalTokens > 0 ? totalTokens - estimatedInputTokens : 500)
                let usage = APIProviderExecutor.TokenUsage(
                    inputTokens: totalTokens > 0 ? estimatedInputTokens : estimatedInputTokens,
                    outputTokens: totalTokens > 0 ? (totalTokens - estimatedInputTokens) : estimatedOutputTokens,
                    totalTokens: totalTokens > 0 ? totalTokens : (estimatedInputTokens + estimatedOutputTokens)
                )
                investigateResult = APIProviderExecutor.Result(
                    output: output,
                    exitCode: 0,
                    usage: usage
                )
                // Extract provider from record
                if let providerRaw = LLMProvider(rawValue: record.chosenProvider) {
                    usedProvider = providerRaw
                }
                
                // Record cost from DecisionRecord
                let costCents = Int(record.estimatedCostCents)
                if costCents > 0 {
                    costGuard.recordCost(taskID: taskID, cents: costCents)
                }
                
                // Record token usage
                if let actualTokens = record.actualTokensUsed {
                    recordTokenUsage(provider: usedProvider ?? .gemini, usage: usage, label: "investigate")
                }
                
                // Observer notification
                if let provider = usedProvider {
                    observer?.pipelineDidReceiveAPIResponse(
                        provider: provider,
                        model: record.chosenModel,
                        responseTokens: usage.outputTokens,
                        costCents: Double(costCents),
                        durationMs: 0,
                        truncatedOutput: String(output.prefix(500)),
                        taskID: taskID
                    )
                }
                
                logger.info("AgentPipeline: Cognitive investigation succeeded via \(record.chosenProvider):\(record.chosenModel)")
            } else {
                logger.warning("AgentPipeline: Cognitive investigation returned empty output, falling back to legacy path")
            }
        }

        // 7. Fallback to existing path if cognitive path didn't produce usable result
        if investigateResult == nil {
            // Cognitive path didn't produce result, use existing fallback logic
            if let executor = fallbackExecutor {
                do {
                let callResult = try await executor.execute(
                    prompt: prompt,
                    stepType: .analysis,
                    label: "investigate-\(tid.uuidString.prefix(8))",
                    skipQualityGate: true
                )
                let costCents = TokenCost.estimateCents(
                    provider: callResult.provider, model: callResult.model,
                    inputTokens: callResult.usage.inputTokens, outputTokens: callResult.usage.outputTokens
                )
                observer?.pipelineDidReceiveAPIResponse(
                    provider: callResult.provider, model: callResult.model,
                    responseTokens: callResult.usage.outputTokens, costCents: Double(costCents),
                    durationMs: 0, truncatedOutput: String(callResult.output.prefix(500)), taskID: taskID
                )
                investigateResult = APIProviderExecutor.Result(
                    output: callResult.output, exitCode: 0, usage: callResult.usage
                )
                usedProvider = callResult.provider
                costGuard.recordCost(taskID: taskID, cents: costCents)
            } catch {
                postMessage(content: "Investigation failed: \(error.localizedDescription)", type: .error, timelineEvent: .error)
                return
                }
            }
        }

        guard let result = investigateResult, let provider = usedProvider else {
            postMessage(content: "All providers failed during investigation — waiting for human help", type: .error, timelineEvent: .error)
            return
        }

        // 8. Parse JSON response (strip markdown code fences first)
        let summary: String
        let questions: [String]

        let cleanedInvestigation = extractJSON(from: result.output)
        if let jsonData = cleanedInvestigation.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
            summary = json["summary"] as? String ?? result.output
            questions = json["questions"] as? [String] ?? []
        } else {
            // JSON parsing failed — use raw output as summary
            summary = result.output
            questions = []
        }

        // 9. Post summary
        postMessage(content: summary, type: .summary)

        // 10. Handle questions
        if !questions.isEmpty {
            for question in questions {
                let msg = TaskMessage(taskID: taskID, content: question, sender: .ai, messageType: .question)
                msg.awaitingReply = true
                modelContext.insert(msg)
                try? modelContext.save()

                observer?.pipelineDidPostQuestion(question, taskID: taskID)
                questionRouter.ask(taskID: taskID, messageID: msg.id, content: question)
            }
            phase = .awaitingHuman
            observer?.pipelineDidChangePhase(.awaitingHuman, taskID: taskID)

            // Sync task progress so UI and sendReply() can detect this state
            let tid = taskID
            let taskDesc = FetchDescriptor<ProjectTask>(
                predicate: #Predicate { $0.id == tid }
            )
            if let task = (try? modelContext.fetch(taskDesc))?.first {
                task.progress = .awaitingHuman
                try? modelContext.save()
            }
        }

        // 11. Record token usage (if not already recorded by cognitive path)
        if cognitiveRecord == nil {
            recordTokenUsage(provider: provider, usage: result.usage, label: "investigate")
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
            postMessage(content: "Decomposition failed: task not found", type: .error, timelineEvent: .error)
            return
        }

        // 2. Gather context from investigation messages
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == tid && $0.messageTypeRaw == "summary" },
            sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
        )
        let investigationContext = (try? modelContext.fetch(msgDescriptor).first?.content) ?? ""

        // 3. Build ordered list of available providers with fallback
        let availableProviders = Self.resolveProviders()

        guard !availableProviders.isEmpty else {
            createFallbackStep(for: task)
            return
        }

        // 4. Build decomposition prompt with full task context
        let fullContext = buildTaskContext()

        // Fetch active roles for the prompt
        let roleDescriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        let activeRoles = (try? modelContext.fetch(roleDescriptor)) ?? []
        let roleCatalog = activeRoles.map { "\($0.slug) (\($0.domain ?? "general")): \($0.summary)" }.joined(separator: "\n")

        let isSubtask = task.parentTaskID != nil

        var prompt = """
        Analyze the following task and decide the best execution strategy.

        You MUST choose one of two modes:

        MODE "sequential" (default): The task is a single workstream where steps depend on each other.
        Output: {"mode": "sequential", "steps": [{"title": "Step title", "instruction": "Detailed self-contained instruction", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"}]}
        Valid resourceWeight: "lightweight", "moderate", "heavyweight"
        Valid executionType: "api", "cli"
        Keep it practical — typically 2-6 steps.

        \(isSubtask ? "" : """
        MODE "parallel": The task has 2-5 INDEPENDENT workstreams that don't depend on each other's output.
        Maximum 5 parallel subtasks. If the task needs more, group related workstreams together.
        Minimum 2 subtasks. Each subtask must be independently completable.
        Output: {"mode": "parallel", "subtasks": [{"title": "Subtask title", "description": "What this subtask should accomplish", "domain": "domain-keyword", "suggestedRole": "role-slug-from-catalog"}]}

        AVAILABLE ROLES (use these slugs in suggestedRole):
        \(roleCatalog)

        Choose "parallel" ONLY when the workstreams are truly independent — they don't need each other's output to proceed.
        """)

        Each step/subtask "instruction" or "description" must be self-contained — include all context needed.
        Do NOT assume the executor has access to the original task or investigation findings.

        === FULL TASK CONTEXT ===
        \(fullContext)

        === INVESTIGATION FINDINGS ===
        \(investigationContext)
        """

        // 5. Try cognitive path first if available
        var decomposeResult: APIProviderExecutor.Result?
        var usedProvider: LLMProvider?
        var cognitiveRecord: DecisionRecord?

        if let cognitiveEngine = cognitiveEngine {
            logger.info("AgentPipeline: Using cognitive path for decomposition")
            let cognitiveContext = buildCognitiveContext(for: task)
            let (output, record) = await cognitiveEngine.processTaskPipelineInterpretation(
                prompt: prompt,
                context: cognitiveContext,
                purpose: "decompose",
                affectedTaskID: taskID,
                roleCatalog: roleCatalog.isEmpty ? nil : roleCatalog,
                isSubtask: isSubtask
            )
            cognitiveRecord = record

            if !output.isEmpty {
                // Convert cognitive output to APIProviderExecutor.Result format
                let totalTokens = record.actualTokensUsed ?? 0
                let estimatedInputTokens = max(1000, totalTokens * 2 / 3)
                let estimatedOutputTokens = max(output.count / 4, totalTokens > 0 ? totalTokens - estimatedInputTokens : 500)
                let usage = APIProviderExecutor.TokenUsage(
                    inputTokens: totalTokens > 0 ? estimatedInputTokens : estimatedInputTokens,
                    outputTokens: totalTokens > 0 ? (totalTokens - estimatedInputTokens) : estimatedOutputTokens,
                    totalTokens: totalTokens > 0 ? totalTokens : (estimatedInputTokens + estimatedOutputTokens)
                )
                decomposeResult = APIProviderExecutor.Result(
                    output: output,
                    exitCode: 0,
                    usage: usage
                )
                // Extract provider from record
                if let providerRaw = LLMProvider(rawValue: record.chosenProvider) {
                    usedProvider = providerRaw
                }
                
                // Record cost from DecisionRecord
                let costCents = Int(record.estimatedCostCents)
                if costCents > 0 {
                    costGuard.recordCost(taskID: taskID, cents: costCents)
                }
                
                // Record token usage
                if let actualTokens = record.actualTokensUsed {
                    recordTokenUsage(provider: usedProvider ?? .gemini, usage: usage, label: "decompose")
                }
                
                // Observer notification
                if let provider = usedProvider {
                    observer?.pipelineDidReceiveAPIResponse(
                        provider: provider,
                        model: record.chosenModel,
                        responseTokens: usage.outputTokens,
                        costCents: Double(costCents),
                        durationMs: 0,
                        truncatedOutput: String(output.prefix(500)),
                        taskID: taskID
                    )
                }
                
                logger.info("AgentPipeline: Cognitive decomposition succeeded via \(record.chosenProvider):\(record.chosenModel)")
            } else {
                logger.warning("AgentPipeline: Cognitive decomposition returned empty output, falling back to legacy path")
            }
        }

        // 6. Fallback to existing path if cognitive path didn't produce usable result
        if decomposeResult == nil {
            // Cognitive path didn't produce result, use existing fallback logic
            if let executor = fallbackExecutor {
                do {
                    let callResult = try await executor.execute(
                        prompt: prompt,
                        stepType: .analysis,
                        label: "decompose-\(tid.uuidString.prefix(8))",
                        skipQualityGate: true
                    )
                    let costCents = TokenCost.estimateCents(
                        provider: callResult.provider, model: callResult.model,
                        inputTokens: callResult.usage.inputTokens, outputTokens: callResult.usage.outputTokens
                    )
                    observer?.pipelineDidReceiveAPIResponse(
                        provider: callResult.provider, model: callResult.model,
                        responseTokens: callResult.usage.outputTokens, costCents: Double(costCents),
                        durationMs: 0, truncatedOutput: String(callResult.output.prefix(500)), taskID: taskID
                    )
                    decomposeResult = APIProviderExecutor.Result(
                        output: callResult.output, exitCode: 0, usage: callResult.usage
                    )
                    usedProvider = callResult.provider
                    costGuard.recordCost(taskID: taskID, cents: costCents)
                } catch {
                    createFallbackStep(for: task)
                    return
                }
            } else {
                // Legacy fallback loop
                for entry in availableProviders {
                do {
                    observer?.pipelineDidSendAPIRequest(provider: entry.provider, model: entry.provider.defaultModel, promptTokens: 0, taskID: taskID)
                    let callStart = Date()
                    let result = try await APIProviderExecutor.execute(
                        provider: entry.provider,
                        prompt: prompt,
                        model: nil,
                        apiKey: entry.apiKey,
                        outputPath: "",
                        outputFormat: .plain,
                        label: "decompose-\(tid.uuidString.prefix(8))"
                    )
                    let callDurationMs = Int(Date().timeIntervalSince(callStart) * 1000)
                    let decomposeCostCents = TokenCost.estimateCents(provider: entry.provider, model: entry.provider.defaultModel, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens)
                    observer?.pipelineDidReceiveAPIResponse(provider: entry.provider, model: entry.provider.defaultModel, responseTokens: result.usage.outputTokens, costCents: Double(decomposeCostCents), durationMs: callDurationMs, truncatedOutput: String(result.output.prefix(500)), taskID: taskID)

                    if result.exitCode == 0 {
                        decomposeResult = result
                        usedProvider = entry.provider
                        break
                    } else {
                        let errorText = result.output.lowercased()
                        if errorText.contains("quota") || errorText.contains("rate") || errorText.contains("limit") || errorText.contains("429") || errorText.contains("exceeded") || errorText.contains("billing") {
                            logger.info("Provider \(entry.provider.label) hit rate limit during decomposition — trying next")
                            postMessage(content: "\(entry.provider.label) unavailable — trying next provider...", type: .status)
                            continue
                        }
                        logger.warning("Decomposition LLM call returned non-zero exit")
                        createFallbackStep(for: task)
                        recordTokenUsage(provider: entry.provider, usage: result.usage, label: "decompose")
                        return
                    }
                } catch {
                    let errorText = error.localizedDescription.lowercased()
                    if errorText.contains("quota") || errorText.contains("rate") || errorText.contains("429") || errorText.contains("exceeded") || errorText.contains("billing") || errorText.contains("http 429") || errorText.contains("http 503") {
                        logger.info("Provider \(entry.provider.label) threw quota/rate-limit during decomposition — trying next")
                        postMessage(content: "\(entry.provider.label) unavailable — trying next provider...", type: .status)
                        continue
                    }
                    logger.error("Decomposition failed with \(entry.provider.label): \(error.localizedDescription)")
                    createFallbackStep(for: task)
                    return
                }
                }
            }
        }

        guard let result = decomposeResult, let provider = usedProvider else {
            logger.warning("All providers failed during decomposition — using fallback step")
            createFallbackStep(for: task)
            return
        }

        // 7. Parse JSON response — check mode field
        let cleanedDecomposition = extractJSON(from: result.output)
        if let jsonData = cleanedDecomposition.data(using: .utf8),
           let jsonObj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {

            let mode = jsonObj["mode"] as? String ?? "sequential"

            if mode == "parallel", let subtaskArray = jsonObj["subtasks"] as? [[String: Any]], !task.isSubtask {
                if subtaskArray.count > 5 {
                    logger.warning("LLM returned \(subtaskArray.count) subtasks, truncating to 5")
                }
                let capped = Array(subtaskArray.prefix(5))
                if capped.count < 2 {
                    logger.info("Parallel mode returned <2 subtasks, falling back to sequential")
                } else {
                    await createParallelSubtasks(capped, parentTask: task, provider: provider, result: result)
                    return
                }
            }

            // Sequential step creation
            let stepsArray: [[String: Any]]
            if let steps = jsonObj["steps"] as? [[String: Any]] {
                stepsArray = steps
            } else if let topLevel = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] {
                stepsArray = topLevel
            } else {
                stepsArray = []
            }

            var steps: [AgentStep] = []
            for (index, stepDict) in stepsArray.enumerated() {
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
                observer?.pipelineDidCreateStep(title, index: index, total: stepsArray.count, taskID: taskID)
            }

            if steps.isEmpty {
                createFallbackStep(for: task)
            } else {
                try? modelContext.save()
                let planLines = steps.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
                let planMessage = "Plan:\n" + planLines.joined(separator: "\n")
                postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)
            }
        } else if let jsonData = cleanedDecomposition.data(using: .utf8),
                  let jsonArray = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] {
            // Plain array fallback (no mode wrapper)
            var steps: [AgentStep] = []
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
                observer?.pipelineDidCreateStep(title, index: index, total: jsonArray.count, taskID: taskID)
            }

            if steps.isEmpty {
                createFallbackStep(for: task)
            } else {
                try? modelContext.save()
                let planLines = steps.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
                let planMessage = "Plan:\n" + planLines.joined(separator: "\n")
                postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)
            }
        } else {
            createFallbackStep(for: task)
        }

        // Set task progress
        task.progressRaw = TaskProgress.inProgress.rawValue
        try? modelContext.save()

        // 8. Record token usage (if not already recorded by cognitive path)
        if cognitiveRecord == nil {
            recordTokenUsage(provider: provider, usage: result.usage, label: "decompose")
        }
    }

    // MARK: - Parallel Subtask Creation

    private func createParallelSubtasks(
        _ subtaskDicts: [[String: Any]],
        parentTask: ProjectTask,
        provider: LLMProvider,
        result: APIProviderExecutor.Result
    ) async {
        logger.info("Creating \(subtaskDicts.count) parallel subtasks for task \(self.taskID)")

        guard let project = parentTask.project else {
            logger.error("Parent task has no project — cannot create subtasks")
            createFallbackStep(for: parentTask)
            return
        }

        var childIDs: [UUID] = []

        for dict in subtaskDicts {
            let title = dict["title"] as? String ?? "Subtask"
            let description = dict["description"] as? String ?? ""
            let suggestedRole = dict["suggestedRole"] as? String

            let child = ProjectTask(title: title, project: project)
            child.parentTaskID = parentTask.id
            child.owner = .ai
            child.isAITask = true
            // Include suggestedRole in agentNotes so recruitment can use it as context
            var notes = description
            if let role = suggestedRole {
                notes += "\n\n[suggestedRole: \(role)]"
            }
            child.agentNotes = notes
            child.intakeCompleted = true
            child.intakeSkipped = true
            child.taskSpecData = parentTask.taskSpecData

            modelContext.insert(child)
            childIDs.append(child.id)

            logger.info("Created subtask '\(title)' (\(child.id)) for parent \(self.taskID), suggestedRole: \(suggestedRole ?? "none")")
        }

        parentTask.childTaskIDs = childIDs
        try? modelContext.save()

        // Staff each child via RoleRecruitmentService, passing suggestedRole for direct assignment
        if let recruiter = roleRecruitmentService {
            let projectSlug = parentTask.project?.name.lowercased().replacingOccurrences(of: " ", with: "")
            for (index, childID) in childIDs.enumerated() {
                let suggestedRole = subtaskDicts[index]["suggestedRole"] as? String
                do {
                    let _ = try await recruiter.staffTaskByID(childID, projectSlug: projectSlug, suggestedRole: suggestedRole)
                } catch {
                    logger.warning("Failed to staff subtask \(childID): \(error)")
                }
            }
        }

        didSpawnSubtasks = true

        auditLedger?.record(
            .subtasksSpawned(childTaskIDs: childIDs, parentTaskID: taskID),
            taskID: taskID,
            personalityID: activePersonality?.id,
            modelID: nil
        )

        let subtaskTitles = subtaskDicts.compactMap { $0["title"] as? String }
        let planMessage = "Parallelizing into \(childIDs.count) subtasks:\n" + subtaskTitles.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)

        // Notify scheduler to spawn child pipelines
        NotificationCenter.default.post(name: .subtasksDidSpawn, object: nil, userInfo: ["parentTaskID": taskID])

        recordTokenUsage(provider: provider, usage: result.usage, label: "decompose")

        parentTask.progressRaw = TaskProgress.inProgress.rawValue
        try? modelContext.save()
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
            postMessage(content: "No execution steps found", type: .error, timelineEvent: .error)
            phase = .failed
            return
        }

        // Build task context once for all steps
        let taskContext = buildTaskContext()

        // Set up output directory: {projectFolder}/gus-output/{task-slug}/
        let taskSlug: String = {
            let tid = taskID
            let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
            let title = (try? modelContext.fetch(taskDescriptor))?.first?.title ?? "untitled"
            return title.lowercased()
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "[^a-z0-9-]", with: "", options: .regularExpression)
        }()

        let outputTid = taskID
        let outputTaskDesc = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == outputTid })
        if let projectFolder = (try? modelContext.fetch(outputTaskDesc).first?.project?.localFolderPath),
           !projectFolder.isEmpty {
            var outputDir = "\(projectFolder)/gus-output/\(taskSlug)"
            if FileManager.default.fileExists(atPath: outputDir) {
                outputDir += "-\(taskID.uuidString.prefix(6).lowercased())"
            }
            try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
            postMessage(content: "Output → \(outputDir)", timelineEvent: .phaseTransition)
        }

        for step in steps {
            // Track verification correction for retry loops
            var verificationCorrection: String? = nil

            // a. Check if paused
            guard !isPaused else {
                postMessage(content: "Pipeline paused at step: \(step.title)", type: .status)
                return
            }

            // a1b. Check personality budget
            if let budgetService = budgetEnforcementService,
               let personalityID = activePersonality?.id {
                switch budgetService.canExecute(personalityID: personalityID) {
                case .paused:
                    isPaused = true
                    postMessage(content: "Budget exceeded for \(activePersonality?.name ?? personalityID) — pipeline paused", type: .status)
                    auditLedger?.recordStep(.stepPaused(stepID: step.id, reason: "budget"), taskID: taskID, personalityID: personalityID, modelID: "")
                    return
                case .warning(let percent):
                    postMessage(content: "Budget warning: \(activePersonality?.name ?? personalityID) at \(percent)% of monthly limit", type: .status)
                case .allowed:
                    break
                }
            }

            // a2. Check token budget
            if let monitor = tokenBudgetMonitor {
                let taskDesc = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })
                let task = try? modelContext.fetch(taskDesc).first
                let estimatedTokens = task?.estimatedTotalTokens ?? 0
                if monitor.shouldPause(for: taskID, estimatedTokens: estimatedTokens) {
                    isPaused = true
                    postMessage(content: "Token budget exceeded — pipeline paused. Estimated: \(estimatedTokens), actual: \(monitor.actualTokens(for: taskID))", type: .status)
                    return
                }
            }

            // b. Check daily cost budget
            if costGuard.isDailyOverBudget() {
                isPaused = true
                postMessage(content: "Daily cost budget exceeded — pipeline paused", type: .status)
                auditLedger?.recordStep(.stepPaused(stepID: step.id, reason: "dailyCostBudget"), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "")
                return
            }

            // b2. Check blast radius before execution
            var stepIsHighRisk = false
            if let brGuard = blastRadiusGuard,
               step.executionType == "shell",
               !step.commandTemplate.isEmpty {
                let brResult = await brGuard.evaluate(
                    command: step.commandTemplate,
                    filePaths: step.artifactPaths,
                    arguments: [],
                    stepTitle: step.title,
                    workingDirectory: step.workingDirectory
                )
                if brResult.score >= 5 {
                    postMessage(content: "BLOCKED: Blast radius 5 — \(brResult.reason). Command: \(step.commandTemplate)", type: .error)
                    step.status = .failed
                    step.errorMessage = "Blast radius hard block: \(brResult.reason)"
                    try? modelContext.save()
                    continue
                } else if brResult.score >= 4 {
                    isPaused = true
                    postMessage(content: "PAUSED: Blast radius 4 — \(brResult.reason). Requires human approval. Command: \(step.commandTemplate)", type: .status)
                    auditLedger?.recordStep(.stepPaused(stepID: step.id, reason: "blastRadius"), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "")
                    step.status = .pending
                    step.blockedReason = "Blast radius 4: \(brResult.reason) — awaiting human approval"
                    try? modelContext.save()
                    return
                } else if brResult.score >= 3 {
                    postMessage(content: "WARNING: Blast radius 3 — \(brResult.reason). Command: \(step.commandTemplate)", type: .status)
                    step.blockedReason = "High blast radius: \(brResult.reason)"
                    stepIsHighRisk = true
                }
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
            auditLedger?.recordStep(.stepStarted(stepID: step.id, estimatedCostCents: step.estimatedCostCents), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(step.provider?.label ?? "unknown"):\(step.model.isEmpty ? "default" : step.model)")

            let totalStepCount = steps.count
            observer?.pipelineDidCreateStep(step.title, index: step.stepNumber - 1, total: totalStepCount, taskID: taskID)
            postMessage(content: "Running step \(step.stepNumber): \(step.title)", type: .status, timelineEvent: .stepStart)

            // e. Build ordered list of available providers with API keys
            let providerOrder: [(LLMProvider, KeychainHelper.Key)] = [
                (.gemini, .geminiAPIKey),
                (.openai, .openaiAPIKey),
                (.grok, .grokAPIKey),
            ]

            var availableProviders: [(provider: LLMProvider, apiKey: String)] = []

            // If step has a specific provider, put it first
            if let stepProvider = step.provider, let keychainKey = stepProvider.apiKeychainKey {
                if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                    availableProviders.append((stepProvider, key))
                }
            }

            // If step's assigned provider is Ollama, handle it specially (no API key needed)
            if let stepProvider = step.provider, stepProvider == .ollama, !step.model.isEmpty {
                // Ollama doesn't need API key — use empty string as placeholder
                availableProviders.append((stepProvider, ""))
            }

            // Add remaining providers in preference order (skip duplicates)
            for (provider, keychainKey) in providerOrder {
                if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                    if !availableProviders.contains(where: { $0.provider == provider }) {
                        availableProviders.append((provider, key))
                    }
                }
            }

            guard !availableProviders.isEmpty else {
                step.status = .failed
                step.errorMessage = "No API key available"
                step.completedAt = Date()
                try? modelContext.save()
                postMessage(content: "Step \(step.stepNumber) failed: no API key available", type: .error, timelineEvent: .stepFailed)
                continue
            }

            // f. Execute with provider fallback + retry logic
            var succeeded = false
            let maxRetries = step.maxAttempts

            // Resolve project folder once for this step (used by both paths)
            let projectFolder: String = {
                let taskDesc = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
                return (try? modelContext.fetch(taskDesc).first?.project?.localFolderPath) ?? ""
            }()

            // Match the best personality for THIS step (not just the task-level personality)
            let (stepPersonality, stepNeedsCloud) = matchPersonality(for: step)
            let effectivePersonality = stepPersonality ?? activePersonality

            if let p = effectivePersonality {
                let cloudNote = stepNeedsCloud ? " [cloud-targeted]" : " [local team]"
                postMessage(content: "Assigned \(p.name) (\(p.category.rawValue))\(cloudNote) to step \(step.stepNumber)", type: .status)
            }

            // Build enriched prompt once (used by smart path; legacy path rebuilds per attempt for correction support)
            var enrichedPromptBase = ""
            // Agent Role system prompt (phase-specific behavioral template)
            let currentPhase = phase.rawValue
            var roleTemperature: Double? = nil
            if let agentRole = roleForPhase(currentPhase) {
                enrichedPromptBase += agentRole.systemPrompt + "\n\n"
                roleTemperature = agentRole.temperature
                agentRole.usageCount += 1
                agentRole.lastUsedAt = Date()
                try? roleModelContext?.save()
            }
            // Personality system prompt (council deliberation persona — layered on top of role)
            if let personality = effectivePersonality {
                enrichedPromptBase += personality.systemPrompt + "\n\n"
            }
            enrichedPromptBase += "You are an AI code agent executing step \(step.stepNumber) of a multi-step task.\n\n"
            enrichedPromptBase += "=== TASK CONTEXT ===\n\(taskContext)\n\n"
            let previousStepsForBase = steps.filter { $0.stepNumber < step.stepNumber && $0.status == .completed }
            if !previousStepsForBase.isEmpty {
                enrichedPromptBase += "=== PREVIOUS STEP RESULTS ===\n"
                for prev in previousStepsForBase {
                    let prevOutput = prev.output.isEmpty ? "(no output)" : String(prev.output.prefix(2000))
                    enrichedPromptBase += "Step \(prev.stepNumber) (\(prev.title)): \(prevOutput)\n\n"
                }
            }
            enrichedPromptBase += "=== YOUR STEP INSTRUCTION ===\n\(step.instruction)\n\n"

            // MCP tool definitions
            if let toolProvider, !toolProvider.catalog.isEmpty {
                if let toolsJSON = toolProvider.catalogAsOpenAIJSON() {
                    enrichedPromptBase += """
                    === AVAILABLE TOOLS ===
                    You have access to the following MCP tools. To use a tool, include a "tool_calls" array in your JSON response:
                    {
                      "tool_calls": [{"name": "tool_name", "arguments": {"key": "value"}}],
                      "files": [...],
                      "commands": [...],
                      "summary": "...",
                      "confidence": 0.85
                    }

                    Available tools:
                    \(toolsJSON)


                    """
                }
            }

            if !projectFolder.isEmpty {
                enrichedPromptBase += """
                === OUTPUT FORMAT ===
                You MUST produce actual deliverables, not just descriptions or plans.
                Return your response as JSON with this exact format:
                {
                  "commands": [{"command": "mkdir -p output", "description": "Create output directory"}],
                  "files": [{"path": "relative/path/to/file.ext", "content": "full file content here"}],
                  "summary": "Brief description of what was created/changed",
                  "confidence": 0.85
                }

                The "confidence" field (0.0–1.0) is your honest self-assessment of how well your output satisfies the instruction:
                - 0.9–1.0: Fully confident, straightforward task with clear solution
                - 0.7–0.9: High confidence, minor uncertainties
                - 0.5–0.7: Moderate confidence, some assumptions made
                - 0.3–0.5: Low confidence, significant uncertainty
                - 0.0–0.3: Very uncertain, guessing

                EXECUTION ORDER: files are written first, then commands run. This means you CAN write a script file and then run it in the same step.

                COMMANDS — you can run shell commands in the project directory:
                - Use "commands" for: mkdir, curl (download files/images), pip3 install, build tools, file conversions, git operations
                - Each command runs in the project root: \(projectFolder)
                - IMPORTANT shell rules:
                  • IMAGES: You CANNOT guess or recall image URLs. You will hallucinate fake URLs for Unsplash, Pexels, Pixabay, and even Wikimedia Commons — they will ALL return 404.
                    NEVER hardcode image URLs in curl commands. Instead, write a Python script that:
                    1. Queries an API to FIND real image URLs at runtime
                    2. Downloads them programmatically with proper headers

                    Best approach — Wikimedia Commons API (no API key needed):
                    ```python
                    import urllib.request, urllib.parse, json, os
                    def download_wiki_image(search_term, save_path):
                        # Search for images
                        params = urllib.parse.urlencode({
                            'action': 'query', 'format': 'json',
                            'generator': 'images', 'titles': search_term,
                            'gimlimit': '10', 'prop': 'imageinfo',
                            'iiprop': 'url|size', 'iiurlwidth': '1920'
                        })
                        url = f'https://en.wikipedia.org/w/api.php?{params}'
                        req = urllib.request.Request(url, headers={'User-Agent': 'GusAgent/1.0'})
                        data = json.loads(urllib.request.urlopen(req).read())
                        # Find first valid image and download it
                        for page in data.get('query', {}).get('pages', {}).values():
                            info = page.get('imageinfo', [{}])[0]
                            img_url = info.get('thumburl') or info.get('url', '')
                            if img_url and any(img_url.lower().endswith(e) for e in ['.jpg','.jpeg','.png']):
                                req2 = urllib.request.Request(img_url, headers={'User-Agent': 'GusAgent/1.0'})
                                with open(save_path, 'wb') as f:
                                    f.write(urllib.request.urlopen(req2).read())
                                return True
                        return False
                    ```
                    Write the full script as a file, then run it. This uses only stdlib (no pip install needed).
                    For generic/decorative images where content doesn't matter, use picsum.photos:
                      curl -L -o photo.jpeg "https://picsum.photos/seed/keyword/1920/1080"
                  • DOWNLOADS: ALWAYS use curl -L -o (the -L flag follows redirects)
                  • Use pip3, not pip (macOS does not have pip on PATH by default)
                  • NEVER put complex multi-line scripts in python3 -c "..." — URLs with & characters will break the shell. Instead, write the script to a file first (via "files"), then run python3 script.py as a command.
                  • For PDF conversion: prefer textutil (built-in macOS) or write a .py file using weasyprint/reportlab. Do NOT assume wkhtmltopdf or pandoc are installed — check with "which" first.
                  • Escape all special shell characters in commands. When in doubt, use single-quoted strings.
                - Commands are sandboxed to safe operations (file ops, downloads, build tools)

                FILES — you can create/overwrite files:
                - "path" should be relative to the project root (e.g., "src/pages/index.tsx")
                - "content" must be the COMPLETE file content, ready to write to disk
                - Write production-ready code, not pseudocode or placeholders
                - Include ALL necessary imports, exports, and boilerplate
                - Parent directories are auto-created

                If this step only involves analysis with no output, return: {"commands": [], "files": [], "summary": "your analysis here"}
                """
            }
            enrichedPromptBase += AgentPipeline.waitingDetectionPrompt

            if let executor = fallbackExecutor {
                // Smart fallback path — executor handles provider selection, health tracking, quality gating

                // Build preferred provider: personality-calibrated model first, then step assignment
                let preferred: (provider: LLMProvider, model: String, apiKey: String)? = {
                    // Priority 1: Personality's calibrated best model
                    if let personality = effectivePersonality, let calibration = calibrationEngine,
                       let bestOption = calibration.bestModel(for: personality.id) {
                        let apiKey: String
                        if bestOption.provider == .ollama {
                            apiKey = ""
                        } else if let keychainKey = bestOption.provider.apiKeychainKey,
                                  let key = KeychainHelper.load(key: keychainKey) {
                            apiKey = key
                        } else {
                            apiKey = ""
                        }
                        return (bestOption.provider, bestOption.model, apiKey)
                    }

                    // Priority 2: Step's explicitly assigned provider (from ModelRouter)
                    guard let stepProvider = LLMProvider(rawValue: step.providerRaw),
                          stepProvider != .claudeCode else { return nil }
                    let apiKey: String
                    if stepProvider == .ollama {
                        apiKey = ""
                    } else if let keychainKey = stepProvider.apiKeychainKey,
                              let key = KeychainHelper.load(key: keychainKey) {
                        apiKey = key
                    } else {
                        apiKey = ""
                    }
                    return (stepProvider, step.model.isEmpty ? stepProvider.defaultModel : step.model, apiKey)
                }()

                // Infer step type from title for smarter fallback ordering
                let classifiedType: ModelRouter.StepType = {
                    let title = step.title.lowercased()
                    if title.contains("write") || title.contains("draft") || title.contains("article") || title.contains("content") { return .writing }
                    if title.contains("research") || title.contains("analyz") || title.contains("review") || title.contains("investigat") { return .analysis }
                    if title.contains("code") || title.contains("implement") || title.contains("build") || title.contains("script") { return .code }
                    if title.contains("data") || title.contains("download") || title.contains("fetch") || title.contains("image") || title.contains("graphic") { return .data }
                    return .simple
                }()

                step.attemptCount += 1
                try? modelContext.save()

                refinementLoop: while true {
                do {
                    // Build prompt with optional refinement correction
                    var smartPrompt = enrichedPromptBase
                    if let correction = verificationCorrection {
                        smartPrompt += "\n\nCORRECTION NEEDED: " + correction
                    }

                    // Try cognitive path first (only on first pass, no refinement correction)
                    var callResult: FallbackChainExecutor.CallResult?
                    var cognitiveRecord: DecisionRecord?
                    var usedCognitivePath = false

                    if verificationCorrection == nil,
                       let outcome = await attemptStepExecutionCognitiveFirstCall(
                        prompt: smartPrompt,
                        step: step,
                        allSteps: steps,
                        preferredProvider: preferred?.provider.rawValue,
                        preferredModel: preferred?.model,
                        runtimePath: .smartFallbackChain
                       ) {
                        callResult = outcome.callResult
                        cognitiveRecord = outcome.decisionRecord
                        usedCognitivePath = true
                        logger.info("AgentPipeline: Cognitive step execution (smart path) via \(outcome.decisionRecord.chosenProvider):\(outcome.decisionRecord.chosenModel)")
                    }

                    // Fallback to executor if cognitive path didn't produce usable result
                    if callResult == nil {
                        callResult = try await executor.execute(
                            prompt: smartPrompt,
                            stepType: classifiedType,
                            preferred: preferred,
                            label: "step-\(step.stepNumber)-\(tid.uuidString.prefix(8))",
                            forceCloud: stepNeedsCloud
                        )
                    }
                    
                    guard let finalCallResult = callResult else {
                        throw NSError(domain: "AgentPipeline", code: 1, userInfo: [NSLocalizedDescriptionKey: "No call result available"])
                    }

                    let currentProvider = finalCallResult.provider
                    let effectiveModel = finalCallResult.model

                    // Tool-use loop: if the output contains tool_calls, execute them and loop
                    var finalOutput = finalCallResult.output
                    if let toolProvider, !toolProvider.catalog.isEmpty {
                        var toolRound = 0
                        let modelID = "\(currentProvider):\(effectiveModel)"

                        while toolRound < MCPToolProvider.maxToolRounds {
                            let toolCalls = MCPToolProvider.parseToolCalls(from: finalOutput, availableTools: toolProvider.catalog)
                            guard !toolCalls.isEmpty else { break }

                            toolRound += 1
                            var toolResults: [(name: String, result: MCPToolResult)] = []

                            for call in toolCalls {
                                // Validate
                                if let error = MCPToolProvider.validateToolCall(name: call.name, argumentsJSON: call.argumentsJSON, availableTools: toolProvider.catalog) {
                                    logger.warning("Invalid tool call: \(error)")
                                    auditLedger?.recordStep(.toolCallFailed(stepID: step.id, toolName: call.name, serverKey: call.serverKey, modelID: modelID, error: error), taskID: taskID, personalityID: effectivePersonality?.id ?? "unknown", modelID: modelID)
                                    toolResults.append((call.name, MCPToolResult(content: error, isError: true)))
                                    continue
                                }

                                // Execute with recovery
                                let start = Date()
                                let toolResult = await toolProvider.executeWithRecovery(call: call)
                                let durationMs = Int(Date().timeIntervalSince(start) * 1000)

                                if toolResult.isError {
                                    auditLedger?.recordStep(.toolCallFailed(stepID: step.id, toolName: call.name, serverKey: call.serverKey, modelID: modelID, error: toolResult.content), taskID: taskID, personalityID: effectivePersonality?.id ?? "unknown", modelID: modelID)
                                } else {
                                    auditLedger?.recordStep(.toolCallExecuted(stepID: step.id, toolName: call.name, serverKey: call.serverKey, modelID: modelID, durationMs: durationMs), taskID: taskID, personalityID: effectivePersonality?.id ?? "unknown", modelID: modelID)
                                }

                                toolResults.append((call.name, toolResult))
                            }

                            // Build tool results context and send back to LLM
                            var toolContext = "\n=== TOOL RESULTS (round \(toolRound)) ===\n"
                            for (name, result) in toolResults {
                                toolContext += "Tool: \(name)\n"
                                toolContext += "Status: \(result.isError ? "ERROR" : "SUCCESS")\n"
                                toolContext += "Output: \(String(result.content.prefix(5000)))\n\n"
                            }
                            toolContext += "Continue with your task based on these tool results. Return your final response as JSON.\n"

                            let truncatedPrevious = String(finalOutput.prefix(3000))
                            let followUpPrompt = enrichedPromptBase + "\n\n=== PREVIOUS RESPONSE (round \(toolRound)) ===\n\(truncatedPrevious)\n\n\(toolContext)"

                            // Re-call LLM with tool results
                            if let followUpResult = try? await executor.execute(
                                prompt: followUpPrompt,
                                stepType: classifiedType,
                                preferred: preferred,
                                label: "step-\(step.stepNumber)-tool-round-\(toolRound)",
                                forceCloud: stepNeedsCloud
                            ) {
                                finalOutput = followUpResult.output
                            } else {
                                break
                            }
                        }
                    }

                    // Check for waiting state suggestion in LLM output
                    let waitingDetector = WaitingStateDetector()
                    if let detection = waitingDetector.detect(in: finalOutput) {
                        if let suggested = waitingDetector.buildWaitingState(from: detection) {
                            // Post suggestion as a question in task chat
                            let suggestionMsg = "I think this task is blocked — \(suggested.displayDescription). Should I mark it as waiting?"
                            postMessage(content: suggestionMsg, type: .question)

                            // Pause for human confirmation
                            let waitingTid = taskID
                            let taskDesc = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == waitingTid })
                            if let task = try? modelContext.fetch(taskDesc).first {
                                phase = .awaitingHuman
                                task.progress = .awaitingHuman
                                task.agentNotes = "Suggested waiting state: \(detection.type) - \(detection.name) - \(detection.reason)"
                                try? modelContext.save()
                                return
                            }
                        }
                    }

                    // Success — update step with results
                    step.status = .completed
                    step.completedAt = Date()
                    // Token usage will be set below with cost accounting

                    // Process structured output: write files + run commands
                    let stepResult = await processStepOutput(from: finalOutput, projectFolder: projectFolder, step: step)
                    
                    // Check if policy ask paused the pipeline
                    if isPaused {
                        return
                    }

                    if !stepResult.isEmpty {
                        // Store artifact paths
                        step.artifactPaths = stepResult.writtenFiles

                        // Check if any commands failed
                        let failedCommands = stepResult.commandResults.filter { !$0.succeeded }
                        if !failedCommands.isEmpty {
                            step.status = .failed
                            step.completedAt = nil
                            let failedNames = failedCommands.map { "`\($0.command)`" }.joined(separator: ", ")
                            step.errorMessage = "\(failedCommands.count) command(s) failed: \(failedNames)"
                            logger.warning("Step \(step.stepNumber) downgraded to failed: \(failedCommands.count) command(s) failed")
                        }

                        // Build human-readable output summary
                        var outputParts: [String] = []

                        if !stepResult.summary.isEmpty {
                            outputParts.append(stepResult.summary)
                        }

                        if !stepResult.commandResults.isEmpty {
                            let cmdLines = stepResult.commandResults.map { cmd in
                                let status = cmd.succeeded ? "✓" : "✗"
                                let preview = cmd.output.isEmpty ? "" : "\n    \(String(cmd.output.prefix(200)))"
                                return "  \(status) `\(cmd.command)`\(preview)"
                            }
                            outputParts.append("Commands:\n" + cmdLines.joined(separator: "\n"))
                        }

                        if !stepResult.writtenFiles.isEmpty {
                            let fileLines = stepResult.writtenFiles.map { "  • \($0)" }
                            outputParts.append("Files created (\(stepResult.writtenFiles.count)):\n" + fileLines.joined(separator: "\n"))
                            let projectName = URL(fileURLWithPath: projectFolder).lastPathComponent
                            postMessage(content: "Created \(stepResult.writtenFiles.count) file(s) in \(projectName.isEmpty ? "project" : projectName):\n" + stepResult.writtenFiles.map { "  → \($0)" }.joined(separator: "\n"), type: .status, timelineEvent: .artifact)
                        }

                        step.output = Self.truncate(outputParts.joined(separator: "\n\n"), limit: Self.maxStepOutputChars)
                    } else {
                        // No structured output parsed — store raw output as before
                        step.output = Self.truncate(finalOutput, limit: Self.maxStepOutputChars)
                    }

                    // Store confidence
                    step.rawConfidence = stepResult.isEmpty
                        ? ConfidenceExtractor.extract(from: finalOutput)
                        : stepResult.confidence

                    // Record cost/token usage (use cognitive record if available, otherwise from callResult)
                    let costCents: Int
                    let tokenUsage: APIProviderExecutor.TokenUsage
                    if let cognitiveRec = cognitiveRecord, usedCognitivePath {
                        let fromRecord = Int(cognitiveRec.estimatedCostCents)
                        if fromRecord > 0 {
                            costCents = fromRecord
                        } else {
                            costCents = TokenCost.estimateCents(
                                provider: currentProvider,
                                model: effectiveModel,
                                inputTokens: finalCallResult.usage.inputTokens,
                                outputTokens: finalCallResult.usage.outputTokens
                            )
                        }
                        tokenUsage = finalCallResult.usage
                    } else {
                        costCents = TokenCost.estimateCents(
                            provider: currentProvider,
                            model: effectiveModel,
                            inputTokens: finalCallResult.usage.inputTokens,
                            outputTokens: finalCallResult.usage.outputTokens
                        )
                        tokenUsage = finalCallResult.usage
                    }
                    step.estimatedCostCents = costCents
                    step.inputTokens = tokenUsage.inputTokens
                    step.outputTokens = tokenUsage.outputTokens
                    step.totalTokens = tokenUsage.totalTokens
                    try? modelContext.save()

                    circuitBreaker.recordSuccess()
                    costGuard.recordCost(taskID: taskID, cents: costCents)
                    recordTokenUsage(provider: currentProvider, usage: tokenUsage, label: "step-\(step.stepNumber)")
                    if let budgetService = budgetEnforcementService,
                       let personalityID = activePersonality?.id {
                        budgetService.recordSpend(personalityID: personalityID, cents: costCents)
                    }
                    auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: tokenUsage.inputTokens, outputTokens: tokenUsage.outputTokens, costCents: costCents, durationSeconds: step.startedAt.map { Date().timeIntervalSince($0) } ?? 0, rawConfidence: step.rawConfidence), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")

                    // Check token budget warning
                    if let monitor = tokenBudgetMonitor,
                       let budgetTask = try? modelContext.fetch(FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })).first {
                        if let alert = monitor.shouldWarn(for: taskID, estimatedTokens: budgetTask.estimatedTotalTokens, taskTitle: budgetTask.title) {
                            postMessage(content: "Token budget warning: \(Int(alert.utilizationPercent))% of estimate used (\(alert.actualTokens)/\(alert.estimatedTokens) tokens)", type: .status)
                        }
                    }

                    observer?.pipelineDidReceiveAPIResponse(provider: currentProvider, model: effectiveModel, responseTokens: tokenUsage.outputTokens, costCents: Double(costCents), durationMs: 0, truncatedOutput: String(finalOutput.prefix(500)), taskID: taskID)

                    // Dev-level message with API call details
                    let devContent = "\(currentProvider.label) [\(effectiveModel)] — \(tokenUsage.inputTokens) in / \(tokenUsage.outputTokens) out, $\(String(format: "%.4f", Double(costCents) / 100)) (attempts: \(finalCallResult.attemptCount))\(usedCognitivePath ? " [cognitive]" : "")\n\(String(finalOutput.prefix(200)))"
                    postMessage(content: devContent, type: .status, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber, isDev: true)

                    observer?.pipelineDidCompleteStep(step.title, index: step.stepNumber - 1, output: String(step.output.prefix(1000)), taskID: taskID)
                    observer?.pipelineDidRecordCost(taskCents: Double(costGuard.taskCosts[taskID] ?? 0), dailyCents: Double(costGuard.dailyCosts), taskID: taskID)

                    // -- Evidence collection --
                    let collectedEvidence = EvidenceCollector.collect(
                        writtenFiles: stepResult.writtenFiles,
                        commandResults: stepResult.commandResults.map { ($0.command, $0.exitCode, $0.output) },
                        projectFolder: projectFolder
                    )
                    step.evidence = collectedEvidence
                    try? modelContext.save()

                    // -- Verification gate --
                    if let verifier = stepVerifier {
                        let vResult = await verifier.verify(
                            stepInstruction: step.instruction,
                            stepOutput: step.output,
                            artifactPaths: step.artifactPaths,
                            commandResults: stepResult.commandResults,
                            evidence: collectedEvidence
                        )
                        let emoji: String
                        switch vResult.verdict {
                        case .pass: emoji = "✅"
                        case .warn: emoji = "⚠️"
                        case .fail: emoji = "❌"
                        }
                        let issuesSummary = vResult.issues.isEmpty ? "" : ": " + vResult.issues.joined(separator: "; ")
                        postMessage(content: "\(emoji) Verified by \(vResult.verifierModel) — \(vResult.verdict.rawValue)\(issuesSummary)", type: .verification, timelineEvent: .verification, provider: .ollama, model: vResult.verifierModel, stepNumber: step.stepNumber)

                        // Update DecisionRecord with StepVerifier results if available
                        if var record = cognitiveRecord {
                            let verifierOutcome: DecisionRecord.VerifierOutcome
                            switch vResult.verdict {
                            case .pass: verifierOutcome = .passed
                            case .warn: verifierOutcome = .ambiguous
                            case .fail: verifierOutcome = .failed
                            }
                            record = record.with(
                                qualityIssues: vResult.issues.isEmpty ? nil : vResult.issues,
                                qualitySource: record.qualitySource ?? "step-verifier",
                                verifierOutcome: verifierOutcome
                            )
                            cognitiveRecord = record
                        }

                        switch vResult.verdict {
                        case .pass:
                            // Run refinement evaluation before marking step done
                            let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)", cognitiveRecord: &cognitiveRecord)
                            if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                                modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true, stepVerifierVerdict: vResult.verdict.rawValue, refinementScore: step.refinementScore > 0 ? step.refinementScore : nil)
                                succeeded = true
                                break refinementLoop
                            } else {
                                // Refinement failed — re-execute with feedback
                                verificationCorrection = "REFINEMENT FEEDBACK: " + step.errorMessage
                                step.status = .running
                                step.completedAt = nil
                                logger.info("Step \(step.stepNumber) refinement failed — re-executing with feedback")
                                continue refinementLoop
                            }

                        case .warn:
                            step.errorMessage = "Verification warning: " + vResult.issues.joined(separator: "; ")
                            let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)", cognitiveRecord: &cognitiveRecord)
                            if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                postMessage(content: "Step \(step.stepNumber) completed (with warnings): \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                                modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true, stepVerifierVerdict: vResult.verdict.rawValue, refinementScore: step.refinementScore > 0 ? step.refinementScore : nil)
                                succeeded = true
                                break refinementLoop
                            } else {
                                verificationCorrection = "REFINEMENT FEEDBACK: " + step.errorMessage
                                step.status = .running
                                step.completedAt = nil
                                continue refinementLoop
                            }

                        case .fail:
                            // No retry loop in smart path — executor already retried internally
                            step.status = .failed
                            step.completedAt = nil
                            step.errorMessage = "Verification failed: " + vResult.issues.joined(separator: "; ")
                            try? modelContext.save()
                            modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: false, stepVerifierVerdict: vResult.verdict.rawValue)
                            // Inferred negative outcome for learning (Phase D)
                            let modelID = "\(currentProvider.label):\(effectiveModel)"
                            await outcomeTracker?.recordOutcome(taskID: taskID, modelID: modelID, roleSlug: "general", signal: .corrected, weight: 0.6, pipelinePhase: Phase.implement.rawValue)
                            break refinementLoop
                        }
                    } else {
                        // No verifier — run refinement directly
                        let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)", cognitiveRecord: &cognitiveRecord)
                        if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                            postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                            modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true, refinementScore: step.refinementScore > 0 ? step.refinementScore : nil)
                            succeeded = true
                            break refinementLoop
                        } else {
                            verificationCorrection = "REFINEMENT FEEDBACK: " + step.errorMessage
                            step.status = .running
                            step.completedAt = nil
                            continue refinementLoop
                        }
                    }
                } catch {
                    step.status = .failed
                    step.completedAt = nil
                    step.errorMessage = error.localizedDescription
                    try? modelContext.save()
                    circuitBreaker.recordFailure(highRisk: stepIsHighRisk)
                    observer?.pipelineDidFailStep(step.title, index: step.stepNumber - 1, error: error.localizedDescription, attempt: step.attemptCount, maxAttempts: maxRetries, taskID: taskID)
                    postMessage(content: "Step \(step.stepNumber) failed: \(error.localizedDescription)", type: .error, timelineEvent: .stepFailed)
                    break refinementLoop
                }
                } // end refinementLoop
            } else {
                // Legacy provider loop
                providerLoop: for (providerIndex, entry) in availableProviders.enumerated() {
                    let currentProvider = entry.provider
                    let currentAPIKey = entry.apiKey
                    // Each provider gets up to maxRetries attempts
                    var providerAttempts = 0

                    while providerAttempts < maxRetries {
                        providerAttempts += 1
                        step.attemptCount += 1
                        try? modelContext.save()

                        do {
                            let effectiveModel = step.model.isEmpty ? currentProvider.defaultModel : step.model

                            // Build enriched prompt with optional correction context
                            var enrichedPrompt = enrichedPromptBase
                            if let correction = verificationCorrection {
                                enrichedPrompt += "\n\nCORRECTION NEEDED: " + correction
                            }

                            let stepCallStart = Date()
                            var result: APIProviderExecutor.Result
                            /// Provider/model that produced `result` (cognitive may differ from loop `entry` on first legacy call).
                            var genProvider = currentProvider
                            var genModel = effectiveModel
                            var legacyUsedCognitivePath = false
                            var legacyCognitiveRecord: DecisionRecord?

                            if verificationCorrection == nil,
                               providerIndex == 0,
                               providerAttempts == 1,
                               let outcome = await attemptStepExecutionCognitiveFirstCall(
                                prompt: enrichedPrompt,
                                step: step,
                                allSteps: steps,
                                preferredProvider: currentProvider.rawValue,
                                preferredModel: effectiveModel,
                                runtimePath: .legacyProviderLoop
                               ) {
                                let cr = outcome.callResult
                                result = APIProviderExecutor.Result(output: cr.output, exitCode: 0, usage: cr.usage)
                                genProvider = cr.provider
                                genModel = cr.model
                                legacyUsedCognitivePath = true
                                legacyCognitiveRecord = outcome.decisionRecord
                                logger.info("AgentPipeline: Cognitive step execution (legacy path) via \(outcome.decisionRecord.chosenProvider):\(outcome.decisionRecord.chosenModel)")
                                observer?.pipelineDidSendAPIRequest(provider: genProvider, model: genModel, promptTokens: 0, taskID: taskID)
                            } else {
                                observer?.pipelineDidSendAPIRequest(provider: currentProvider, model: effectiveModel, promptTokens: 0, taskID: taskID)
                                result = try await APIProviderExecutor.execute(
                                    provider: currentProvider,
                                    prompt: enrichedPrompt,
                                    model: step.model.isEmpty ? nil : step.model,
                                    apiKey: currentAPIKey,
                                    outputPath: "",
                                    outputFormat: .plain,
                                    label: "step-\(step.stepNumber)-\(tid.uuidString.prefix(8))"
                                )
                            }
                            let stepCallDurationMs = Int(Date().timeIntervalSince(stepCallStart) * 1000)

                            if result.exitCode == 0 {
                                // g. Success
                                step.status = .completed
                                step.completedAt = Date()
                                step.inputTokens = result.usage.inputTokens
                                step.outputTokens = result.usage.outputTokens
                                step.totalTokens = result.usage.totalTokens

                                // Process structured output: write files + run commands
                                let stepResult = await processStepOutput(from: result.output, projectFolder: projectFolder, step: step)
                                
                                // Check if policy ask paused the pipeline
                                if isPaused {
                                    return
                                }

                                if !stepResult.isEmpty {
                                    // Store artifact paths
                                    step.artifactPaths = stepResult.writtenFiles

                                    // Check if any commands failed
                                    let failedCommands = stepResult.commandResults.filter { !$0.succeeded }
                                    if !failedCommands.isEmpty {
                                        step.status = .failed
                                        step.completedAt = nil
                                        let failedNames = failedCommands.map { "`\($0.command)`" }.joined(separator: ", ")
                                        step.errorMessage = "\(failedCommands.count) command(s) failed: \(failedNames)"
                                        logger.warning("Step \(step.stepNumber) downgraded to failed: \(failedCommands.count) command(s) failed")
                                    }

                                    // Build human-readable output summary
                                    var outputParts: [String] = []

                                    if !stepResult.summary.isEmpty {
                                        outputParts.append(stepResult.summary)
                                    }

                                    if !stepResult.commandResults.isEmpty {
                                        let cmdLines = stepResult.commandResults.map { cmd in
                                            let status = cmd.succeeded ? "✓" : "✗"
                                            let preview = cmd.output.isEmpty ? "" : "\n    \(String(cmd.output.prefix(200)))"
                                            return "  \(status) `\(cmd.command)`\(preview)"
                                        }
                                        outputParts.append("Commands:\n" + cmdLines.joined(separator: "\n"))
                                    }

                                    if !stepResult.writtenFiles.isEmpty {
                                        let fileLines = stepResult.writtenFiles.map { path in
                                            let url = URL(fileURLWithPath: path)
                                            return "  • \(url.lastPathComponent)"
                                        }
                                        outputParts.append("Files created (\(stepResult.writtenFiles.count)):\n" + fileLines.joined(separator: "\n"))
                                        postMessage(content: "Created \(stepResult.writtenFiles.count) file(s) in project", type: .status, timelineEvent: .artifact)
                                    }

                                    step.output = Self.truncate(outputParts.joined(separator: "\n\n"), limit: Self.maxStepOutputChars)
                                } else {
                                    // No structured output parsed — store raw output as before
                                    step.output = Self.truncate(result.output, limit: Self.maxStepOutputChars)
                                }

                                // Store confidence
                                step.rawConfidence = stepResult.isEmpty
                                    ? ConfidenceExtractor.extract(from: result.output)
                                    : stepResult.confidence

                                let costCents: Int
                                if legacyUsedCognitivePath, let legacyRec = legacyCognitiveRecord {
                                    let fromRecord = Int(legacyRec.estimatedCostCents)
                                    if fromRecord > 0 {
                                        costCents = fromRecord
                                    } else {
                                        costCents = TokenCost.estimateCents(
                                            provider: genProvider,
                                            model: genModel,
                                            inputTokens: result.usage.inputTokens,
                                            outputTokens: result.usage.outputTokens
                                        )
                                    }
                                } else {
                                    costCents = TokenCost.estimateCents(
                                        provider: genProvider,
                                        model: genModel,
                                        inputTokens: result.usage.inputTokens,
                                        outputTokens: result.usage.outputTokens
                                    )
                                }
                                step.estimatedCostCents = costCents
                                try? modelContext.save()

                                circuitBreaker.recordSuccess()
                                costGuard.recordCost(taskID: taskID, cents: costCents)
                                recordTokenUsage(provider: genProvider, usage: result.usage, label: "step-\(step.stepNumber)")
                                if let budgetService = budgetEnforcementService,
                                   let personalityID = activePersonality?.id {
                                    budgetService.recordSpend(personalityID: personalityID, cents: costCents)
                                }
                                auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens, costCents: costCents, durationSeconds: step.startedAt.map { Date().timeIntervalSince($0) } ?? 0, rawConfidence: step.rawConfidence), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(genProvider.label):\(genModel)")

                                // Check token budget warning
                                if let monitor = tokenBudgetMonitor,
                                   let budgetTask = try? modelContext.fetch(FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })).first {
                                    if let alert = monitor.shouldWarn(for: taskID, estimatedTokens: budgetTask.estimatedTotalTokens, taskTitle: budgetTask.title) {
                                        postMessage(content: "Token budget warning: \(Int(alert.utilizationPercent))% of estimate used (\(alert.actualTokens)/\(alert.estimatedTokens) tokens)", type: .status)
                                    }
                                }

                                observer?.pipelineDidReceiveAPIResponse(provider: genProvider, model: genModel, responseTokens: result.usage.outputTokens, costCents: Double(costCents), durationMs: stepCallDurationMs, truncatedOutput: String(result.output.prefix(500)), taskID: taskID)

                                // Dev-level message with API call details
                                let devContent = "\(genProvider.label) [\(genModel)] — \(result.usage.inputTokens) in / \(result.usage.outputTokens) out, \(stepCallDurationMs)ms, $\(String(format: "%.4f", Double(costCents) / 100))\(legacyUsedCognitivePath ? " [cognitive]" : "")\n\(String(result.output.prefix(200)))"
                                postMessage(content: devContent, type: .status, provider: genProvider, model: genModel, stepNumber: step.stepNumber, isDev: true)

                                observer?.pipelineDidCompleteStep(step.title, index: step.stepNumber - 1, output: String(step.output.prefix(1000)), taskID: taskID)
                                observer?.pipelineDidRecordCost(taskCents: Double(costGuard.taskCosts[taskID] ?? 0), dailyCents: Double(costGuard.dailyCosts), taskID: taskID)

                                // -- Evidence collection --
                                let collectedEvidence = EvidenceCollector.collect(
                                    writtenFiles: stepResult.writtenFiles,
                                    commandResults: stepResult.commandResults.map { ($0.command, $0.exitCode, $0.output) },
                                    projectFolder: projectFolder
                                )
                                step.evidence = collectedEvidence
                                try? modelContext.save()

                                // -- Verification gate --
                                if let verifier = stepVerifier {
                                    let vResult = await verifier.verify(
                                        stepInstruction: step.instruction,
                                        stepOutput: step.output,
                                        artifactPaths: step.artifactPaths,
                                        commandResults: stepResult.commandResults,
                                        evidence: collectedEvidence
                                    )
                                    let emoji: String
                                    switch vResult.verdict {
                                    case .pass: emoji = "✅"
                                    case .warn: emoji = "⚠️"
                                    case .fail: emoji = "❌"
                                    }
                                    let issuesSummary = vResult.issues.isEmpty ? "" : ": " + vResult.issues.joined(separator: "; ")
                                    postMessage(content: "\(emoji) Verified by \(vResult.verifierModel) — \(vResult.verdict.rawValue)\(issuesSummary)", type: .verification, timelineEvent: .verification, provider: .ollama, model: vResult.verifierModel, stepNumber: step.stepNumber)

                                    // Update DecisionRecord with StepVerifier results if available
                                    if var record = legacyCognitiveRecord {
                                        let verifierOutcome: DecisionRecord.VerifierOutcome
                                        switch vResult.verdict {
                                        case .pass: verifierOutcome = .passed
                                        case .warn: verifierOutcome = .ambiguous
                                        case .fail: verifierOutcome = .failed
                                        }
                                        record = record.with(
                                            qualityIssues: vResult.issues.isEmpty ? nil : vResult.issues,
                                            qualitySource: record.qualitySource ?? "step-verifier",
                                            verifierOutcome: verifierOutcome
                                        )
                                        legacyCognitiveRecord = record
                                    }

                                    switch vResult.verdict {
                                    case .pass:
                                        // Run refinement evaluation before marking step done
                                        let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(genProvider.label):\(genModel)", cognitiveRecord: &legacyCognitiveRecord)
                                        if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                            postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: genProvider, model: genModel, stepNumber: step.stepNumber)
                                            modelRouter?.recordOutcome(stepProvider: genProvider, stepModel: genModel, taskType: "general", succeeded: true, stepVerifierVerdict: vResult.verdict.rawValue, refinementScore: step.refinementScore > 0 ? step.refinementScore : nil)
                                            succeeded = true
                                            break providerLoop
                                        } else {
                                            verificationCorrection = "REFINEMENT FEEDBACK: " + step.errorMessage
                                            step.status = .running
                                            step.completedAt = nil
                                            continue // retry inner while loop
                                        }

                                    case .warn:
                                        step.errorMessage = "Verification warning: " + vResult.issues.joined(separator: "; ")
                                        let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(genProvider.label):\(genModel)", cognitiveRecord: &legacyCognitiveRecord)
                                        if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                            postMessage(content: "Step \(step.stepNumber) completed (with warnings): \(step.title)", type: .status, timelineEvent: .stepComplete, provider: genProvider, model: genModel, stepNumber: step.stepNumber)
                                            modelRouter?.recordOutcome(stepProvider: genProvider, stepModel: genModel, taskType: "general", succeeded: true, stepVerifierVerdict: vResult.verdict.rawValue, refinementScore: step.refinementScore > 0 ? step.refinementScore : nil)
                                            succeeded = true
                                            break providerLoop
                                        } else {
                                            verificationCorrection = "REFINEMENT FEEDBACK: " + step.errorMessage
                                            step.status = .running
                                            step.completedAt = nil
                                            continue
                                        }

                                    case .fail:
                                        if providerAttempts < maxRetries {
                                            // Retry with correction context
                                            verificationCorrection = "Verification FAILED. Issues: " + vResult.issues.joined(separator: "; ") + ". Please fix these issues and regenerate the output."
                                            step.status = .running
                                            step.completedAt = nil
                                            logger.info("Step \(step.stepNumber) verification failed — retrying (attempt \(providerAttempts)/\(maxRetries))")
                                            postMessage(content: "Verification failed — retrying step \(step.stepNumber) with corrections...", type: .status)
                                            continue // retry inner while loop
                                        } else {
                                            // Retries exhausted
                                            step.status = .failed
                                            step.completedAt = nil
                                            step.errorMessage = "Verification failed after \(maxRetries) attempts: " + vResult.issues.joined(separator: "; ")
                                            try? modelContext.save()
                                            modelRouter?.recordOutcome(stepProvider: genProvider, stepModel: genModel, taskType: "general", succeeded: false, stepVerifierVerdict: vResult.verdict.rawValue)
                                            // Inferred negative outcome for learning (Phase D)
                                            let modelID = "\(genProvider.label):\(genModel)"
                                            await outcomeTracker?.recordOutcome(taskID: taskID, modelID: modelID, roleSlug: "general", signal: .corrected, weight: 0.6, pipelinePhase: Phase.implement.rawValue)
                                            break providerLoop
                                        }
                                    }
                                } else {
                                    // No verifier — still run refinement if verify role available
                                    let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(genProvider.label):\(genModel)", cognitiveRecord: &legacyCognitiveRecord)
                                    if !refinementPassed && step.refinementAttempts < step.maxRefinementIterations {
                                        verificationCorrection = "REFINEMENT FEEDBACK: " + step.errorMessage
                                        step.status = .running
                                        step.completedAt = nil
                                        continue
                                    }
                                    postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: genProvider, model: genModel, stepNumber: step.stepNumber)
                                    modelRouter?.recordOutcome(stepProvider: genProvider, stepModel: genModel, taskType: "general", succeeded: true, refinementScore: step.refinementScore > 0 ? step.refinementScore : nil)
                                    succeeded = true
                                    break providerLoop
                                }
                            } else {
                                // Non-zero exit — check if it's a quota/rate-limit error that should trigger fallback
                                let errorText = result.output.lowercased()
                                let isQuotaOrRateLimit = errorText.contains("quota") ||
                                    errorText.contains("rate") ||
                                    errorText.contains("limit") ||
                                    errorText.contains("429") ||
                                    errorText.contains("exceeded") ||
                                    errorText.contains("billing")

                                step.errorMessage = result.output
                                circuitBreaker.recordFailure(highRisk: stepIsHighRisk)
                                observer?.pipelineDidReceiveAPIResponse(provider: currentProvider, model: effectiveModel, responseTokens: result.usage.outputTokens, costCents: 0, durationMs: stepCallDurationMs, truncatedOutput: String(result.output.prefix(500)), taskID: taskID)
                                observer?.pipelineDidFailStep(step.title, index: step.stepNumber - 1, error: result.output, attempt: step.attemptCount, maxAttempts: maxRetries * availableProviders.count, taskID: taskID)

                                // If quota/rate-limit error, immediately fall over to next provider
                                if isQuotaOrRateLimit && providerIndex + 1 < availableProviders.count {
                                    let nextProvider = availableProviders[providerIndex + 1].provider
                                    logger.info("Provider \(currentProvider.label) hit rate limit/quota — falling over to \(nextProvider.label)")
                                    postMessage(content: "\(currentProvider.label) unavailable (quota/rate limit) — trying \(nextProvider.label)...", type: .status)
                                    continue providerLoop
                                }
                            }
                        } catch {
                            let errorText = error.localizedDescription.lowercased()
                            let isQuotaOrRateLimit = errorText.contains("quota") ||
                                errorText.contains("rate") ||
                                errorText.contains("limit") ||
                                errorText.contains("429") ||
                                errorText.contains("exceeded") ||
                                errorText.contains("billing") ||
                                errorText.contains("http 429") ||
                                errorText.contains("http 503")

                            step.errorMessage = error.localizedDescription
                            circuitBreaker.recordFailure(highRisk: stepIsHighRisk)
                            observer?.pipelineDidFailStep(step.title, index: step.stepNumber - 1, error: error.localizedDescription, attempt: step.attemptCount, maxAttempts: maxRetries * availableProviders.count, taskID: taskID)
                            logger.warning("Step \(step.stepNumber) attempt \(step.attemptCount) failed with \(currentProvider.label): \(error.localizedDescription)")

                            // Fall over to next provider on quota/rate-limit errors
                            if isQuotaOrRateLimit && providerIndex + 1 < availableProviders.count {
                                let nextProvider = availableProviders[providerIndex + 1].provider
                                logger.info("Provider \(currentProvider.label) threw rate limit/quota error — falling over to \(nextProvider.label)")
                                postMessage(content: "\(currentProvider.label) unavailable — trying \(nextProvider.label)...", type: .status)
                                auditLedger?.recordStep(.modelFallback(stepID: step.id, fromModel: "\(currentProvider.label):\(step.model)", toModel: "\(nextProvider.label):\(step.model)", reason: "rate limit/quota"), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(nextProvider.label):\(step.model)")
                                continue providerLoop
                            }
                        }

                        // h. Retry same provider with exponential backoff if attempts remain
                        if providerAttempts < maxRetries {
                            let backoffSeconds = UInt64(pow(2.0, Double(providerAttempts - 1)))
                            try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                        }
                    }
                }
            }

            if !succeeded {
                // i. All providers and retries exhausted
                step.status = .failed
                step.completedAt = Date()
                try? modelContext.save()
                auditLedger?.recordStep(.stepFailed(stepID: step.id, error: step.errorMessage ?? "All providers exhausted", attemptNumber: step.attemptCount), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "")
                modelRouter?.recordOutcome(stepProvider: availableProviders.first?.provider ?? .gemini, stepModel: step.model, taskType: "general", succeeded: false)

                let questionContent = "Step \(step.stepNumber) '\(step.title)' failed after trying all available providers. Last error: \(step.errorMessage ?? "Unknown"). How should I proceed?"
                let msg = TaskMessage(taskID: taskID, content: questionContent, sender: .ai, messageType: .question)
                msg.awaitingReply = true
                modelContext.insert(msg)
                try? modelContext.save()

                questionRouter.ask(taskID: taskID, messageID: msg.id, content: questionContent)
                isPaused = true
                postMessage(content: "Pipeline paused — step \(step.stepNumber) needs human help", type: .status)
                return
            }

            // Flush SwiftData change tracking after each step to reduce memory pressure
            modelContext.processPendingChanges()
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

        // 3. Collect outputs and artifact paths (full output, no truncation)
        var allOutputs: [String] = []
        var allArtifacts: [String] = []
        for step in completedSteps {
            if !step.output.isEmpty {
                allOutputs.append("**Step \(step.stepNumber) — \(step.title)**\n\(step.output)")
            }
            allArtifacts.append(contentsOf: step.artifactPaths)
        }

        // 4. Build completion summary with full step output + created files
        let taskTitle = task?.title ?? "Unknown task"
        var summaryParts = [
            "Task complete! \(completedSteps.count) step(s) executed.\n",
        ] + allOutputs

        // Surface created files prominently — show FULL paths so user knows where to find them
        if !allArtifacts.isEmpty {
            let fileList = allArtifacts.map { path in
                "  • \(path)"
            }.joined(separator: "\n")
            summaryParts.append("\n**Files Created (\(allArtifacts.count)):**\n\(fileList)")
        }

        let summaryContent = summaryParts.joined(separator: "\n\n")

        // 4b. Verify deliverables exist on disk
        var missingDeliverables: [String] = []
        if let spec = task?.taskSpec {
            for deliverable in spec.deliverables {
                // Check if deliverable mentions a folder or file
                let lower = deliverable.lowercased()
                if lower.contains("folder") || lower.contains("directory") {
                    // Extract folder name in quotes or after "named"
                    if let match = deliverable.range(of: "'[^']+'", options: .regularExpression) {
                        let folderName = String(deliverable[match]).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                        // Check if any artifact path contains this folder
                        let folderExists = allArtifacts.contains { $0.contains(folderName) } ||
                            FileManager.default.fileExists(atPath: (task?.project?.localFolderPath ?? "") + "/" + folderName)
                        if !folderExists {
                            missingDeliverables.append(deliverable)
                        }
                    }
                } else if lower.contains("image") || lower.contains("file") || lower.contains("comic") || lower.contains("photo") {
                    // For file-based deliverables, check if any artifacts match
                    if allArtifacts.isEmpty {
                        missingDeliverables.append(deliverable)
                    }
                }
            }
        }

        if !missingDeliverables.isEmpty {
            let warningContent = "⚠️ Some deliverables may be missing:\n" + missingDeliverables.map { "- \($0)" }.joined(separator: "\n")
            postMessage(content: warningContent, type: .verification)

            // Block completion — set task back to inProgress for retry
            task?.progressRaw = TaskProgress.inProgress.rawValue
            try? modelContext.save()
            logger.warning("Deliverable check failed — task not marked complete")
            return  // Do not proceed to awaitingReview
        }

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

        // Notify scheduler for waiting-on-task unblock (awaitingReview counts as pipeline-complete)
        if let taskID = task?.id {
            NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": taskID])
        }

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

    // MARK: - Parallel Subtask Synthesis

    /// Called when parent pipeline resumes after all subtasks complete.
    func synthesizeSubtaskResults() async {
        logger.info("Synthesizing subtask results for parent task \(self.taskID)")

        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        guard let parentTask = try? modelContext.fetch(taskDescriptor).first else {
            logger.error("Parent task not found for synthesis: \(self.taskID)")
            phase = .failed
            return
        }

        let childIDs = parentTask.childTaskIDs
        var childSummaries: [String] = []
        var completedCount = 0
        var failedCount = 0

        for childID in childIDs {
            let childDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == childID })
            guard let child = try? modelContext.fetch(childDescriptor).first else { continue }

            if child.progress == .done || child.progress == .awaitingReview {
                completedCount += 1
                let msgDescriptor = FetchDescriptor<TaskMessage>(
                    predicate: #Predicate { $0.taskID == childID && $0.messageTypeRaw == "summary" },
                    sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
                )
                if let summaryMsg = try? modelContext.fetch(msgDescriptor).first {
                    childSummaries.append("### \(child.title)\n\(summaryMsg.content)")
                } else {
                    childSummaries.append("### \(child.title)\n(Completed — no summary available)")
                }
            } else {
                failedCount += 1
                childSummaries.append("### \(child.title)\n**FAILED** — this workstream did not complete successfully.")
            }
        }

        let synthesisInput = childSummaries.joined(separator: "\n\n---\n\n")
        let synthesisPrompt = """
        You are synthesizing the results of \(childIDs.count) parallel subtasks into a coherent deliverable.
        The parent task was: \(parentTask.title)

        \(completedCount) subtask(s) completed successfully. \(failedCount) subtask(s) failed.

        === SUBTASK RESULTS ===
        \(synthesisInput)

        Produce a unified summary that:
        1. Integrates the findings from all completed subtasks
        2. Notes any gaps from failed subtasks
        3. Provides actionable next steps if applicable

        Be concise but thorough.
        """

        var synthesisOutput = "Synthesis of \(completedCount) completed subtask(s):\n\n" + synthesisInput
        if let executor = fallbackExecutor {
            do {
                let result = try await executor.execute(
                    prompt: synthesisPrompt,
                    stepType: .simple,
                    label: "synthesis-\(tid.uuidString.prefix(8))"
                )
                if !result.output.isEmpty {
                    synthesisOutput = result.output
                }
                let costCents = TokenCost.estimateCents(
                    provider: result.provider, model: result.model,
                    inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens
                )
                costGuard.recordCost(taskID: taskID, cents: costCents)
                recordTokenUsage(provider: result.provider, usage: result.usage, label: "synthesis")
            } catch {
                logger.warning("Synthesis LLM call failed, using raw concatenation: \(error)")
            }
        }

        let msg = TaskMessage(taskID: taskID, content: synthesisOutput, sender: .ai, messageType: .summary)
        modelContext.insert(msg)
        try? modelContext.save()

        auditLedger?.record(
            .synthesisCompleted(parentTaskID: taskID, childResults: completedCount, failedCount: failedCount),
            taskID: taskID,
            personalityID: activePersonality?.id,
            modelID: nil,
            parentTaskID: nil
        )

        if failedCount == childIDs.count {
            phase = .failed
            postMessage(content: "All \(failedCount) subtasks failed.", type: .error, timelineEvent: .error)
            auditLedger?.record(
                .taskFailed(reason: "All \(failedCount) parallel subtasks failed"),
                taskID: taskID, personalityID: activePersonality?.id, modelID: nil
            )
        } else {
            phase = .completed
            parentTask.progress = .awaitingReview
            postMessage(content: "Synthesized results from \(completedCount)/\(childIDs.count) subtasks.", type: .status, timelineEvent: .phaseTransition)
        }
        try? modelContext.save()

        NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": taskID])
    }

    // MARK: - Refinement Loop

    /// Runs the refinement evaluation loop on a completed step.
    /// Uses a different model + verify-role system prompt to score the output.
    /// Returns true if the step passed (or refinement was skipped), false if it needs re-execution.
    /// When false, the step's errorMessage contains the evaluator's feedback for re-execution.
    private func runRefinementLoop(
        step: AgentStep,
        producerModelID: String,
        cognitiveRecord: inout DecisionRecord?
    ) async -> Bool {
        // Skip if no verify role available (no role-aware evaluation possible)
        guard let verifyRole = roleForPhase("verify") else {
            logger.info("No verify role assigned — skipping refinement for step \(step.stepNumber)")
            return true
        }

        // Skip if already exhausted refinement iterations
        guard step.refinementAttempts < step.maxRefinementIterations else {
            logger.info("Step \(step.stepNumber) exhausted refinement iterations (\(step.refinementAttempts)/\(step.maxRefinementIterations))")
            return true
        }

        let evaluator = RefinementEvaluator(
            roleSystemPrompt: verifyRole.systemPrompt,
            roleName: verifyRole.name,
            threshold: 0.7
        )

        let evaluation = await evaluator.evaluate(
            stepInstruction: step.instruction,
            stepOutput: step.output,
            producerModelID: producerModelID,
            ollamaService: fallbackExecutor?.ollamaService,
            fallbackExecutor: fallbackExecutor
        )

        step.refinementAttempts += 1
        step.refinementScore = evaluation.score
        step.evaluatorModelID = evaluation.evaluatorModel

        // Record audit event
        auditLedger?.recordStep(
            .refinementEvaluated(
                stepID: step.id,
                attempt: step.refinementAttempts,
                evaluatorModelID: evaluation.evaluatorModel,
                score: evaluation.score,
                passed: evaluation.passed,
                producerModelID: producerModelID
            ),
            taskID: taskID,
            personalityID: activePersonality?.id ?? "unknown",
            modelID: evaluation.evaluatorModel,
            parentTaskID: parentTaskID
        )

        // Set rawConfidence to evaluator's score
        step.rawConfidence = evaluation.score
        // Fill calibratedConfidence from matrix data if available
        if let selector = calibratedModelSelector,
           let implementRole = roleForPhase("implement"),
           let projectSlug = fetchProjectSlug() {
            let calibrated = await selector.calibratedConfidence(
                modelID: producerModelID,
                roleSlug: implementRole.slug,
                projectScope: projectSlug
            )
            if let c = calibrated {
                step.calibratedConfidence = c
            }
        }

        // Update DecisionRecord with refinement score and confidence (trace normalization)
        if var record = cognitiveRecord {
            record = record.with(
                refinementScore: evaluation.score,
                qualitySource: record.qualitySource ?? "refinement-evaluator",
                confidence: evaluation.score,
                confidenceSource: DecisionRecord.confidenceSourceRefinementEvaluator
            )
            cognitiveRecord = record
        }

        if evaluation.passed {
            postMessage(
                content: "✅ Refinement eval by \(evaluation.evaluatorModel): \(String(format: "%.0f%%", evaluation.score * 100)) — passed",
                type: .verification,
                stepNumber: step.stepNumber
            )
            try? modelContext.save()
            return true
        } else {
            // Below threshold — set up for re-execution
            step.errorMessage = "Refinement feedback (\(evaluation.evaluatorModel), \(String(format: "%.0f%%", evaluation.score * 100))): \(evaluation.feedback)"
            postMessage(
                content: "🔄 Refinement eval by \(evaluation.evaluatorModel): \(String(format: "%.0f%%", evaluation.score * 100)) — refining (attempt \(step.refinementAttempts)/\(step.maxRefinementIterations))",
                type: .verification,
                stepNumber: step.stepNumber
            )
            try? modelContext.save()
            return false
        }
    }

    // MARK: - Agent Role Lookup

    /// Finds the active AgentRole whose pipelinePhases include the given phase string.
    /// Returns nil if no role matches or roleModelContext is not set.
    func roleForPhase(_ phase: String) -> AgentRole? {
        guard let ctx = roleModelContext else { return nil }

        // 1. Check StaffingPlan assignment for this phase
        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        if let task = try? ctx.fetch(taskDescriptor).first,
           let plan = task.staffingPlan,
           let assignment = plan.assignments.first(where: { $0.phase == phase }) {
            let slug = assignment.roleSlug
            let roleDescriptor = FetchDescriptor<AgentRole>(
                predicate: #Predicate<AgentRole> { $0.slug == slug && $0.isActive == true }
            )
            if let role = try? ctx.fetch(roleDescriptor).first {
                return role
            }
        }

        // 2. Fall back to existing deterministic selection
        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true },
            sortBy: [SortDescriptor(\.slug)]
        )
        guard let roles = try? ctx.fetch(descriptor) else { return nil }
        return roles.first { $0.pipelinePhases.contains(phase) }
    }

    /// Fetch the project slug for the current task, for calibration scoping.
    private func fetchProjectSlug() -> String? {
        let tid = taskID
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> { $0.id == tid }
        )
        let task = (try? modelContext.fetch(descriptor))?.first
        // NOTE: This normalization (lowercase + strip spaces) must match the normalization used
        // when CalibrationMatrix entries are written (see RoleCalibrationEngine.rebuildCalibrationMatrix).
        // Mismatches will silently return nil and skip calibrated routing.
        // Project has no slug field — derive it from name (matches AgentPipeline pattern)
        return task?.project?.name.lowercased().replacingOccurrences(of: " ", with: "")
    }

    // MARK: - Per-Step Personality Assignment

    /// Matches the best personality for a step based on its content and the step type.
    /// Returns the matched personality and whether this step genuinely needs cloud access.
    private func matchPersonality(for step: AgentStep) -> (personality: AgentPersonality?, needsCloud: Bool) {
        let title = step.title.lowercased()
        let instruction = step.instruction.lowercased()
        let combined = title + " " + instruction

        // 1. Determine if this step genuinely needs cloud access
        let needsCloud = Self.stepNeedsCloud(combined)

        // 2. If no registry, fall back to activePersonality
        guard let registry = personalityRegistry else {
            return (activePersonality, needsCloud)
        }

        // 3. Match step content to personality category
        let targetCategory: PersonalityCategory? = {
            // Research/investigation steps
            if combined.contains("research") || combined.contains("investigate") || combined.contains("analyze")
                || combined.contains("find") || combined.contains("gather") || combined.contains("survey") {
                return .research
            }
            // Writing/creative steps
            if combined.contains("write") || combined.contains("draft") || combined.contains("article")
                || combined.contains("content") || combined.contains("story") || combined.contains("copy")
                || combined.contains("blog") || combined.contains("report") || combined.contains("document") {
                return .ideation
            }
            // Code/engineering steps
            if combined.contains("code") || combined.contains("implement") || combined.contains("build")
                || combined.contains("script") || combined.contains("develop") || combined.contains("program")
                || combined.contains("test") || combined.contains("deploy") || combined.contains("configure") {
                return .engineering
            }
            // Planning/strategy steps
            if combined.contains("plan") || combined.contains("strateg") || combined.contains("budget")
                || combined.contains("schedule") || combined.contains("priorit") || combined.contains("roadmap") {
                return .strategy
            }
            // Review/quality steps
            if combined.contains("review") || combined.contains("check") || combined.contains("verify")
                || combined.contains("audit") || combined.contains("validate") || combined.contains("quality") {
                return .qualityControl
            }
            return nil
        }()

        // 4. Get candidates from the matched category (or all enabled if no match)
        let candidates: [AgentPersonality]
        if let category = targetCategory {
            candidates = registry.enabledPersonalities.filter { $0.category == category }
        } else {
            candidates = registry.enabledPersonalities
        }

        guard !candidates.isEmpty else {
            return (activePersonality, needsCloud)
        }

        // 5. Prefer calibrated personalities — pick the one with the highest calibration score
        if let calibration = calibrationEngine {
            let scored = candidates.compactMap { personality -> (AgentPersonality, Int)? in
                guard let scores = calibration.scores(for: personality.id).first else { return nil }
                return (personality, scores.score)
            }.sorted { $0.1 > $1.1 }

            if let best = scored.first {
                return (best.0, needsCloud)
            }
        }

        // 6. Fall back to highest-confidence personality in category
        let bestByConfidence = candidates.sorted { $0.confidence > $1.confidence }.first
        return (bestByConfidence ?? activePersonality, needsCloud)
    }

    /// Determines if a step genuinely requires cloud API access.
    /// Cloud is needed for: current events, web research, real-time data.
    /// Everything else should be handled by the local team.
    private static func stepNeedsCloud(_ content: String) -> Bool {
        let cloudIndicators = [
            // Current events / time-sensitive
            "current event", "latest news", "recent development", "today's", "breaking",
            "up to date", "up-to-date", "real-time", "realtime", "live data",
            // Web research
            "search the web", "look up online", "find online", "web search",
            "search for", "google", "browse",
            // External APIs / services
            "external api", "third-party", "third party", "api call",
            "fetch from", "download from",
            // Knowledge cutoff concerns
            "after 202", "in 2025", "in 2026", "recent version",
        ]
        return cloudIndicators.contains { content.contains($0) }
    }

    // MARK: - Provider Resolution

    /// Builds an ordered list of available LLM providers with valid API keys.
    /// Used by investigate, decompose, and execute phases for provider fallback.
    static func resolveProviders() -> [(provider: LLMProvider, apiKey: String)] {
        var available: [(provider: LLMProvider, apiKey: String)] = []

        // Include local Ollama models (free, no API key needed)
        // Check if Ollama is reachable by attempting a quick URL check
        // Note: This is a static method, so we can't access instance ollamaService.
        // Instead, add Ollama with empty key — APIProviderExecutor handles it directly.
        // The executor will fail gracefully if Ollama isn't running.
        available.append((.ollama, ""))

        // Cloud providers
        let providerOrder: [(LLMProvider, KeychainHelper.Key)] = [
            (.gemini, .geminiAPIKey),
            (.openai, .openaiAPIKey),
            (.grok, .grokAPIKey),
        ]

        for (provider, keychainKey) in providerOrder {
            if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                available.append((provider, key))
            }
        }
        return available
    }

    // MARK: - Policy Decision Record Creation

    /// Create and persist a DecisionRecord for a policy evaluation failure (fallback to allowlist-only).
    private func createPolicyFailureRecord(
        command: String,
        step: AgentStep,
        error: String
    ) async {
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: command,
            chosenProvider: "policy-engine",
            chosenModel: "",
            confidence: 0.0,
            reasoningSummary: "Policy evaluation failed, fallback to allowlist-only: \(error)",
            confidenceSource: "policy",
            safetyOutcome: .bypassed,
            policyDecision: "unavailable",
            policyReason: "Policy evaluation failed: \(error)",
            executionOutcome: .succeeded,  // Command may proceed via allowlist
            affectedResourceIDs: ["step:\(step.id.uuidString)", "task:\(taskID.uuidString)"],
            errorDetail: "Policy evaluation failure: \(error)"
        )
        
        // Persist via DecisionPersistence
        await MainActor.run {
            let persistence = DecisionPersistence(modelContext: modelContext)
            persistence.modelLearningService = modelRouter?.learningService
            let shouldPersist = persistence.shouldPersist(record)
            let recordWithPersist = record.with(shouldPersist: shouldPersist)
            Task {
                await persistence.persist(recordWithPersist)
            }
        }
    }

    /// Create and persist a DecisionRecord for a policy decision at command execution boundary.
    private func createPolicyDecisionRecord(
        command: String,
        step: AgentStep,
        policyDecision: PolicyDecision,
        outcome: DecisionRecord.ExecutionOutcome
    ) async {
        let safetyOutcome: DecisionRecord.SafetyOutcome
        switch policyDecision.decision {
        case "deny": safetyOutcome = .denied
        case "ask": safetyOutcome = .asked
        default: safetyOutcome = .bypassed
        }
        
        // Map risk level to confidence (0.0-1.0 scale)
        let confidence: Double
        switch policyDecision.riskLevel?.lowercased() {
        case "low": confidence = 0.8
        case "medium": confidence = 0.5
        case "high": confidence = 0.3
        case "critical": confidence = 0.1
        default: confidence = 0.5
        }
        
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: command,
            chosenProvider: "policy-engine",
            chosenModel: "",
            confidence: confidence,
            reasoningSummary: "Policy decision: \(policyDecision.decision) — \(policyDecision.reason ?? "no reason provided")",
            confidenceSource: "policy",
            safetyOutcome: safetyOutcome,
            policyDecision: policyDecision.decision,
            policyReason: policyDecision.reason,
            executionOutcome: outcome,
            affectedResourceIDs: ["step:\(step.id.uuidString)", "task:\(taskID.uuidString)"],
            errorDetail: policyDecision.decision == "deny" ? "Command blocked by policy" : nil
        )
        
        // Persist via DecisionPersistence (create temporary instance since we're not @MainActor)
        await MainActor.run {
            let persistence = DecisionPersistence(modelContext: modelContext)
            persistence.modelLearningService = modelRouter?.learningService
            let shouldPersist = persistence.shouldPersist(record)
            let recordWithPersist = record.with(shouldPersist: shouldPersist)
            Task {
                await persistence.persist(recordWithPersist)
            }
        }
    }

    // MARK: - Step execution cognitive first call (v1.6)

    private struct StepExecutionCognitiveFirstCallOutcome {
        let callResult: FallbackChainExecutor.CallResult
        let decisionRecord: DecisionRecord
    }

    /// Bounded cognitive attempt for the first main step generation call (`verificationCorrection` must be nil; caller enforces).
    private func attemptStepExecutionCognitiveFirstCall(
        prompt: String,
        step: AgentStep,
        allSteps: [AgentStep],
        preferredProvider: String?,
        preferredModel: String?,
        runtimePath: CognitiveEngine.StepExecutionRuntimeFirstCallPath
    ) async -> StepExecutionCognitiveFirstCallOutcome? {
        guard let cognitiveEngine else { return nil }
        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        guard let task = try? modelContext.fetch(taskDescriptor).first else { return nil }

        let previousStepsForContext = allSteps.filter { $0.stepNumber < step.stepNumber && $0.status == .completed }
        let previousStepSummaries = previousStepsForContext.map { prev in
            let summary = prev.output.isEmpty ? "(no output)" : String(prev.output.prefix(500))
            return "Step \(prev.stepNumber) (\(prev.title)): \(summary)"
        }

        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == tid },
            sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
        )
        let recentMessages = (try? modelContext.fetch(msgDescriptor))?.prefix(6).map { "[\($0.sender.rawValue)] \($0.content)" } ?? []

        let attachmentPaths = task.intakeAttachmentPaths
        let attachmentSummaries = attachmentPaths.map { path in
            let url = URL(fileURLWithPath: path)
            return url.lastPathComponent
        }

        var intelSnippets: [String] = []
        if let intelService, let project = task.project, let intel = intelService.intel(for: project) {
            intelSnippets.append(intelService.contextSummary(for: project))
            if !intel.architecture.modules.isEmpty {
                let moduleList = intel.architecture.modules.prefix(3).map { "\($0.name) (\($0.path))" }
                intelSnippets.append(contentsOf: moduleList)
            }
        }

        let stepContext = ContextBuilder.buildFromStepExecution(
            taskTitle: task.title,
            projectName: task.project?.name,
            projectID: task.project?.id,
            stepTitle: step.title,
            stepInstruction: step.instruction,
            stepNumber: step.stepNumber,
            executionType: step.executionType,
            previousStepSummaries: previousStepSummaries,
            taskSpecSummary: task.taskSpec?.contextSummary,
            taskSuccessCriteria: task.taskSpec?.successCriteria ?? [],
            recentTaskMessages: recentMessages,
            attachmentSummaries: attachmentSummaries,
            projectIntelSnippets: intelSnippets
        )

        // Classify step for step-aware routing (brain unification Phase A)
        let stepType: ModelRouter.StepType? = {
            let title = step.title.lowercased()
            let instruction = step.instruction.lowercased()
            let combined = "\(title) \(instruction)"
            if combined.contains("write") || combined.contains("draft") || combined.contains("article") || combined.contains("content") || combined.contains("document") {
                return .writing
            }
            if combined.contains("research") || combined.contains("analyz") || combined.contains("review") || combined.contains("investigat") || combined.contains("evaluat") {
                return .analysis
            }
            if combined.contains("code") || combined.contains("implement") || combined.contains("build") || combined.contains("script") || combined.contains("function") || combined.contains("class") {
                return .code
            }
            if combined.contains("data") || combined.contains("download") || combined.contains("fetch") || combined.contains("image") || combined.contains("graphic") || combined.contains("file") {
                return .data
            }
            return .simple
        }()
        
        let stepComplexity: ModelRouter.StepComplexity? = {
            let instructionLength = step.instruction.count
            let hasMultipleParts = step.instruction.components(separatedBy: ".").count > 3
            let hasComplexKeywords = step.instruction.lowercased().contains("complex") || 
                                     step.instruction.lowercased().contains("multiple") ||
                                     step.instruction.lowercased().contains("integrate") ||
                                     step.instruction.lowercased().contains("refactor")
            
            if instructionLength > 500 || hasComplexKeywords {
                return .high
            } else if instructionLength > 200 || hasMultipleParts {
                return .medium
            } else {
                return .low
            }
        }()
        
        // Get personality ID if available (from activePersonality, not task)
        let personalityID: String? = activePersonality?.id
        
        let (output, record) = await cognitiveEngine.processTaskPipelineStepExecution(
            prompt: prompt,
            context: stepContext,
            stepNumber: step.stepNumber,
            stepTitle: step.title,
            preferredProvider: preferredProvider,
            preferredModel: preferredModel,
            affectedTaskID: taskID,
            affectedStepID: step.id,
            legacyPreferredProvider: preferredProvider,
            legacyPreferredModel: preferredModel,
            firstCallRuntimePath: runtimePath,
            stepType: stepType,
            stepComplexity: stepComplexity,
            personalityID: personalityID
        )
        guard !output.isEmpty else { return nil }

        let totalTokens = record.actualTokensUsed ?? 0
        let estimatedInputTokens = max(1000, totalTokens * 2 / 3)
        let estimatedOutputTokens = max(output.count / 4, totalTokens > 0 ? totalTokens - estimatedInputTokens : 500)
        let usage = APIProviderExecutor.TokenUsage(
            inputTokens: totalTokens > 0 ? estimatedInputTokens : estimatedInputTokens,
            outputTokens: totalTokens > 0 ? (totalTokens - estimatedInputTokens) : estimatedOutputTokens,
            totalTokens: totalTokens > 0 ? totalTokens : (estimatedInputTokens + estimatedOutputTokens)
        )

        var cognitiveProvider: LLMProvider = .gemini
        if let providerRaw = LLMProvider(rawValue: record.chosenProvider) {
            cognitiveProvider = providerRaw
        }

        // Extract quality grade from DecisionRecord if available
        let qualityGrade: QualityGate.QualityGrade
        if let qualityGradeRaw = record.qualityGrade,
           let grade = QualityGate.QualityGrade(rawValue: qualityGradeRaw) {
            qualityGrade = grade
        } else {
            qualityGrade = .pass  // Default if not available
        }
        
        let callResult = FallbackChainExecutor.CallResult(
            output: output,
            provider: cognitiveProvider,
            model: record.chosenModel,
            usage: usage,
            qualityGrade: qualityGrade,
            didRetry: record.retryCount > 0,
            retryImproved: false,
            attemptCount: record.retryCount + 1
        )
        return StepExecutionCognitiveFirstCallOutcome(callResult: callResult, decisionRecord: record)
    }

    // MARK: - Task Context Builder

    /// Builds cognitive context for task pipeline phases.
    private func buildCognitiveContext(for task: ProjectTask) -> CognitiveContext {
        // Extract recent task messages
        let taskID = task.id
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
        )
        let recentMessages = (try? modelContext.fetch(msgDescriptor))?.prefix(6).map { "[\($0.sender.rawValue)] \($0.content)" } ?? []

        // Extract attachment summaries
        let attachmentPaths = task.intakeAttachmentPaths
        let attachmentSummaries = attachmentPaths.map { path in
            let url = URL(fileURLWithPath: path)
            return url.lastPathComponent
        }

        // Extract project intel snippets if available
        var intelSnippets: [String] = []
        if let intelService, let project = task.project, let intel = intelService.intel(for: project) {
            intelSnippets.append(intelService.contextSummary(for: project))
            if !intel.architecture.modules.isEmpty {
                let moduleList = intel.architecture.modules.prefix(3).map { "\($0.name) (\($0.path))" }
                intelSnippets.append(contentsOf: moduleList)
            }
        }

        return ContextBuilder.buildFromTaskPipeline(
            taskTitle: task.title,
            projectName: task.project?.name,
            projectID: task.project?.id,
            taskSpecSummary: task.taskSpec?.contextSummary,
            taskSuccessCriteria: task.taskSpec?.successCriteria ?? [],
            taskDeliverables: task.taskSpec?.deliverables ?? [],
            taskTechDecisions: task.taskSpec?.techDecisions ?? [:],
            taskUserPreferences: task.taskSpec?.userPreferences ?? [:],
            recentTaskMessages: recentMessages,
            attachmentSummaries: attachmentSummaries,
            projectIntelSnippets: intelSnippets
        )
    }

    /// Builds a comprehensive context string from the TaskSpec, intake Q&A answers,
    /// and attachment paths so that decompose and execute phases have full task context.
    private func buildTaskContext() -> String {
        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == tid }
        )
        guard let task = try? modelContext.fetch(taskDescriptor).first else { return "" }

        var parts: [String] = []

        // Task description
        parts.append("TASK: \(task.title)")

        if let project = task.project {
            parts.append("PROJECT: \(project.name)")
            if !project.localFolderPath.isEmpty {
                parts.append("PROJECT FOLDER: \(project.localFolderPath)")
            }
        }

        // TaskSpec (deliverables, criteria, tech decisions, preferences)
        if let spec = task.taskSpec {
            if !spec.deliverables.isEmpty {
                parts.append("\nDELIVERABLES:\n" + spec.deliverables.enumerated().map { "  \($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
            }
            if !spec.successCriteria.isEmpty {
                parts.append("\nSUCCESS CRITERIA:\n" + spec.successCriteria.enumerated().map { "  \($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
            }
            if !spec.techDecisions.isEmpty {
                parts.append("\nTECH DECISIONS:\n" + spec.techDecisions.map { "  \($0.key): \($0.value)" }.joined(separator: "\n"))
            }
            if !spec.userPreferences.isEmpty {
                parts.append("\nUSER PREFERENCES:\n" + spec.userPreferences.map { "  \($0.key): \($0.value)" }.joined(separator: "\n"))
            }
            if !spec.contextSummary.isEmpty {
                parts.append("\nPROJECT CONTEXT:\n  \(spec.contextSummary)")
            }
        }

        // Intake Q&A answers
        let questionDescriptor = FetchDescriptor<IntakeQuestion>(
            predicate: #Predicate { $0.taskID == tid && $0.isAnswered == true },
            sortBy: [SortDescriptor(\IntakeQuestion.round), SortDescriptor(\IntakeQuestion.sortOrder)]
        )
        if let questions = try? modelContext.fetch(questionDescriptor), !questions.isEmpty {
            let qaLines = questions.map { q in
                "  Q: \(q.question)\n  A: \(q.resolvedAnswer)"
            }
            parts.append("\nUSER Q&A ANSWERS:\n" + qaLines.joined(separator: "\n\n"))
        }

        // Attachment summaries
        let attachmentPaths = task.intakeAttachmentPaths
        if !attachmentPaths.isEmpty {
            let fileLines = attachmentPaths.map { path in
                let url = URL(fileURLWithPath: path)
                return "  - \(url.lastPathComponent)"
            }
            parts.append("\nATTACHED FILES:\n" + fileLines.joined(separator: "\n"))
        }

        // Agent notes
        if !task.agentNotes.isEmpty {
            parts.append("\nAGENT NOTES: \(task.agentNotes)")
        }

        parts.append("\nPREFERRED OUTPUT FORMAT: \(task.agentOutputFormat.label)")

        // Intel-enhanced context
        if let intelService, let project = task.project,
           let intel = intelService.intel(for: project) {
            parts.append("\n--- PROJECT INTELLIGENCE ---")
            parts.append(intelService.contextSummary(for: project))

            if !intel.architecture.modules.isEmpty {
                let moduleList = intel.architecture.modules.prefix(5).map {
                    "\($0.name) (\($0.path)) — \($0.fileCount) files"
                }.joined(separator: "\n")
                parts.append("\nMODULES:\n\(moduleList)")
            }

            if !intel.techStack.buildCommands.isEmpty {
                let cmds = intel.techStack.buildCommands.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
                parts.append("\nBUILD COMMANDS:\n\(cmds)")
            }
        }

        // Context index — targeted code retrieval
        if let contextIndex, let project = task.project, !project.localFolderPath.isEmpty {
            let arch = contextIndex.getArchitectureDescription(projectPath: project.localFolderPath)
            if !arch.pattern.isEmpty {
                parts.append("\nARCHITECTURE: \(arch.pattern)")
                if !arch.conventions.isEmpty {
                    parts.append("CONVENTIONS: " + arch.conventions.joined(separator: ", "))
                }
            }

            // Pull recent patterns for temporal context
            let recentPatterns = contextIndex.getRecentPatterns(projectPath: project.localFolderPath, since: Date().addingTimeInterval(-86400 * 7))
            if !recentPatterns.isEmpty {
                let patternLines = recentPatterns.prefix(3).map { "  - \($0.description)" }
                parts.append("\nRECENT ACTIVITY:\n" + patternLines.joined(separator: "\n"))
            }
        }

        return parts.joined(separator: "\n")
    }

    // MARK: - Step Output Processing (Files + Commands)

    /// Result of processing a step's structured JSON output.
    struct StepOutputResult {
        var writtenFiles: [String] = []
        var commandResults: [CommandResult] = []
        var summary: String = ""
        var confidence: Double = ConfidenceExtractor.defaultConfidence

        var isEmpty: Bool { writtenFiles.isEmpty && commandResults.isEmpty && summary.isEmpty }
    }

    struct CommandResult {
        let command: String
        let description: String
        let output: String
        let exitCode: Int32
        var succeeded: Bool { exitCode == 0 }
    }

    /// Parses structured JSON output from the LLM and executes actions (files + commands).
    ///
    /// Expected format:
    /// ```json
    /// {
    ///   "files": [{"path": "relative/path", "content": "..."}],
    ///   "commands": [{"command": "mkdir -p output", "description": "Create output dir"}],
    ///   "summary": "What was done"
    /// }
    /// ```
    ///
    /// Execution order: files are written first, then commands run.
    /// This allows commands (e.g., `python3 script.py`) to reference files created in the same step.
    private func processStepOutput(from output: String, projectFolder: String, step: AgentStep) async -> StepOutputResult {
        var result = StepOutputResult()
        guard !projectFolder.isEmpty else { return result }

        let cleaned = extractJSON(from: output)
        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return result
        }

        result.summary = json["summary"] as? String ?? ""

        // Extract self-reported confidence
        result.confidence = ConfidenceExtractor.extract(from: output)

        // 1. Write files FIRST so commands can reference them (e.g., python3 script.py)
        if let files = json["files"] as? [[String: Any]] {
            let fm = FileManager.default

            for fileEntry in files {
                guard let relativePath = fileEntry["path"] as? String,
                      let content = fileEntry["content"] as? String,
                      !relativePath.isEmpty,
                      !content.isEmpty
                else { continue }

                // Sanitize path — prevent directory traversal
                let sanitized = relativePath
                    .replacingOccurrences(of: "..", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

                guard !sanitized.isEmpty else { continue }

                let fullPath = (projectFolder as NSString).appendingPathComponent(sanitized)

                // Create parent directories if needed
                let parentDir = (fullPath as NSString).deletingLastPathComponent
                do {
                    try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                    try content.write(toFile: fullPath, atomically: true, encoding: .utf8)
                    result.writtenFiles.append(fullPath)
                    logger.info("Wrote file: \(fullPath)")
                } catch {
                    logger.warning("Failed to write file \(fullPath): \(error.localizedDescription)")
                }
            }
        }

        // 2. Run commands AFTER files are written (so scripts can reference written files)
        if let commands = json["commands"] as? [[String: Any]] {
            for cmdEntry in commands {
                // Edge case: Handle empty/malformed command entries
                guard let commandRaw = cmdEntry["command"] as? String else { continue }
                let command = commandRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !command.isEmpty else {
                    logger.debug("Skipping empty command in step \(step.stepNumber)")
                    continue
                }

                let description = cmdEntry["description"] as? String ?? command

                // Safety check
                guard isCommandAllowed(command) else {
                    let blocked = CommandResult(command: command, description: description, output: "Blocked: command not in allowlist", exitCode: -1)
                    result.commandResults.append(blocked)
                    logger.warning("Blocked unsafe command: \(command)")
                    postMessage(content: "⚠️ Blocked unsafe command: `\(command)`", type: .status)
                    continue
                }

                // Policy check (after allowlist, before execution)
                // Coordination: Skip PolicyEngine if BlastRadiusGuard already blocked or paused this step
                // (BlastRadiusGuard runs earlier on commandTemplate; PolicyEngine runs here on parsed commands)
                let shouldEvaluatePolicy = policyEngine != nil
                    && policyEngine?.isEnabled != false  // Respect PolicyEngine disabled state
                    && step.status != .failed  // BlastRadiusGuard score >= 5 sets status to .failed
                    && step.status != .pending  // BlastRadiusGuard score >= 4 sets status to .pending
                    && !step.blockedReason.hasPrefix("Blast radius")  // BlastRadiusGuard sets this prefix
                    && !projectFolder.isEmpty  // Edge case: require valid project folder
                
                if shouldEvaluatePolicy, let policyEngine = policyEngine {
                    // Policy evaluation with failure handling (v1.6 M3C)
                    let policyRequest = buildPolicyRequestForCommand(command: command, projectFolder: projectFolder)
                    let policyDecision: PolicyDecision
                    let policyEvaluationSucceeded: Bool
                    
                    do {
                        // PolicyEngine.evaluate() doesn't throw, but validate the decision
                        let decision = policyEngine.evaluate(request: policyRequest)
                        
                        // Validate decision is usable
                        if ["approve", "deny", "ask"].contains(decision.decision) {
                            policyDecision = decision
                            policyEvaluationSucceeded = true
                        } else {
                            // Invalid decision - treat as failure
                            logger.warning("PolicyEngine returned invalid decision: '\(decision.decision)', falling back to allowlist-only")
                            policyDecision = PolicyDecision(decision: "unavailable", reason: "Invalid decision returned: \(decision.decision)", riskLevel: nil, ruleID: nil, projectID: nil)
                            policyEvaluationSucceeded = false
                        }
                    }
                    
                    if !policyEvaluationSucceeded {
                        // Policy evaluation failed - fail open to allowlist-only behavior
                        policyMetrics.failures += 1
                        logger.warning("Policy evaluation failed for command '\(command)', falling back to allowlist-only behavior")
                        
                        // Create truthful DecisionRecord for policy failure
                        await createPolicyFailureRecord(
                            command: command,
                            step: step,
                            error: policyDecision.reason ?? "Policy evaluation unavailable"
                        )
                        
                        // Record audit event for policy failure
                        auditLedger?.recordPolicy(
                            .policyDecision(
                                action: "Bash",
                                riskLevel: "unknown",
                                approved: true,  // Fallback allows execution
                                ruleID: nil
                            ),
                            taskID: taskID
                        )
                        
                        // Continue to execution (allowlist-only fallback)
                        // No user message needed - this is a silent fallback for operational resilience
                    } else {
                        // Policy evaluation succeeded - process decision
                        let decision = policyDecision
                        
                        switch decision.decision {
                        case "deny":
                            // Block command, create DecisionRecord, continue to next command
                            policyMetrics.denials += 1
                            let reason = decision.reason ?? "policy denied"
                            let ruleInfo = decision.ruleID != nil ? " (rule: \(decision.ruleID!))" : ""
                            let riskInfo = decision.riskLevel != nil ? " [\(decision.riskLevel!)]" : ""
                            
                            let blocked = CommandResult(
                                command: command,
                                description: description,
                                output: "Blocked by policy: \(reason)\(ruleInfo)",
                                exitCode: -1
                            )
                            result.commandResults.append(blocked)
                            logger.warning("Policy denied command: \(command) — \(reason)\(ruleInfo)")
                            
                            // Clear, actionable user message
                            let userMessage = "🚫 Command blocked by policy\(riskInfo): \(reason)\(ruleInfo)\nCommand: `\(command)`\nStep \(step.stepNumber): \(step.title)"
                            postMessage(content: userMessage, type: .error)
                            
                            // Create DecisionRecord for policy denial
                            await createPolicyDecisionRecord(
                                command: command,
                                step: step,
                                policyDecision: decision,
                                outcome: .failed
                            )
                            
                            // Record audit event for policy denial
                            auditLedger?.recordPolicy(
                                .policyDecision(
                                    action: "Bash",
                                    riskLevel: decision.riskLevel ?? "unknown",
                                    approved: false,
                                    ruleID: decision.ruleID
                                ),
                                taskID: taskID
                            )
                            continue
                        
                        case "ask":
                            // Pause pipeline, set step pending, create DecisionRecord, return
                            policyMetrics.asks += 1
                            let reason = decision.reason ?? "approval required"
                            let ruleInfo = decision.ruleID != nil ? " (rule: \(decision.ruleID!))" : ""
                            let riskInfo = decision.riskLevel != nil ? " [\(decision.riskLevel!)]" : ""
                            
                            isPaused = true
                            step.status = .pending
                            step.blockedReason = "Policy approval required\(riskInfo): \(reason)\(ruleInfo)"
                            try? modelContext.save()
                            
                            logger.warning("Policy asks for approval: \(command) — \(reason)\(ruleInfo)")
                            
                            // Clear, actionable user message explaining pause
                            let userMessage = """
                            ⏸️ Pipeline paused: Policy requires approval\(riskInfo)
                            
                            Reason: \(reason)\(ruleInfo)
                            Command: `\(command)`
                            Step \(step.stepNumber): \(step.title)
                            
                            The pipeline will remain paused until this command is approved or the task is resumed.
                            """
                            postMessage(content: userMessage, type: .status)
                            
                            // Create DecisionRecord for policy ask
                            await createPolicyDecisionRecord(
                                command: command,
                                step: step,
                                policyDecision: decision,
                                outcome: .cancelled
                            )
                            
                            // Record audit events: both policyDecision and stepPaused for traceability
                            auditLedger?.recordPolicy(
                                .policyDecision(
                                    action: "Bash",
                                    riskLevel: decision.riskLevel ?? "unknown",
                                    approved: false,
                                    ruleID: decision.ruleID
                                ),
                                taskID: taskID
                            )
                            auditLedger?.recordStep(
                                .stepPaused(stepID: step.id, reason: "policy_approval_required"),
                                taskID: taskID,
                                personalityID: activePersonality?.id ?? "unknown",
                                modelID: ""
                            )
                            
                            // Return early - pipeline is paused
                            return result
                            
                        case "approve":
                            // Continue to execution
                            policyMetrics.approvals += 1
                            break
                            
                        default:
                            // Unknown decision - log warning but continue (fail open for safety)
                            logger.warning("Unknown policy decision: '\(decision.decision)', falling back to allowlist-only")
                            policyMetrics.failures += 1
                            await createPolicyFailureRecord(
                                command: command,
                                step: step,
                                error: "Unknown decision: \(decision.decision)"
                            )
                            break
                        }
                    }
                }

                logger.info("Running command: \(command)")
                postMessage(content: "Running: \(description)", type: .status)

                let cmdResult = runShellCommand(command, workingDirectory: projectFolder)
                result.commandResults.append(cmdResult)

                if cmdResult.succeeded {
                    let outputPreview = cmdResult.output.isEmpty ? "(no output)" : String(cmdResult.output.prefix(500))
                    logger.info("Command succeeded: \(command) → \(outputPreview)")
                    observer?.pipelineDidPostMessage("✓ \(description)\n\(outputPreview)", type: "status", taskID: taskID)
                } else {
                    logger.warning("Command failed (exit \(cmdResult.exitCode)): \(command) → \(cmdResult.output)")
                    postMessage(content: "⚠️ Command failed: \(description)\n\(String(cmdResult.output.prefix(300)))", type: .status)
                }
            }
        }

        return result
    }

    // MARK: - Policy Request Builder

    /// Build a PolicyRequest for a parsed command at the runtime execution boundary.
    private func buildPolicyRequestForCommand(
        command: String,
        projectFolder: String
    ) -> PolicyRequest {
        PolicyRequest(
            sessionID: nil,
            agent: "agent-pipeline",
            tool: "Bash",
            arguments: ["command": command],
            cwd: projectFolder
        )
    }

    // MARK: - Shell Command Execution

    /// Allowlist of command prefixes considered safe to run in the project directory.
    /// These are common dev/build/file operations.
    private static let allowedCommandPrefixes: [String] = [
        // File/directory operations
        "mkdir", "touch", "cp", "mv", "cat", "ls", "find", "chmod",
        // Download
        "curl", "wget",
        // Text processing
        "echo", "printf", "sed", "awk", "grep", "sort", "uniq", "head", "tail", "wc", "tr", "cut",
        // Archive
        "tar", "zip", "unzip",
        // Build tools
        "npm", "npx", "yarn", "pnpm", "node",
        "python3", "python", "pip3", "pip",
        "swift", "swiftc", "xcodebuild", "xcodegen", "xcrun",
        "appium",
        "cargo", "rustc",
        "go", "ruby", "gem", "bundle",
        // Conversion tools
        "wkhtmltopdf", "pandoc", "convert", "magick", "ffmpeg",
        "textutil", "qlmanage", "sips",
        // Git
        "git",
        // Other
        "open", "which", "env", "date", "basename", "dirname", "realpath",
    ]

    /// Check if a command is in the allowlist.
    private func isCommandAllowed(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)

        // Extract the first word (the actual command)
        let firstWord: String
        if trimmed.hasPrefix("/") {
            // Absolute path — extract the binary name
            let components = trimmed.split(separator: " ", maxSplits: 1)
            let path = String(components.first ?? "")
            firstWord = (path as NSString).lastPathComponent
        } else {
            firstWord = String(trimmed.split(separator: " ", maxSplits: 1).first ?? "")
        }

        return Self.allowedCommandPrefixes.contains(firstWord.lowercased())
    }

    /// Run a shell command synchronously in the given working directory.
    private func runShellCommand(_ command: String, workingDirectory: String) -> CommandResult {
        // Auto-fix common LLM mistakes before execution
        var fixedCommand = command
        // Ensure curl always follows redirects (LLMs often forget -L)
        if fixedCommand.hasPrefix("curl ") && !fixedCommand.contains(" -L") && !fixedCommand.contains(" --location") {
            fixedCommand = fixedCommand.replacingOccurrences(of: "curl ", with: "curl -L ", options: [], range: fixedCommand.startIndex..<fixedCommand.index(fixedCommand.startIndex, offsetBy: min(5, fixedCommand.count)))
        }
        // Fix pip -> pip3 on macOS
        if fixedCommand.hasPrefix("pip ") && !fixedCommand.hasPrefix("pip3") {
            fixedCommand = "pip3" + fixedCommand.dropFirst(3)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", fixedCommand]
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            process.waitUntilExit()

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let stdout = String(data: outData, encoding: .utf8) ?? ""
            let stderr = String(data: errData, encoding: .utf8) ?? ""

            let combined = [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")

            var finalExitCode = process.terminationStatus
            var finalOutput = combined

            // Post-download validation for curl: check if output file is valid
            if fixedCommand.hasPrefix("curl "), finalExitCode == 0 {
                // Extract -o destination path from the curl command
                if let oRange = fixedCommand.range(of: " -o ") ?? fixedCommand.range(of: " --output ") {
                    let afterFlag = fixedCommand[oRange.upperBound...]
                    // Handle quoted or unquoted path
                    let outputPath: String
                    if afterFlag.hasPrefix("\"") || afterFlag.hasPrefix("'") {
                        let quote = afterFlag.first!
                        let rest = afterFlag.dropFirst()
                        outputPath = String(rest.prefix(while: { $0 != quote }))
                    } else {
                        outputPath = String(afterFlag.prefix(while: { !$0.isWhitespace }))
                    }
                    let fullPath = outputPath.hasPrefix("/") ? outputPath : workingDirectory + "/" + outputPath
                    let fileURL = URL(fileURLWithPath: fullPath)

                    // Validate downloaded file: check for empty, HTML error pages, or wrong file type
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                       let size = attrs[.size] as? Int {
                        let ext = fileURL.pathExtension.lowercased()
                        let isImageExt = ["jpg", "jpeg", "png", "gif", "webp", "svg"].contains(ext)

                        if size == 0 {
                            finalExitCode = 1
                            finalOutput = "Download failed: file is empty (0 bytes). The URL may be invalid."
                            try? FileManager.default.removeItem(at: fileURL)
                        } else if let data = try? Data(contentsOf: fileURL) {
                            // Check for HTML error pages (any size)
                            if let text = String(data: data.prefix(512), encoding: .utf8),
                               text.contains("<html") || text.contains("<!DOCTYPE") || text.contains("<HTML") {
                                finalExitCode = 1
                                finalOutput = "Download failed: received HTML page (\(size) bytes) instead of expected file. The URL returned a web page, not the requested content. Do NOT use unsplash.com or pexels.com URLs — use picsum.photos instead."
                                try? FileManager.default.removeItem(at: fileURL)
                            }
                            // For image extensions, verify magic bytes match an actual image
                            else if isImageExt && size > 0 {
                                let bytes = [UInt8](data.prefix(4))
                                let isJPEG = bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8
                                let isPNG = bytes.count >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
                                let isGIF = bytes.count >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46
                                let isWebP = data.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
                                if !isJPEG && !isPNG && !isGIF && !isWebP {
                                    finalExitCode = 1
                                    finalOutput = "Download failed: file has .\(ext) extension but is not a valid image (magic bytes don't match). The URL likely returned an error page or redirect. Do NOT use unsplash.com or pexels.com URLs — use picsum.photos instead."
                                    try? FileManager.default.removeItem(at: fileURL)
                                }
                            }
                        }
                    }
                }
            }

            return CommandResult(
                command: command,
                description: command,
                output: String(finalOutput.prefix(5000)), // Cap at 5KB
                exitCode: finalExitCode
            )
        } catch {
            return CommandResult(
                command: command,
                description: command,
                output: "Failed to run: \(error.localizedDescription)",
                exitCode: -1
            )
        }
    }

    // MARK: - JSON Extraction

    /// Strips markdown code fences from LLM responses so JSON can be parsed.
    /// LLMs commonly wrap JSON in ```json ... ``` blocks.
    private func extractJSON(from text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove markdown code fences
        if cleaned.hasPrefix("```json") {
            cleaned = String(cleaned.dropFirst(7))
        } else if cleaned.hasPrefix("```") {
            cleaned = String(cleaned.dropFirst(3))
        }
        if cleaned.hasSuffix("```") {
            cleaned = String(cleaned.dropLast(3))
        }

        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    func postMessage(
        content: String,
        type: TaskMessageType = .text,
        timelineEvent: TimelineEventType? = nil,
        provider: LLMProvider? = nil,
        model: String? = nil,
        stepNumber: Int = 0,
        isDev: Bool = false,
        personality: AgentPersonality? = nil,
        councilSessionID: UUID? = nil,
        expandedContent: String = "",
        councilScore: Double = 0.0,
        councilRoundCount: Int = 0,
        artifactPaths: [String] = [],
        artifactType: String = "",
        artifactFileSize: Int64 = 0,
        parentMessageID: UUID? = nil
    ) {
        let safeContent = Self.truncate(content, limit: Self.maxMessageChars)
        let sender: MessageSender = (type == .plan || type == .verification) ? .system : .ai
        let msg = TaskMessage(taskID: taskID, content: safeContent, sender: sender, messageType: type)
        if let provider { msg.providerRaw = provider.rawValue }
        if let model { msg.modelRaw = model }
        msg.stepNumber = stepNumber
        msg.isDev = isDev
        msg.isRead = false  // Unread by default — marked read when user views chat

        // Timeline properties
        if let event = timelineEvent {
            msg.timelineEventTypeRaw = event.rawValue
            msg.isCollapsible = event.isCollapsibleByDefault
        }

        // Personality attribution
        if let p = personality {
            msg.personalityID = p.id
            msg.personalityName = p.name
            msg.personalityEmoji = personalityEmoji(for: p)
            msg.personalityCategory = p.category.rawValue
        }

        // Council metadata
        msg.councilSessionID = councilSessionID
        msg.expandedContent = Self.truncate(expandedContent, limit: 8000)
        msg.councilScore = councilScore
        msg.councilRoundCount = councilRoundCount

        // Artifact metadata
        if !artifactPaths.isEmpty {
            msg.artifactPathsData = (try? JSONEncoder().encode(artifactPaths)) ?? Data()
        }
        msg.artifactType = artifactType
        msg.artifactFileSize = artifactFileSize

        // Reply threading
        msg.parentMessageID = parentMessageID

        modelContext.insert(msg)
        try? modelContext.save()
        observer?.pipelineDidPostMessage(safeContent, type: type.rawValue, taskID: taskID)
    }

    /// Map personality to emoji based on category and built-in set.
    private func personalityEmoji(for personality: AgentPersonality) -> String {
        switch personality.category {
        case .ideation: return "✍️"
        case .engineering: return "🏗️"
        case .research: return "🔬"
        case .strategy: return "📊"
        case .qualityControl: return "🔍"
        }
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
        record.taskID = taskID
        try? modelContext.save()
    }

    private func createFallbackStep(for task: ProjectTask) {
        // Build a comprehensive instruction from all available context
        let fullContext = buildTaskContext()
        let instruction = """
        Complete the following task using all the context provided below.

        \(fullContext)
        """

        let step = AgentStep(
            taskID: taskID,
            stepNumber: 1,
            title: "Execute task: \(String(task.title.prefix(60)))",
            instruction: instruction,
            resourceWeight: .moderate,
            estimatedMinutes: 15,
            executionType: "api"
        )
        modelContext.insert(step)
        try? modelContext.save()
        postMessage(content: "Plan:\n1. Execute task: \(task.title)", type: .status)
    }
}

