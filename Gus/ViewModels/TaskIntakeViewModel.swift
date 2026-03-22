import Foundation
import SwiftData
import os

// MARK: - Activity Log Entry (moved from deleted ActivityLogEntry.swift)

/// A dual-layer log entry for the task execution activity stream.
struct ActivityLogEntry: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let category: Category
    let userMessage: String
    let devDetail: String?
    let icon: String
    let accentColorHex: String

    enum Category: String, Sendable, CaseIterable {
        case milestone
        case progress
        case question
        case answer
        case error
        case dev

        var defaultIcon: String {
            switch self {
            case .milestone: "flag.fill"
            case .progress: "circle.lefthalf.filled"
            case .question: "questionmark.circle.fill"
            case .answer: "text.bubble.fill"
            case .error: "exclamationmark.triangle.fill"
            case .dev: "wrench.and.screwdriver"
            }
        }

        var defaultColorHex: String {
            switch self {
            case .milestone: "#2D7FF9"
            case .progress: "#29C07F"
            case .question: "#F6B73C"
            case .answer: "#8B6CFF"
            case .error: "#E44B4B"
            case .dev: "#888888"
            }
        }
    }

    init(
        category: Category,
        userMessage: String,
        devDetail: String? = nil,
        icon: String? = nil,
        accentColorHex: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = UUID()
        self.timestamp = timestamp
        self.category = category
        self.userMessage = userMessage
        self.devDetail = devDetail
        self.icon = icon ?? category.defaultIcon
        self.accentColorHex = accentColorHex ?? category.defaultColorHex
    }
}

/// ViewModel for the Task Intake & Smart Q&A flow.
///
/// Manages the full lifecycle: project selection → task description → context scanning →
/// Q&A rounds → scope review → execution → completion. Conforms to `PipelineObserver`
/// to receive real-time execution callbacks for the activity stream.
@Observable
final class TaskIntakeViewModel: @unchecked Sendable {

    // MARK: - State Machine

    enum IntakeState: String, Sendable {
        case projectSelection
        case taskDescription
        case scanning
        case questioning
        case scopeReview
        case queued
        case executing
        case completed
        case failed
    }

    var state: IntakeState = .projectSelection

    // MARK: - Project & Task

    var availableProjects: [Project] = []
    var selectedProject: Project?
    var taskDescription: String = ""
    var currentTask: ProjectTask?

    // MARK: - File Attachments

    var attachedFiles: [URL] = []
    private let maxAttachments = 10

    var canAddMoreFiles: Bool { attachedFiles.count < maxAttachments }

    // MARK: - Context

    var projectContext: ProjectContext?
    var scanSummary: String = ""

    // MARK: - Q&A

    var currentQuestions: [IntakeQuestion] = []
    var allAnsweredQuestions: [IntakeQuestion] = []
    var questionRound: Int = 0
    var isGeneratingQuestions: Bool = false

    // MARK: - Pre-Processing

    var additionalNotes: String = ""
    var readyToProceed: Bool = false

    // MARK: - Scope

    var taskSpec: TaskSpec?
    var isDeterminingScope: Bool = false
    var planFeedback: String = ""
    var isRevisingPlan: Bool = false

    // MARK: - Execution

    var isRunning: Bool = false
    var currentPhase: AgentPipeline.Phase?
    var activityLog: [ActivityLogEntry] = []
    var showDevDetails: Bool = false
    var totalTokens: Int = 0
    var totalCostCents: Double = 0
    var startTime: Date?

    // MARK: - Execution Q&A

    var pendingPipelineQuestion: String?
    var pipelineAnswerText: String = ""

    // MARK: - Error

    var errorMessage: String?

    // MARK: - Dependencies

    private let modelContext: ModelContext
    private let agentScheduler: AgentScheduler
    var intakeEngine: IntakeEngine
    let intelService: ProjectIntelService
    private var activePipeline: AgentPipeline?
    private let logger = Logger(subsystem: "com.gus", category: "TaskIntakeVM")

    // MARK: - Preference Engine

    var preferenceInferenceEngine: PreferenceInferenceEngine?

    // MARK: - Init

    init(
        modelContext: ModelContext,
        agentScheduler: AgentScheduler,
        intakeEngine: IntakeEngine,
        intelService: ProjectIntelService
    ) {
        self.modelContext = modelContext
        self.agentScheduler = agentScheduler
        self.intakeEngine = intakeEngine
        self.intelService = intelService
    }

    // MARK: - Load Projects

    @MainActor
    func loadProjects() {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive == true && $0.isArchived == false },
            sortBy: [SortDescriptor(\.name)]
        )
        availableProjects = (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Select Project

    /// Project that was selected but needs a folder before we can continue.
    var pendingFolderProject: Project?

    @MainActor
    func selectProject(_ project: Project) {
        if project.localFolderPath.isEmpty {
            // Project needs a folder — show the folder picker prompt
            pendingFolderProject = project
            logger.info("Project '\(project.name)' needs a folder path")
        } else {
            pendingFolderProject = nil
            selectedProject = project
            state = .taskDescription
            logger.info("Selected project: \(project.name)")
        }
    }

    /// Save a folder path to the pending project and continue to task description.
    @MainActor
    func setFolderAndContinue(path: String) {
        guard let project = pendingFolderProject else { return }
        project.localFolderPath = path
        try? modelContext.save()
        pendingFolderProject = nil
        selectedProject = project
        state = .taskDescription
        logger.info("Set folder for '\(project.name)': \(path)")
    }

    @MainActor
    func cancelFolderPrompt() {
        pendingFolderProject = nil
    }

    // MARK: - File Attachment Actions

    @MainActor
    func addFiles(_ urls: [URL]) {
        let existingPaths = Set(attachedFiles.map(\.path))
        let newURLs = urls.filter { !existingPaths.contains($0.path) }
        let remaining = maxAttachments - attachedFiles.count
        attachedFiles.append(contentsOf: newURLs.prefix(remaining))
    }

    @MainActor
    func removeFile(at index: Int) {
        guard attachedFiles.indices.contains(index) else { return }
        attachedFiles.remove(at: index)
    }

    /// Build text summaries of attached files for LLM context.
    private func buildAttachmentSummaries() -> [String] {
        let textExtensions: Set<String> = [
            "txt", "md", "swift", "ts", "js", "py", "rb", "go", "rs", "json",
            "xml", "yaml", "yml", "toml", "html", "css", "csv", "tsv", "rtf",
            "java", "kt", "cs", "php", "sh", "zsh", "bash", "sql", "graphql"
        ]

        return attachedFiles.map { url in
            let ext = url.pathExtension.lowercased()
            let name = url.lastPathComponent
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? Int64) ?? 0
            let sizeStr = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)

            if textExtensions.contains(ext),
               let content = try? String(contentsOf: url, encoding: .utf8) {
                let capped = String(content.prefix(2000))
                return "File: \(name) (\(sizeStr))\n\(capped)"
            } else {
                return "File: \(name) (\(sizeStr)) [binary — content not extracted]"
            }
        }
    }

    // MARK: - Submit Task Description

    @MainActor
    func submitTaskDescription() async {
        let trimmed = taskDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let project = selectedProject else { return }

        // Create ProjectTask
        let task = ProjectTask(title: trimmed, project: project)
        task.isAITask = true
        task.owner = .ai
        // Use .investigating so the AgentScheduler won't pick this up while intake is active.
        // The scheduler only grabs .fresh and .inProgress tasks.
        // queueForLater() sets .fresh, and runNow() sets .investigating before pipeline start.
        task.progress = .investigating
        if !attachedFiles.isEmpty {
            task.intakeAttachmentPaths = attachedFiles.map(\.path)
        }
        modelContext.insert(task)
        try? modelContext.save()
        currentTask = task

        // Transition to scanning
        state = .scanning
        logger.info("Task created: \(task.id.uuidString.prefix(8))")

        // Scan project context in background
        let gusIntel = await intelService.ensureFresh(project: project)
        let context = intelService.toProjectContext(intel: gusIntel)
        projectContext = context
        scanSummary = context.summary

        observer?.intakeDidScanContext(context.summary, taskID: task.id)

        // Transition to questioning
        await generateNextRound()
    }

    // MARK: - Question Generation

    @MainActor
    func generateNextRound() async {
        guard let task = currentTask, let context = projectContext else { return }

        questionRound += 1
        isGeneratingQuestions = true
        state = .questioning

        do {
            let summaries = buildAttachmentSummaries()
            let questions = try await intakeEngine.generateQuestions(
                taskDescription: taskDescription,
                projectContext: context,
                previousAnswers: allAnsweredQuestions,
                round: questionRound,
                taskID: task.id,
                projectID: currentTask?.project?.id,
                projectName: selectedProject?.name,
                attachmentSummaries: summaries
            )

            // LLM returned 0 questions — it decided it has enough info. Skip to scope.
            if questions.isEmpty {
                logger.info("LLM returned 0 questions for round \(self.questionRound) — enough info gathered")
                observer?.intakeDidGenerateQuestions(0, round: questionRound, taskID: task.id)
                isGeneratingQuestions = false
                await determineScopeAndReview()
                return
            }

            // Insert into SwiftData
            for q in questions {
                modelContext.insert(q)
            }
            try? modelContext.save()

            currentQuestions = questions

            // Notify observer about auto-filled ones
            for q in questions where q.isAutoFilled {
                observer?.intakeDidAutoFill(
                    question: q.question,
                    source: q.autoFilledFrom,
                    taskID: task.id
                )
            }

            observer?.intakeDidGenerateQuestions(questions.count, round: questionRound, taskID: task.id)

            // If all questions were auto-filled and we can skip, determine scope
            let needsUserInput = questions.contains { !$0.isAnswered }
            if !needsUserInput {
                allAnsweredQuestions.append(contentsOf: questions)
                if intakeEngine.shouldAskMoreQuestions(currentRound: questionRound, answers: allAnsweredQuestions, skippedAll: false) {
                    await generateNextRound()
                } else {
                    await determineScopeAndReview()
                }
            }
        } catch {
            logger.error("Question generation failed: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
            // Fall through to scope determination with whatever we have
            await determineScopeAndReview()
        }

        isGeneratingQuestions = false
    }

    // MARK: - Answer Questions

    @MainActor
    func answerQuestion(_ question: IntakeQuestion, optionIndex: Int) {
        question.selectedOptionIndex = optionIndex
        question.isAnswered = true
        try? modelContext.save()

        observer?.intakeDidReceiveAnswer(
            question: question.question,
            answer: question.resolvedAnswer,
            taskID: currentTask?.id ?? UUID()
        )

        checkAllQuestionsAnswered()
    }

    @MainActor
    func answerQuestionFreeText(_ question: IntakeQuestion, text: String) {
        question.answerText = text
        question.isAnswered = true
        try? modelContext.save()

        observer?.intakeDidReceiveAnswer(
            question: question.question,
            answer: text,
            taskID: currentTask?.id ?? UUID()
        )

        checkAllQuestionsAnswered()
    }

    @MainActor
    func skipAllQuestions() {
        for q in currentQuestions where !q.isAnswered {
            q.isSkipped = true
        }
        try? modelContext.save()

        allAnsweredQuestions.append(contentsOf: currentQuestions)
        currentTask?.intakeSkipped = true
        try? modelContext.save()

        observer?.intakeDidSkipAll(taskID: currentTask?.id ?? UUID())

        Task { await determineScopeAndReview() }
    }

    private func checkAllQuestionsAnswered() {
        let allDone = currentQuestions.allSatisfy { $0.isAnswered || $0.isSkipped }
        guard allDone else { return }

        // Don't auto-advance — let the user add notes and click Continue
        readyToProceed = true
    }

    /// Called when the user clicks "Continue" after answering questions and optionally adding notes.
    @MainActor
    func proceedFromQuestions() {
        readyToProceed = false

        // Collect answered questions
        allAnsweredQuestions.append(contentsOf: currentQuestions)

        Task {
            if intakeEngine.shouldAskMoreQuestions(
                currentRound: questionRound,
                answers: allAnsweredQuestions,
                skippedAll: false,
                lastRoundWasEmpty: currentQuestions.isEmpty
            ) {
                await generateNextRound()
            } else {
                await determineScopeAndReview()
            }
        }
    }

    // MARK: - Scope Determination

    @MainActor
    private func determineScopeAndReview() async {
        guard let context = projectContext else {
            state = .scopeReview
            taskSpec = TaskSpec()
            return
        }

        isDeterminingScope = true

        // Analyze answers for preference learning
        if let prefEngine = preferenceInferenceEngine {
            let projectID = currentTask?.project?.id
            prefEngine.analyzeAnswers(allAnsweredQuestions, projectID: projectID)
        }

        do {
            let summaries = buildAttachmentSummaries()
            let spec = try await intakeEngine.determineScope(
                taskDescription: taskDescription,
                projectContext: context,
                answers: allAnsweredQuestions,
                additionalContext: additionalNotes,
                projectName: selectedProject?.name,
                existingTaskSpec: taskSpec,
                taskID: currentTask?.id,
                attachmentSummaries: summaries
            )

            taskSpec = spec
            currentTask?.taskSpec = spec
            currentTask?.estimatedMinutes = spec.estimatedMinutes
            try? modelContext.save()

            observer?.intakeDidDetermineScope(
                spec.scope.rawValue,
                estimatedMinutes: spec.estimatedMinutes,
                taskID: currentTask?.id ?? UUID()
            )
        } catch {
            logger.error("Scope determination failed: \(error.localizedDescription)")
            taskSpec = TaskSpec()
        }

        isDeterminingScope = false
        state = .scopeReview
    }

    /// Revise the plan based on user feedback text.
    @MainActor
    func revisePlan(feedback: String) async {
        guard let context = projectContext else { return }

        isRevisingPlan = true

        // Combine original additional notes + new plan feedback
        let combinedContext = [additionalNotes, feedback]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")

        do {
            let summaries = buildAttachmentSummaries()
            let revisedSpec = try await intakeEngine.determineScope(
                taskDescription: taskDescription,
                projectContext: context,
                answers: allAnsweredQuestions,
                additionalContext: combinedContext,
                projectName: selectedProject?.name,
                existingTaskSpec: taskSpec,
                taskID: currentTask?.id,
                attachmentSummaries: summaries
            )

            taskSpec = revisedSpec
            currentTask?.taskSpec = revisedSpec
            currentTask?.estimatedMinutes = revisedSpec.estimatedMinutes
            try? modelContext.save()

            observer?.intakeDidDetermineScope(
                revisedSpec.scope.rawValue,
                estimatedMinutes: revisedSpec.estimatedMinutes,
                taskID: currentTask?.id ?? UUID()
            )
        } catch {
            logger.error("Plan revision failed: \(error.localizedDescription)")
        }

        planFeedback = ""
        isRevisingPlan = false
    }

    // MARK: - Approve & Execute

    @MainActor
    func approveSpec() {
        currentTask?.intakeCompleted = true
        if let spec = taskSpec {
            currentTask?.taskSpec = spec
        }
        try? modelContext.save()
    }

    @MainActor
    func runNow() async {
        // Re-entry guard — prevent duplicate pipeline runs
        guard !isRunning else {
            logger.warning("runNow() called while already running — ignoring")
            return
        }

        approveSpec()
        state = .executing
        isRunning = true
        startTime = Date()
        activityLog = []
        totalTokens = 0
        totalCostCents = 0

        guard let task = currentTask else {
            isRunning = false
            return
        }

        appendActivity(.milestone, "Starting task execution...")

        // Set progress to a state that AgentScheduler won't pick up.
        // The scheduler only picks up .fresh and .inProgress — use .investigating
        // which is outside that range and semantically correct.
        task.progressRaw = TaskProgress.investigating.rawValue
        try? modelContext.save()

        // Create pipeline
        let questionRouter = QuestionRouter()
        let pipeline = AgentPipeline(taskID: task.id, modelContext: modelContext, questionRouter: questionRouter)
        pipeline.observer = self
        pipeline.skipIntake = true
        pipeline.intelService = intelService
        pipeline.contextIndex = ProjectContextIndex(intelService: intelService)

        // MCP tool provider — per-project + global server configs
        let mcpServerManager = MCPServerManager()
        let projectPath = task.project?.localFolderPath
        pipeline.toolProvider = MCPToolProvider(
            serverManager: mcpServerManager,
            configLoader: { MCPConfigLoader.loadConfigs(projectPath: projectPath) }
        )
        // Pre-load tool catalog (await to ensure catalog is ready before pipeline.run())
        await pipeline.toolProvider?.refreshCatalog()

        activePipeline = pipeline

        // Register with scheduler so its pickUpAgentTasks() skips this task
        agentScheduler.registerExternalPipeline(taskID: task.id, pipeline: pipeline)

        // Run
        await pipeline.run()

        isRunning = false

        // Unregister from scheduler
        agentScheduler.unregisterExternalPipeline(taskID: task.id)

        if pipeline.phase == .completed {
            state = .completed
            appendActivity(.milestone, "Task completed successfully!")

            // Record knowledge via ProjectIntelService
            if let project = selectedProject {
                let answeredInsights = allAnsweredQuestions
                    .filter { $0.isAnswered }
                    .map { "[\($0.round)] \($0.question): \($0.resolvedAnswer)" }
                intelService.recordTaskCompletion(
                    project: project,
                    taskTitle: task.title,
                    filesChanged: [],
                    learnings: answeredInsights
                )
                appendActivity(.dev, "Knowledge recorded to .gus/gus-intel.json")
            }
        } else if pipeline.phase == .failed {
            state = .failed
            errorMessage = "Task execution failed"
            appendActivity(.error, "Task execution failed")
        }
    }

    @MainActor
    func queueForLater() {
        approveSpec()
        state = .queued
        currentTask?.progress = .fresh
        try? modelContext.save()

        // Add to the overnight tonight queue via AgentScheduler
        if let task = currentTask {
            agentScheduler.queueTaskForTonight(task: task, executionType: .agent)
            logger.info("Task queued for tonight: \(task.id.uuidString.prefix(8))")
        }

        appendActivity(.milestone, "Task queued for overnight execution")
    }

    @MainActor
    func cancelRun() {
        activePipeline?.isPaused = true
        isRunning = false
        state = .failed
        appendActivity(.milestone, "Task cancelled")
    }

    // MARK: - Pipeline Question Answer

    @MainActor
    func submitPipelineAnswer() {
        let answer = pipelineAnswerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, let pipeline = activePipeline else { return }

        pipelineAnswerText = ""
        pendingPipelineQuestion = nil

        appendActivity(.answer, "You answered: \(String(answer.prefix(100)))")

        // Post as TaskMessage
        let msg = TaskMessage(taskID: pipeline.taskID, content: answer, sender: .human, messageType: .text)
        modelContext.insert(msg)
        try? modelContext.save()

        // Mark awaiting messages as resolved
        let tid = pipeline.taskID
        let descriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == tid && $0.awaitingReply == true }
        )
        if let awaiting = try? modelContext.fetch(descriptor) {
            for m in awaiting { m.awaitingReply = false }
            try? modelContext.save()
        }

        // Resume pipeline from where it left off (not from scratch)
        Task {
            await pipeline.resume()
            isRunning = false
            if pipeline.phase == .completed {
                state = .completed
                appendActivity(.milestone, "Task completed!")
            }
        }
    }

    // MARK: - Reset

    @MainActor
    func resetForNewTask() {
        state = .projectSelection
        selectedProject = nil
        pendingFolderProject = nil
        taskDescription = ""
        attachedFiles = []
        currentTask = nil
        projectContext = nil
        scanSummary = ""
        currentQuestions = []
        allAnsweredQuestions = []
        questionRound = 0
        taskSpec = nil
        additionalNotes = ""
        readyToProceed = false
        planFeedback = ""
        isRevisingPlan = false
        activityLog = []
        totalTokens = 0
        totalCostCents = 0
        pendingPipelineQuestion = nil
        pipelineAnswerText = ""
        errorMessage = nil
        activePipeline = nil
        isRunning = false
        startTime = nil
        loadProjects()
    }

    // MARK: - Completed View Data

    /// Fetch all agent steps for the current task.
    @MainActor
    func fetchAgentSteps() -> [AgentStep] {
        guard let task = currentTask else { return [] }
        let taskID = task.id
        let descriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.stepNumber)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Fetch the execution summary message (last .summary type message for this task).
    @MainActor
    func fetchExecutionSummary() -> String? {
        guard let task = currentTask else { return nil }
        let taskID = task.id
        let descriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID && $0.messageTypeRaw == "summary" },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor))?.first?.content
    }

    /// Collect all artifact paths from agent steps + messages for the current task.
    @MainActor
    func fetchAllArtifactPaths() -> [String] {
        guard let task = currentTask else { return [] }
        let taskID = task.id

        var paths: Set<String> = []

        // From agent steps
        let stepDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        if let steps = try? modelContext.fetch(stepDescriptor) {
            for step in steps {
                for path in step.artifactPaths {
                    paths.insert(path)
                }
            }
        }

        // From messages
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        if let msgs = try? modelContext.fetch(msgDescriptor) {
            for msg in msgs {
                for path in msg.artifactPaths {
                    paths.insert(path)
                }
            }
        }

        return paths.sorted()
    }

    // MARK: - Activity Log Helpers

    private func appendActivity(_ category: ActivityLogEntry.Category, _ message: String, devDetail: String? = nil) {
        let entry = ActivityLogEntry(category: category, userMessage: message, devDetail: devDetail)
        activityLog.append(entry)
    }

    /// Audio cues may be invoked from pipeline async work; `NSSound` must run on the main actor.
    private func playSoundCue(_ event: SoundCueEvent) {
        Task { @MainActor in
            SoundCuePlayer.play(event)
        }
    }

    /// Convenience reference for PipelineObserver conformance
    private var observer: PipelineObserver? { self }
}

// MARK: - PipelineObserver Conformance

extension TaskIntakeViewModel: PipelineObserver {

    func pipelineDidChangePhase(_ phase: AgentPipeline.Phase, taskID: UUID) {
        currentPhase = phase
        let friendlyName: String = switch phase {
        case .recruitment: "Staffing roles..."
        case .intake: "Preparing..."
        case .intelligence: "Researching your task..."
        case .plan: "Planning execution steps..."
        case .implement: "Building..."
        case .verify: "Reviewing results..."
        case .handoff: "Finishing up..."
        case .completed: "Done!"
        case .paused: "Paused"
        case .failed: "Failed"
        case .awaitingHuman: "Waiting for your input..."
        case .waitingOnSubtasks: "Waiting for subtasks..."
        }
        appendActivity(.milestone, friendlyName, devDetail: "Phase: \(phase.rawValue)")

        switch phase {
        case .handoff:
            playSoundCue(.agentHandoff)
        case .awaitingHuman:
            playSoundCue(.humanNeeded)
        case .completed:
            playSoundCue(.taskComplete)
        case .failed:
            playSoundCue(.pipelineError)
        default:
            break
        }
    }

    func pipelineDidSendAPIRequest(provider: LLMProvider, model: String, promptTokens: Int, taskID: UUID) {
        appendActivity(.dev, "Calling \(provider.label)...", devDetail: "Model: \(model), prompt tokens: ~\(promptTokens)")
    }

    func pipelineDidReceiveAPIResponse(provider: LLMProvider, model: String, responseTokens: Int, costCents: Double, durationMs: Int, truncatedOutput: String, taskID: UUID) {
        totalTokens += responseTokens
        totalCostCents += costCents
        appendActivity(.dev, "Response received", devDetail: "\(provider.label) [\(model)] — \(responseTokens) tokens, \(durationMs)ms, $\(String(format: "%.4f", costCents / 100))\n\(truncatedOutput)")
    }

    func pipelineDidCreateStep(_ step: String, index: Int, total: Int, taskID: UUID) {
        appendActivity(.progress, "Step \(index + 1) of \(total): \(step)")
    }

    func pipelineDidCompleteStep(_ step: String, index: Int, output: String, taskID: UUID) {
        appendActivity(.progress, "Completed: \(step)", devDetail: String(output.prefix(500)))
    }

    func pipelineDidFailStep(_ step: String, index: Int, error: String, attempt: Int, maxAttempts: Int, taskID: UUID) {
        appendActivity(.error, "Step failed: \(step) (attempt \(attempt)/\(maxAttempts))", devDetail: error)
    }

    func pipelineDidPostQuestion(_ question: String, taskID: UUID) {
        pendingPipelineQuestion = question
        appendActivity(.question, question)
    }

    func pipelineDidReceiveAnswer(_ answer: String, taskID: UUID) {
        appendActivity(.answer, "Answer received", devDetail: answer)
    }

    func pipelineDidEncounterError(_ error: String, taskID: UUID) {
        appendActivity(.error, error)
        playSoundCue(.pipelineError)
    }

    func pipelineDidRecordCost(taskCents: Double, dailyCents: Double, taskID: UUID) {
        appendActivity(.dev, "Cost update", devDetail: "Task: $\(String(format: "%.4f", taskCents / 100)) | Daily: $\(String(format: "%.4f", dailyCents / 100))")
    }

    func pipelineDidPostMessage(_ content: String, type: String, taskID: UUID) {
        appendActivity(.dev, "[\(type)] \(String(content.prefix(200)))")
    }

    // Intake callbacks — logged for dev details
    func intakeDidScanContext(_ summary: String, taskID: UUID) {
        appendActivity(.milestone, "Project scanned", devDetail: summary)
    }

    func intakeDidGenerateQuestions(_ count: Int, round: Int, taskID: UUID) {
        appendActivity(.dev, "Generated \(count) questions (round \(round))")
        if count > 0 {
            playSoundCue(.humanNeeded)
        }
    }

    func intakeDidReceiveAnswer(question: String, answer: String, taskID: UUID) {
        appendActivity(.dev, "Q&A: \(String(question.prefix(40)))... → \(String(answer.prefix(40)))")
    }

    func intakeDidAutoFill(question: String, source: String, taskID: UUID) {
        appendActivity(.dev, "Auto-filled from \(source): \(String(question.prefix(60)))")
    }

    func intakeDidDetermineScope(_ scope: String, estimatedMinutes: Int, taskID: UUID) {
        appendActivity(.milestone, "Scope determined: \(scope) (~\(estimatedMinutes) min)")
    }

    func intakeDidSkipAll(taskID: UUID) {
        appendActivity(.milestone, "Questions skipped — Gus will figure it out")
    }
}
