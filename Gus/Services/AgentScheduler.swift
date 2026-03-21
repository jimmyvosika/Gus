import Foundation
import SwiftData
import Combine
import os

/// Orchestrates overnight batch execution of auto-execute WorkItems.
/// Runs eligible items in isolated WorkbenchSessions during a configurable
/// time window, gated by PolicyEngine overnight restrictions.
@Observable
final class AgentScheduler: @unchecked Sendable {
    private let modelContext: ModelContext
    private let workbenchManager: WorkbenchManager
    private let policyEngine: PolicyEngine
    var whatsAppService: WhatsAppService?
    var questionRouter: QuestionRouter?
    var idleDetectionService: IdleDetectionService?
    var calendarService: CalendarService?
    var ollamaService: OllamaService?
    var healthTracker: ProviderHealthTracker?
    var qualityGate: QualityGate?
    var learningService: ModelLearningService?
    var bitNetService: BitNetService?
    var sanityChecker: ModelSanityChecker?
    var councilOrchestrator: CouncilOrchestrator?
    var personalityRegistry: PersonalityRegistry?
    var personalityDiscovery: PersonalityDiscovery?
    var calibrationEngine: PersonalityCalibrationEngine?
    /// Role recruitment service — staffs tasks with best-fit roles per phase.
    var roleRecruitmentService: RoleRecruitmentService?
    var roleCalibrationEngine: RoleCalibrationEngine?
    var calibratedModelSelector: CalibratedModelSelector?
    private var calibrationTask: Task<Void, Never>?
    var blastRadiusGuard: BlastRadiusGuard?
    var tokenBudgetMonitor: TokenBudgetMonitor?
    var budgetEnforcementService: BudgetEnforcementService?
    var auditLedger: AuditLedgerService?
    /// Optional outcome tracker — when set, pipeline records inferred outcomes on verification failure (Phase D).
    var outcomeTracker: OutcomeTracker?
    private(set) var powerScheduler = PowerScheduler()
    private(set) var activePipelines: [UUID: AgentPipeline] = [:]
    private let logger = Logger(subsystem: "com.gus", category: "AgentScheduler")

    // MARK: - Configuration (persisted via UserDefaults)

    var isEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "overnight.enabled")
            updatePowerSchedule()
        }
    }
    var startHour: Int = 2 {
        didSet {
            UserDefaults.standard.set(startHour, forKey: "overnight.startHour")
            if isEnabled && powerScheduler.wakeEnabled {
                powerScheduler.scheduleNextWake(startHour: startHour)
            }
        }
    }
    var endHour: Int = 6 {
        didSet { UserDefaults.standard.set(endHour, forKey: "overnight.endHour") }
    }
    var maxConcurrentSessions: Int = 2 {
        didSet { UserDefaults.standard.set(maxConcurrentSessions, forKey: "overnight.maxConcurrent") }
    }

    // MARK: - Runtime State

    private(set) var batchState: OvernightBatchStatus = .idle
    private(set) var currentBatchID: UUID? = nil
    private var activeBatchSessionIDs: Set<UUID> = []
    private var executionQueue: [WorkItem] = []
    private var tonightEntryQueue: [TonightQueueEntry] = [] // Tonight's manual queue entries
    private var itemToSessionMap: [UUID: UUID] = [:] // WorkItem ID → Session ID
    private var entryToSessionMap: [UUID: UUID] = [:] // TonightQueueEntry ID → Session ID
    private var timer: AnyCancellable?
    private var sessionObserver: Any?
    private var queueRequestObserver: Any?
    private var resumePipelineObserver: Any?
    private var taskCompletionObserver: Any?
    private var emailSyncObserver: Any?
    private var subtaskSpawnObserver: NSObjectProtocol?

    // MARK: - Init

    init(modelContext: ModelContext, workbenchManager: WorkbenchManager) {
        self.modelContext = modelContext
        self.workbenchManager = workbenchManager
        self.policyEngine = PolicyEngine(modelContext: modelContext)

        // Load persisted config
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: "overnight.enabled")
        let savedStart = defaults.integer(forKey: "overnight.startHour")
        startHour = (defaults.object(forKey: "overnight.startHour") != nil) ? savedStart : 2
        let savedEnd = defaults.integer(forKey: "overnight.endHour")
        endHour = savedEnd > 0 ? savedEnd : 6
        let savedMax = defaults.integer(forKey: "overnight.maxConcurrent")
        maxConcurrentSessions = savedMax > 0 ? savedMax : 2

        // Recover queue entries stuck at "running" from a previous app session
        recoverOrphanedQueueEntries()
        recoverOrphanedCouncilSessions()

        // Poll every 60 seconds (NudgeService pattern)
        timer = Timer.publish(every: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }

        // Observe workbench session changes to detect completion
        sessionObserver = NotificationCenter.default.addObserver(
            forName: .workbenchSessionDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.checkSessionCompletions()
        }

        // Observe queue requests from ProjectTasksView (which doesn't have scheduler access)
        queueRequestObserver = NotificationCenter.default.addObserver(
            forName: .queueTaskForTonightRequested,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleQueueTaskRequest(notification)
        }

        // Observe resume requests from TaskChatViewModel (user replied to awaiting_review task)
        resumePipelineObserver = NotificationCenter.default.addObserver(
            forName: .resumeAgentPipelineRequested,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let taskID = notification.userInfo?["taskID"] as? UUID else { return }
            self?.resumeOrStartPipeline(for: taskID)
        }

        // Observe task completions for waiting-on-task unblock
        taskCompletionObserver = NotificationCenter.default.addObserver(
            forName: .taskDidComplete,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let taskID = notification.userInfo?["taskID"] as? UUID else { return }
            self?.checkTaskCompletionUnblocks(completedTaskID: taskID)
        }

        // Observe email sync completions for waiting-on-human/external unblock
        emailSyncObserver = NotificationCenter.default.addObserver(
            forName: .emailSyncDidComplete,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.checkEmailUnblocks()
        }

        // Observe subtask spawning — start child pipelines
        subtaskSpawnObserver = NotificationCenter.default.addObserver(
            forName: .subtasksDidSpawn,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let parentTaskID = notification.userInfo?["parentTaskID"] as? UUID else { return }
            self?.startChildPipelines(forParentTaskID: parentTaskID)
        }

        // Set up power scheduler for wake-from-sleep support
        powerScheduler.startObservingWake { [weak self] in
            self?.tick()
        }
        if isEnabled && powerScheduler.wakeEnabled {
            powerScheduler.scheduleNextWake(startHour: startHour)
        }

        // Recover any agent pipelines that were interrupted by app quit/crash
        recoverInterruptedPipelines()
    }

    deinit {
        timer?.cancel()
        powerScheduler.stopObserving()
        if let observer = sessionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = queueRequestObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = resumePipelineObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = taskCompletionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = emailSyncObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let obs = subtaskSpawnObserver { NotificationCenter.default.removeObserver(obs) }
    }

    // MARK: - Time Window

    /// Check if the given date falls within the overnight execution window.
    func isWithinOvernightWindow(date: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        if startHour > endHour {
            // Wraps midnight: e.g., 23-6 means hours 23,0,1,2,3,4,5
            return hour >= startHour || hour < endHour
        } else if startHour == endHour {
            // Same hour: treat as a 1-hour window (e.g., 5 AM → runs at hour 5)
            return hour == startHour
        } else {
            // Same-day window: e.g., 1-6
            return hour >= startHour && hour < endHour
        }
    }

    /// Next scheduled batch start time, or nil if disabled.
    var nextScheduledRun: Date? {
        guard isEnabled else { return nil }
        let cal = Calendar.current
        let now = Date()
        var components = cal.dateComponents([.year, .month, .day], from: now)
        components.hour = startHour
        components.minute = 0
        components.second = 0

        guard var candidate = cal.date(from: components) else { return nil }
        if candidate <= now {
            candidate = cal.date(byAdding: .day, value: 1, to: candidate) ?? candidate
        }
        return candidate
    }

    // MARK: - Scheduling Context

    func buildSchedulingContext() -> SchedulingContext {
        SchedulingContext(
            isOvernightWindow: isWithinOvernightWindow(),
            isUserIdle: idleDetectionService?.isIdle ?? false,
            idleLevel: idleDetectionService?.idleLevel ?? .active,
            isBusy: calendarService?.isBusy ?? false,
            isPreMeetingBuffer: calendarService?.isInPreMeetingBuffer ?? false,
            isFocusBlock: calendarService?.isFocusBlock ?? false
        )
    }

    // MARK: - Tick (called every 60s)

    private func tick() {
        guard isEnabled else {
            // Even when overnight batch is disabled, pick up agent tasks and check escalations
            pickUpAgentTasks()
            questionRouter?.checkEscalations()
            cleanupCompletedPipelines()
            return
        }

        switch batchState {
        case .idle, .reviewed:
            if isWithinOvernightWindow() {
                startBatch()
            }
        case .running:
            if !isWithinOvernightWindow() && executionQueue.isEmpty && tonightEntryQueue.isEmpty && activeBatchSessionIDs.isEmpty {
                finalizeBatch(status: .completed)
            } else {
                fillConcurrencySlots()
            }
        default:
            break // completed/failed: wait for review before next run
        }

        // Always pick up eligible AI tasks and check escalations
        pickUpAgentTasks()
        questionRouter?.checkEscalations()
        cleanupCompletedPipelines()

        // Calibration: check weekly (Sunday) and incremental (if roles/models changed)
        checkCalibrationSchedule()
    }

    // MARK: - Calibration Schedule

    private func checkCalibrationSchedule() {
        guard let engine = roleCalibrationEngine else { return }

        // Don't run calibration while tasks are executing (GPU contention)
        guard activePipelines.isEmpty else { return }

        // Early exit if not overnight — no Task needed
        guard isWithinOvernightWindow() else { return }

        // Only one calibration task at a time
        guard calibrationTask == nil || calibrationTask?.isCancelled == true else { return }

        let calendar = Calendar.current
        let now = Date()
        let isSunday = calendar.component(.weekday, from: now) == 1

        calibrationTask = Task { [weak self] in
            if isSunday {
                guard let self else { return }
                let alreadyRan = await self.checkCalibrationRanToday(engine: engine)
                if !alreadyRan {
                    self.logger.info("Triggering weekly calibration (standard mode)")
                    await engine.runCalibrationIfIdle(mode: .standard)
                }
            } else {
                let changed = await engine.hasChangedSinceLastRun()
                if changed {
                    guard let self else { return }
                    let alreadyRan = await self.checkCalibrationRanToday(engine: engine)
                    if !alreadyRan {
                        self.logger.info("Triggering incremental calibration (quick mode)")
                        await engine.runCalibrationIfIdle(mode: .quick)
                    }
                }
            }
            await MainActor.run { [weak self] in self?.calibrationTask = nil }
        }
    }

    private func checkCalibrationRanToday(engine: RoleCalibrationEngine) async -> Bool {
        guard let lastRan = await engine.lastCalibrationCompletedAt else { return false }
        return Calendar.current.isDateInToday(lastRan)
    }

    // MARK: - Resource Budget

    /// Total capacity units available (2 units per concurrency slot).
    private var resourceBudget: Int { maxConcurrentSessions * 2 }

    /// Currently consumed capacity units across all active work.
    private var usedResourceUnits: Int {
        var units = 0
        for (taskID, _) in activePipelines {
            units += currentPipelineWeight(taskID: taskID).capacityUnits
        }
        // Batch sessions count as moderate
        units += activeBatchSessionIDs.count * ResourceWeight.moderate.capacityUnits
        return units
    }

    private func currentPipelineWeight(taskID: UUID) -> ResourceWeight {
        let tid = taskID
        let runningRaw = AgentStepStatus.running.rawValue
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate {
            $0.taskID == tid && $0.statusRaw == runningRaw
        })
        guard let steps = try? modelContext.fetch(descriptor), let step = steps.first else {
            return .lightweight
        }
        return step.weight
    }

    // MARK: - Time-of-Day Gating

    /// During daytime, tasks with heavyweight pending steps are deferred to overnight.
    private func isEligibleByTimeOfDay(task: ProjectTask) -> Bool {
        let context = buildSchedulingContext()

        // If heavyweight tasks are allowed, everything is eligible
        if context.allowsHeavyweight { return true }

        // Check if this task has heavyweight pending steps
        let tid = task.id
        let pendingRaw = AgentStepStatus.pending.rawValue
        let heavyRaw = ResourceWeight.heavyweight.rawValue
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate {
            $0.taskID == tid && $0.statusRaw == pendingRaw && $0.resourceWeight == heavyRaw
        })
        let heavySteps = (try? modelContext.fetch(descriptor)) ?? []

        // If no heavy steps, it's lightweight/moderate — check moderate eligibility
        if heavySteps.isEmpty { return context.allowsModerate }

        // Has heavyweight steps and we can't run heavyweight: defer
        return false
    }

    // MARK: - Agent Task Auto-Pickup

    /// Query OutcomeRecord for a task and compute a learning signal adjustment.
    /// Returns (adjustment, description) where adjustment is typically -10 to +5.
    private func computeLearningSignalAdjustment(taskID: UUID) -> (adjustment: Double, description: String) {
        let descriptor = FetchDescriptor<OutcomeRecord>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        guard let records = try? modelContext.fetch(descriptor), !records.isEmpty else {
            return (0, "no outcome history")
        }
        
        // Weight outcomes by recency (recent outcomes matter more)
        let now = Date()
        var weightedScore: Double = 0
        var totalWeight: Double = 0
        
        for record in records {
            let ageDays = now.timeIntervalSince(record.recordedAt) / 86400.0
            let recencyWeight = max(0.1, 1.0 - (ageDays / 90.0)) // Decay over 90 days
            let signalWeight = record.weight
            let combinedWeight = recencyWeight * signalWeight
            
            weightedScore += record.signal.qualityScore * combinedWeight
            totalWeight += combinedWeight
        }
        
        guard totalWeight > 0 else {
            return (0, "no weighted outcomes")
        }
        
        let avgQuality = weightedScore / totalWeight
        // Map quality (0-100) to adjustment (-10 to +5)
        // 100 (accepted) → +5, 50 (neutral) → 0, 10 (reopened) → -10
        let adjustment = ((avgQuality - 50.0) / 50.0) * 7.5 // Scale to roughly -7.5 to +7.5, then clamp
        let clampedAdjustment = max(-10.0, min(5.0, adjustment))
        
        let signalCount = records.count
        let description = String(format: "outcome history: %.0f%% avg (n=%d, adj=%.1f)", avgQuality, signalCount, clampedAdjustment)
        
        return (clampedAdjustment, description)
    }

    /// Compute a human-readable breakdown of task scoring factors for DecisionRecord reasoning.
    private func computeScoringBreakdown(
        task: ProjectTask,
        score: Double,
        resourceWeight: ResourceWeight,
        learningAdjustment: Double = 0,
        learningDescription: String = ""
    ) -> String {
        var factors: [String] = []
        
        // 1. Urgency
        if task.isUrgent {
            factors.append("urgent (+50)")
        }
        
        // 2. Age
        let ageSeconds = Date().timeIntervalSince(task.createdAt)
        let ageDays = ageSeconds / 86400.0
        let ageContribution = min(ageDays, 30)
        if ageContribution > 0 {
            factors.append(String(format: "age %.1f days (+%.1f)", ageDays, ageContribution))
        }
        
        // 3. Project priority boost
        let priorityBoost = task.project?.priorityBoost ?? 1.0
        if priorityBoost != 1.0 {
            factors.append(String(format: "project priority boost (×%.2f)", priorityBoost))
        }
        
        // 4. Quick-win bonus (estimated time)
        if task.estimatedMinutes > 0 {
            let quickWin = max(0, 20.0 - Double(task.estimatedMinutes) / 6.0)
            if quickWin > 0 {
                factors.append(String(format: "quick-win bonus (%d min, +%.1f)", task.estimatedMinutes, quickWin))
            }
        } else {
            factors.append("quick-win bonus (unknown time, +10)")
        }
        
        // 5. Resource weight × time-of-day
        let hour = Calendar.current.component(.hour, from: Date())
        let isOvernight = hour >= 22 || hour < 6
        switch resourceWeight {
        case .lightweight:
            if !isOvernight {
                factors.append("lightweight + daytime bonus (+10)")
            } else {
                factors.append("lightweight (no time bonus)")
            }
        case .moderate:
            factors.append("moderate (neutral)")
        case .heavyweight:
            if isOvernight {
                factors.append("heavyweight + overnight bonus (+15)")
            } else {
                factors.append("heavyweight - daytime penalty (-10)")
            }
        }
        
        // 6. Progress bonus
        if task.progressRaw == TaskProgress.inProgress.rawValue {
            factors.append("in-progress bonus (+5)")
        }
        
        // 7. Learning signal (Phase B Slice 2)
        if learningAdjustment != 0 {
            factors.append(String(format: "learning signal (%@, %.1f)", learningDescription, learningAdjustment))
        } else if !learningDescription.isEmpty {
            factors.append(String(format: "learning signal (%@)", learningDescription))
        }
        
        return String(format: "Score: %.2f. Factors: %@", score, factors.joined(separator: ", "))
    }

    /// Discover AI-owned tasks eligible for autonomous pipeline execution and start pipelines.
    private func pickUpAgentTasks() {
        let availableUnits = resourceBudget - usedResourceUnits
        guard availableUnits > 0 else { return }

        // Query AI-owned tasks that are not completed and are fresh or in-progress
        let aiOwner = TaskOwner.ai.rawValue
        let freshRaw = TaskProgress.fresh.rawValue
        let inProgressRaw = TaskProgress.inProgress.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate {
                $0.ownerRaw == aiOwner && !$0.isCompleted &&
                ($0.progressRaw == freshRaw || $0.progressRaw == inProgressRaw)
            }
        )
        guard let candidates = try? modelContext.fetch(descriptor), !candidates.isEmpty else { return }

        // Filter out tasks already in active pipelines and those ineligible by time of day
        let activePipelineTaskIDs = Set(activePipelines.keys)
        let eligible = candidates.filter {
            !activePipelineTaskIDs.contains($0.id) && isEligibleByTimeOfDay(task: $0)
        }
        guard !eligible.isEmpty else { return }

        // Score candidates with TaskScorer, then augment with learning signals (Phase B Slice 2)
        let resourceWeight = ResourceWeight.lightweight // default for pickup scoring
        let scored: [(ProjectTask, Double, Double, String)] = eligible.map { task in
            let scorable = TaskScorer.ScorableTask(
                taskID: task.id,
                isUrgent: task.isUrgent,
                createdAt: task.createdAt,
                estimatedMinutes: task.estimatedMinutes,
                projectPriorityBoost: task.project?.priorityBoost ?? 1.0,
                resourceWeight: resourceWeight,
                ownerRaw: task.ownerRaw,
                progressRaw: task.progressRaw
            )
            let baseScore = TaskScorer.score(scorable)
            
            // Phase B Slice 2: Augment with learning signal (bounded, non-breaking)
            let (learningAdjustment, learningDescription) = computeLearningSignalAdjustment(taskID: task.id)
            let finalScore = baseScore + learningAdjustment
            
            return (task, baseScore, learningAdjustment, learningDescription)
        }.sorted { $0.1 + $0.2 > $1.1 + $1.2 } // Sort by final score (base + learning)

        // Start pipelines while budget allows (new pipelines start lightweight)
        var remainingUnits = availableUnits
        let candidateCount = scored.count
        for (pickRank, (task, baseScore, learningAdjustment, learningDescription)) in scored.enumerated() {
            let cost = ResourceWeight.lightweight.capacityUnits // New pipelines start lightweight
            guard remainingUnits >= cost else { break }
            
            let finalScore = baseScore + learningAdjustment
            
            // Phase B Slice 1+2: Create DecisionRecord for task selection traceability (includes learning signal)
            let breakdown = computeScoringBreakdown(
                task: task,
                score: finalScore,
                resourceWeight: resourceWeight,
                learningAdjustment: learningAdjustment,
                learningDescription: learningDescription
            )
            // Phase E Slice 3B.2: trace confidence = rank strength within the scored cohort (not finalScore/100).
            let traceConfidence = Self.rankBasedTaskPickTraceConfidence(rankZeroBased: pickRank, candidateCount: candidateCount)
            let traceLine = String(
                format: "Trace confidence %.2f: rank %d of %d among scored candidates (relative pick strength, not model probability).",
                traceConfidence,
                pickRank + 1,
                candidateCount
            )
            let reasoningWithTrace = breakdown + "\n" + traceLine
            let record = DecisionRecord(
                initiator: "agent_scheduler",
                sourceCommand: task.title,
                chosenProvider: "task_scorer",
                chosenModel: String(format: "score_%.2f", finalScore),
                alternativesConsidered: scored.filter { $0.0.id != task.id }.map { String(format: "%@ (%.2f)", $0.0.title, $0.1 + $0.2) },
                selectionReasoning: reasoningWithTrace,
                modelExecutionMode: "local",
                escalationOccurred: false,
                escalationReason: nil,
                confidence: traceConfidence,
                reasoningSummary: reasoningWithTrace,
                confidenceSource: DecisionRecord.confidenceSourceSchedulerRank,
                fallbackUsed: false,
                fallbackPath: nil,
                retryCount: 0,
                safetyOutcome: .bypassed,
                policyDecision: nil,
                policyReason: nil,
                verifierOutcome: nil,
                qualityGrade: nil,
                refinementScore: nil,
                qualityIssues: nil,
                qualitySource: nil,
                executionOutcome: .succeeded,
                affectedResourceIDs: [task.id.uuidString],
                errorDetail: nil,
                estimatedCostCents: 0,
                actualTokensUsed: nil,
                shouldPersist: false, // Task selection is routine; DecisionPersistence will determine persistence
                persistedAt: nil
            )
            
            // Persist asynchronously (DecisionPersistence requires @MainActor)
            Task { @MainActor in
                let persistence = DecisionPersistence(modelContext: modelContext)
                await persistence.persist(record)
            }
            
            startAgentPipeline(for: task.id)
            remainingUnits -= cost
            logger.info("Auto-picked up AI task for pipeline: \(task.title) (\(task.id)), base: \(baseScore), learning: \(learningAdjustment), final: \(finalScore)")
        }
    }

    // MARK: - Batch Lifecycle

    /// Start a new overnight batch with auto-execute WorkItems + tonight's queue entries.
    func startBatch() {
        // Reset Claude CLI cache so retries re-check the filesystem
        ClaudeBinaryResolver.resetCache()

        let eligible = fetchEligibleWorkItems()
        let tonightEntries = fetchPendingQueueEntries()

        guard !eligible.isEmpty || !tonightEntries.isEmpty else {
            logger.info("No eligible work items or tonight queue entries for overnight batch")
            return
        }

        let sorted = topologicalSort(items: eligible)
        let totalCount = tonightEntries.count + sorted.count

        let batch = OvernightBatch()
        batch.startedAt = Date()
        batch.status = .running
        batch.totalItems = totalCount
        batch.workItemIDs = sorted.map { $0.id }
        modelContext.insert(batch)
        try? modelContext.save()

        currentBatchID = batch.id
        batchState = .running
        executionQueue = sorted
        tonightEntryQueue = tonightEntries
        activeBatchSessionIDs = []
        itemToSessionMap = [:]
        entryToSessionMap = [:]

        logger.info("Started overnight batch \(batch.id) with \(sorted.count) auto-execute items + \(tonightEntries.count) tonight queue entries")

        // Enable overnight mode on policy engine (stricter rules)
        policyEngine.isOvernightMode = true

        fillConcurrencySlots()

        NotificationCenter.default.post(name: .overnightBatchDidChange, object: nil)
    }

    /// Fill available concurrency slots with tonight queue entries first, then auto-execute items.
    private func fillConcurrencySlots() {
        // Priority 1: Tonight queue entries (user-curated, run first)
        while activeBatchSessionIDs.count < maxConcurrentSessions && !tonightEntryQueue.isEmpty {
            let entry = tonightEntryQueue.removeFirst()
            startQueueEntry(entry)
        }

        // Priority 2: Auto-execute WorkItems (round-robin by project)
        while activeBatchSessionIDs.count < maxConcurrentSessions && !executionQueue.isEmpty {
            let runningProjectIDs = runningProjectIDSet()

            let nextIndex: Int
            if !runningProjectIDs.isEmpty {
                nextIndex = executionQueue.firstIndex { item in
                    if let projectID = item.project?.id {
                        return !runningProjectIDs.contains(projectID)
                    }
                    return true // unassigned items can always run
                } ?? 0
            } else {
                nextIndex = 0
            }

            let item = executionQueue.remove(at: nextIndex)
            startWorkItem(item)
        }
    }

    /// Execute a single work item as a WorkbenchSession.
    private func startWorkItem(_ item: WorkItem) {
        let cmd = item.commandTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else {
            logger.warning("WorkItem \(item.id) has empty commandTemplate, skipping")
            markItemFailed(item)
            return
        }
        // Reject bare single-word commands that aren't paths — they're almost never valid
        // (e.g., "Build" instead of "xcodebuild -scheme Gus build")
        if !cmd.contains(" ") && !cmd.contains("/") && !cmd.hasPrefix("~") {
            logger.warning("WorkItem \(item.id) has invalid bare command '\(cmd)', skipping")
            markItemFailed(item)
            return
        }

        // Policy check with overnight restrictions
        let request = PolicyRequest(
            sessionID: "overnight-\(item.id.uuidString.prefix(8))",
            agent: "overnight-scheduler",
            tool: "Bash",
            arguments: ["command": item.commandTemplate],
            cwd: item.project?.localFolderPath
        )
        let decision = policyEngine.evaluate(request: request)

        guard decision.decision == "approve" else {
            logger.warning("Policy denied overnight execution of \(item.title): \(decision.reason ?? "")")
            markItemFailed(item)
            return
        }

        let workingDir = item.project?.localFolderPath ?? ""
        let session = workbenchManager.startSession(
            command: item.commandTemplate,
            workingDirectory: workingDir,
            projectID: item.project?.id,
            agent: .any,
            label: "Overnight: \(item.title)"
        )

        activeBatchSessionIDs.insert(session.id)
        itemToSessionMap[item.id] = session.id

        // Update batch record with session ID
        if let batch = fetchBatch(id: currentBatchID) {
            var sids = batch.sessionIDs
            sids.append(session.id)
            batch.sessionIDs = sids
            try? modelContext.save()
        }

        // Update work item status to in-progress
        item.statusRaw = WorkItemStatus.inProgress.rawValue
        try? modelContext.save()

        logger.info("Started overnight session \(session.id) for item: \(item.title)")
    }

    /// Execute a tonight queue entry as a WorkbenchSession.
    /// Tonight queue entries skip the PolicyEngine check because they are
    /// user-curated — the user explicitly queued these tasks, which serves
    /// as approval. Policy checks still apply to auto-execute WorkItems.
    private func startQueueEntry(_ entry: TonightQueueEntry) {
        var command = entry.command

        // Resolve working directory: fall back to project folder if empty
        if entry.workingDirectory.isEmpty, let pid = entry.projectID {
            let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == pid })
            if let project = try? modelContext.fetch(descriptor).first,
               !project.localFolderPath.isEmpty {
                entry.workingDirectory = project.localFolderPath
                logger.info("Resolved working directory from project: \(project.localFolderPath)")
            }
        }

        // Validate working directory if set
        if !entry.workingDirectory.isEmpty {
            var isDir: ObjCBool = false
            if !FileManager.default.fileExists(atPath: entry.workingDirectory, isDirectory: &isDir) || !isDir.boolValue {
                let reason = "Working directory not found: \(entry.workingDirectory)"
                logger.warning("Working directory not found: \(entry.workingDirectory)")
                entry.status = .failed
                entry.failureReason = reason
                if let batch = fetchBatch(id: currentBatchID) { batch.failedItems += 1 }
                try? modelContext.save()
                return
            }
            if !FileManager.default.isWritableFile(atPath: entry.workingDirectory) {
                let reason = "No write permission for: \(entry.workingDirectory)"
                logger.warning("No write permission for: \(entry.workingDirectory)")
                entry.status = .failed
                entry.failureReason = reason
                if let batch = fetchBatch(id: currentBatchID) { batch.failedItems += 1 }
                try? modelContext.save()
                return
            }
        }

        // Build prompt with output format and user notes
        var prompt = entry.command
        let format = entry.outputFormat
        if entry.executionType == .agent {
            if format != .markdown {
                prompt = "Output format: \(format.label) (.\(format.fileExtension)). Save files to the working directory.\n\n\(prompt)"
            }
            if !entry.notes.isEmpty {
                prompt = "Context/Notes from user:\n\(entry.notes)\n\n\(prompt)"
            }
        }

        // Route execution based on provider
        let provider = entry.provider

        if provider == .claudeCode || (entry.executionType == .shell) {
            // CLI-based execution (Claude Code or shell commands)
            if entry.executionType == .agent {
                guard let agentCommand = ClaudeBinaryResolver.buildCommand(prompt: prompt, cwd: entry.workingDirectory) else {
                    let reason = "Claude CLI not available — install Claude Code or check PATH"
                    logger.warning("Claude CLI not available, skipping agent entry: \(entry.label)")
                    entry.status = .failed
                    entry.failureReason = reason
                    if let batch = fetchBatch(id: currentBatchID) {
                        batch.failedItems += 1
                    }
                    try? modelContext.save()
                    if let service = whatsAppService, service.isEnabled {
                        let label = entry.label
                        Task { await service.sendPolicyAlert(tool: "Claude CLI", risk: "high", decision: "failed: \(label) — \(reason)") }
                    }
                    return
                }
                command = agentCommand
            }

            guard !command.isEmpty else {
                let reason = "Empty command — edit the queue entry to add a command or prompt"
                logger.warning("TonightQueueEntry \(entry.id) has empty command, skipping")
                entry.status = .skipped
                entry.failureReason = reason
                if let batch = fetchBatch(id: currentBatchID) {
                    batch.failedItems += 1
                }
                try? modelContext.save()
                return
            }

            let session = workbenchManager.startSession(
                command: command,
                workingDirectory: entry.workingDirectory,
                projectID: entry.projectID,
                agent: entry.executionType == .agent ? .claudeCode : .any,
                label: "Tonight: \(entry.label)"
            )

            entry.status = .running
            entry.sessionID = session.id
            activeBatchSessionIDs.insert(session.id)
            entryToSessionMap[entry.id] = session.id

            if let batch = fetchBatch(id: currentBatchID) {
                var sids = batch.sessionIDs
                sids.append(session.id)
                batch.sessionIDs = sids
            }

            try? modelContext.save()
            logger.info("Started tonight queue session \(session.id) for: \(entry.label)")

        } else if provider.requiresAPIKey {
            // API-based execution (OpenAI, Gemini, Grok)
            guard let keychainKey = provider.apiKeychainKey,
                  let apiKey = KeychainHelper.load(key: keychainKey), !apiKey.isEmpty else {
                let reason = "\(provider.label) API key not configured"
                logger.warning("\(provider.label) API key missing, skipping: \(entry.label)")
                entry.status = .failed
                entry.failureReason = reason
                if let batch = fetchBatch(id: currentBatchID) {
                    batch.failedItems += 1
                }
                try? modelContext.save()
                return
            }

            // Create a WorkbenchSession for tracking (even though execution is via HTTP)
            let session = workbenchManager.startSession(
                command: "[\(provider.label)] \(String(prompt.prefix(100)))",
                workingDirectory: entry.workingDirectory,
                projectID: entry.projectID,
                agent: .any,
                label: "Tonight: \(entry.label) [\(provider.label)]"
            )

            entry.status = .running
            entry.sessionID = session.id
            activeBatchSessionIDs.insert(session.id)
            entryToSessionMap[entry.id] = session.id

            if let batch = fetchBatch(id: currentBatchID) {
                var sids = batch.sessionIDs
                sids.append(session.id)
                batch.sessionIDs = sids
            }

            try? modelContext.save()
            logger.info("Started API execution [\(provider.label)] session \(session.id) for: \(entry.label)")

            // Execute asynchronously via API — capture only Sendable values
            let outputPath = entry.workingDirectory
            let outputFormat = entry.outputFormat
            let entryLabel = entry.label
            let sessionID = session.id
            let logPath = session.logFilePath
            let wm = workbenchManager

            Task { @MainActor in
                do {
                    let result = try await APIProviderExecutor.execute(
                        provider: provider,
                        prompt: prompt,
                        model: nil,
                        apiKey: apiKey,
                        outputPath: outputPath,
                        outputFormat: outputFormat,
                        label: entryLabel
                    )

                    // Write output to log file for the session
                    try? result.output.write(toFile: logPath, atomically: true, encoding: .utf8)

                    // Update session to reflect completion
                    if let sess = wm.allSessions().first(where: { $0.id == sessionID }) {
                        sess.exitCode = result.exitCode
                        sess.outputBytes = result.output.utf8.count
                        sess.statusRaw = result.exitCode == 0 ? WorkbenchStatus.stopped.rawValue : WorkbenchStatus.failed.rawValue
                        sess.stoppedAt = Date()
                    }
                    NotificationCenter.default.post(name: .workbenchSessionDidChange, object: nil)
                } catch {
                    if let sess = wm.allSessions().first(where: { $0.id == sessionID }) {
                        sess.exitCode = 1
                        sess.statusRaw = WorkbenchStatus.failed.rawValue
                        sess.stoppedAt = Date()
                    }
                    NotificationCenter.default.post(name: .workbenchSessionDidChange, object: nil)
                }
            }

        } else {
            let reason = "Unsupported provider: \(provider.label)"
            logger.warning("Unsupported provider \(provider.rawValue) for entry: \(entry.label)")
            entry.status = .failed
            entry.failureReason = reason
            if let batch = fetchBatch(id: currentBatchID) { batch.failedItems += 1 }
            try? modelContext.save()
        }
    }

    // MARK: - Session Completion Monitoring

    private func checkSessionCompletions() {
        guard batchState == .running else { return }

        let sessions = workbenchManager.allSessions()
        var completedSessionIDs: [UUID] = []

        for sessionID in activeBatchSessionIDs {
            guard let session = sessions.first(where: { $0.id == sessionID }) else { continue }
            guard !session.isActive else { continue } // still running

            completedSessionIDs.append(sessionID)

            // Check if this is a tonight queue entry
            if let (entryID, _) = entryToSessionMap.first(where: { $0.value == sessionID }) {
                let entries = fetchTonightQueue()
                if let entry = entries.first(where: { $0.id == entryID }) {
                    if session.exitCode == 0 {
                        entry.status = .completed
                        if let batch = fetchBatch(id: currentBatchID) {
                            batch.completedItems += 1
                        }
                        logger.info("Tonight queue entry completed: \(entry.label)")
                    } else {
                        entry.status = .failed
                        if let batch = fetchBatch(id: currentBatchID) {
                            batch.failedItems += 1
                        }
                        logger.warning("Tonight queue entry failed (exit \(session.exitCode)): \(entry.label)")
                    }
                }
            }

            // Check if this is a work item session
            if let (itemID, _) = itemToSessionMap.first(where: { $0.value == sessionID }) {
                let allItems = fetchAllWorkItems()
                if let item = allItems.first(where: { $0.id == itemID }) {
                    if session.exitCode == 0 {
                        item.statusRaw = WorkItemStatus.completed.rawValue
                        item.completedAt = Date()
                        if let batch = fetchBatch(id: currentBatchID) {
                            batch.completedItems += 1
                        }
                        logger.info("Overnight item completed: \(item.title)")
                    } else {
                        item.statusRaw = WorkItemStatus.open.rawValue // reset for retry
                        if let batch = fetchBatch(id: currentBatchID) {
                            batch.failedItems += 1
                        }
                        logger.warning("Overnight item failed (exit \(session.exitCode)): \(item.title)")
                    }
                }
            }
        }

        for sid in completedSessionIDs {
            activeBatchSessionIDs.remove(sid)
        }

        try? modelContext.save()

        // Check if batch is done
        if executionQueue.isEmpty && tonightEntryQueue.isEmpty && activeBatchSessionIDs.isEmpty {
            let batchFailedCount = fetchBatch(id: currentBatchID)?.failedItems ?? 0
            let status: OvernightBatchStatus = batchFailedCount > 0 ? .failed : .completed
            finalizeBatch(status: status)
        } else {
            fillConcurrencySlots()
        }
    }

    private func finalizeBatch(status: OvernightBatchStatus) {
        let batch = fetchBatch(id: currentBatchID)
        if let batch {
            batch.completedAt = Date()
            batch.status = status
            try? modelContext.save()
        }

        batchState = status
        policyEngine.isOvernightMode = false

        logger.info("Overnight batch finalized with status: \(status.rawValue)")

        // Send WhatsApp notification on batch completion
        if let service = whatsAppService, service.isEnabled, let batch {
            let completed = batch.completedItems
            let failed = batch.failedItems
            Task { await service.sendOvernightBatchCompleted(completed: completed, failed: failed) }
        }

        // Reschedule wake for next night
        if isEnabled && powerScheduler.wakeEnabled {
            powerScheduler.scheduleNextWake(startHour: startHour)
        }

        NotificationCenter.default.post(name: .overnightBatchDidChange, object: nil)
    }

    // MARK: - Dependency Resolution

    /// Topological sort of work items by their dependency graph (DAG).
    /// Items with no dependencies come first. Cycles are detected and broken.
    func topologicalSort(items: [WorkItem]) -> [WorkItem] {
        let itemMap = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var visited: Set<UUID> = []
        var inStack: Set<UUID> = [] // cycle detection
        var result: [WorkItem] = []

        func visit(_ id: UUID) {
            guard !visited.contains(id) else { return }
            guard !inStack.contains(id) else {
                logger.warning("Dependency cycle detected at item \(id), breaking")
                return
            }
            guard let item = itemMap[id] else { return }

            inStack.insert(id)

            // Visit dependencies first
            for depID in item.dependencyIDs {
                if itemMap[depID] != nil {
                    visit(depID)
                }
            }

            inStack.remove(id)
            visited.insert(id)
            result.append(item)
        }

        for item in items {
            visit(item.id)
        }

        return result
    }

    /// Fetch work items eligible for overnight execution:
    /// isAutoExecute=true, status=open, non-empty commandTemplate, all dependencies completed.
    func fetchEligibleWorkItems() -> [WorkItem] {
        let descriptor = FetchDescriptor<WorkItem>()
        let allItems = (try? modelContext.fetch(descriptor)) ?? []

        let completedIDs = Set(allItems.filter { $0.status == .completed }.map { $0.id })

        return allItems.filter { item in
            item.isAutoExecute &&
            item.status == .open &&
            !item.commandTemplate.isEmpty &&
            item.dependencyIDs.allSatisfy { completedIDs.contains($0) }
        }
    }

    // MARK: - Tonight's Queue

    /// Add a WorkItem to tonight's queue.
    func queueForTonight(workItem: WorkItem, executionType: TonightExecutionType = .shell) {
        let entry = TonightQueueEntry(workItem: workItem, executionType: executionType)
        entry.sortOrder = (fetchTonightQueue().last?.sortOrder ?? -1) + 1
        modelContext.insert(entry)
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Queue all open items for a project — checks both ProjectTasks and WorkItems.
    func queueProjectForTonight(projectID: UUID, executionType: TonightExecutionType = .shell) {
        var baseOrder = (fetchTonightQueue().last?.sortOrder ?? -1) + 1
        var queued = 0

        // 1. Queue open ProjectTasks for this project
        let taskDescriptor = FetchDescriptor<ProjectTask>()
        let allTasks = (try? modelContext.fetch(taskDescriptor)) ?? []
        let projectTasks = allTasks.filter { $0.project?.id == projectID && !$0.isCompleted }

        // Fetch the project to get its working directory
        let projDescriptor = FetchDescriptor<Project>()
        let project = (try? modelContext.fetch(projDescriptor))?.first { $0.id == projectID }
        let cwd = project?.localFolderPath ?? ""

        for task in projectTasks {
            let entry = TonightQueueEntry()
            entry.label = task.title
            // Always use the task title as the command/prompt — for shell with no
            // explicit command, fall back to agent so the task actually runs.
            let effectiveType: TonightExecutionType = (executionType == .shell) ? .agent : executionType
            entry.command = task.title
            entry.executionType = effectiveType
            entry.projectID = projectID
            entry.workingDirectory = cwd
            entry.estimatedMinutes = task.estimatedMinutes > 0 ? task.estimatedMinutes : 5
            entry.sortOrder = baseOrder
            modelContext.insert(entry)
            baseOrder += 1
            queued += 1
        }

        // 2. Also queue any open WorkItems with a commandTemplate for this project
        let workItems = fetchAllWorkItems().filter { item in
            item.project?.id == projectID &&
            item.status == .open &&
            !item.commandTemplate.isEmpty
        }
        for item in workItems {
            let entry = TonightQueueEntry(workItem: item, executionType: executionType)
            entry.sortOrder = baseOrder
            modelContext.insert(entry)
            baseOrder += 1
            queued += 1
        }

        if queued > 0 {
            try? modelContext.save()
            NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
            logger.info("Queued \(queued) items for project \(projectID) tonight")
        } else {
            logger.info("No open tasks or work items found for project \(projectID)")
        }
    }

    /// Queue a single ProjectTask for tonight.
    func queueTaskForTonight(task: ProjectTask, executionType: TonightExecutionType = .shell) {
        let entry = TonightQueueEntry()
        entry.label = task.title
        // For ProjectTasks without an explicit shell command, fall back to agent
        let effectiveType: TonightExecutionType = (executionType == .shell) ? .agent : executionType
        entry.command = task.title
        entry.executionType = effectiveType
        entry.projectID = task.project?.id
        entry.workingDirectory = task.project?.localFolderPath ?? ""
        entry.estimatedMinutes = task.estimatedMinutes > 0 ? task.estimatedMinutes : 5
        entry.sortOrder = (fetchTonightQueue().last?.sortOrder ?? -1) + 1
        modelContext.insert(entry)
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Handle a queue request notification from ProjectTasksView.
    private func handleQueueTaskRequest(_ notification: Notification) {
        guard let info = notification.userInfo,
              let title = info["taskTitle"] as? String else { return }
        let projectID = info["projectID"] as? UUID
        let cwd = info["cwd"] as? String ?? ""
        let typeRaw = info["executionType"] as? String ?? "agent"
        let executionType = TonightExecutionType(rawValue: typeRaw) ?? .agent
        let estimatedMinutes = info["estimatedMinutes"] as? Int ?? 5
        let formatRaw = info["outputFormat"] as? String ?? "markdown"
        let providerRaw = info["provider"] as? String ?? "claude-code"
        let notes = info["notes"] as? String ?? ""

        let entry = TonightQueueEntry()
        entry.label = title
        entry.command = title // use title as agent prompt
        entry.executionType = executionType
        entry.projectID = projectID
        entry.workingDirectory = cwd
        entry.estimatedMinutes = estimatedMinutes
        entry.outputFormatRaw = formatRaw
        entry.providerRaw = providerRaw
        entry.notes = notes
        entry.sortOrder = (fetchTonightQueue().last?.sortOrder ?? -1) + 1
        modelContext.insert(entry)

        // Forward preferences to the originating ProjectTask so pipelines pick them up
        if let taskID = info["taskID"] as? UUID {
            let tid = taskID
            let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
            if let task = try? modelContext.fetch(descriptor).first {
                task.agentNotes = notes
                task.agentOutputFormatRaw = formatRaw
            }
        }

        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Queue a custom command (not linked to a WorkItem).
    func queueCustomCommand(label: String, command: String, executionType: TonightExecutionType = .shell, workingDirectory: String = "", projectID: UUID? = nil) {
        let entry = TonightQueueEntry(label: label, command: command, executionType: executionType, workingDirectory: workingDirectory, projectID: projectID)
        entry.sortOrder = (fetchTonightQueue().last?.sortOrder ?? -1) + 1
        modelContext.insert(entry)
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Fetch all tonight queue entries, sorted by sortOrder.
    func fetchTonightQueue() -> [TonightQueueEntry] {
        let descriptor = FetchDescriptor<TonightQueueEntry>(
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Fetch only entries still waiting to run.
    func fetchPendingQueueEntries() -> [TonightQueueEntry] {
        fetchTonightQueue().filter { $0.status == .queued }
    }

    /// Remove an entry from the queue.
    func removeFromQueue(id: UUID) {
        let entries = fetchTonightQueue()
        if let entry = entries.first(where: { $0.id == id }) {
            modelContext.delete(entry)
            try? modelContext.save()
            NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
        }
    }

    /// Clear all non-running queue entries (queued, skipped, completed, failed).
    func clearTonightQueue() {
        let entries = fetchTonightQueue().filter { $0.status != .running }
        for entry in entries {
            modelContext.delete(entry)
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Clear only finished entries (completed, failed, skipped). Leaves queued and running.
    func clearFinishedQueueEntries() {
        let finished: Set<TonightQueueStatus> = [.completed, .failed, .skipped]
        let entries = fetchTonightQueue().filter { finished.contains($0.status) }
        for entry in entries {
            modelContext.delete(entry)
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Stop all running entries and clear everything.
    func stopAndClearAllQueueEntries() {
        let entries = fetchTonightQueue()
        for entry in entries {
            if entry.status == .running, let sid = entry.sessionID {
                workbenchManager.stopSession(id: sid)
            }
            modelContext.delete(entry)
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Stop a running entry's workbench session and mark it as failed.
    func stopEntry(id: UUID) {
        let entries = fetchTonightQueue()
        guard let entry = entries.first(where: { $0.id == id }), entry.status == .running else { return }
        if let sid = entry.sessionID {
            workbenchManager.stopSession(id: sid)
        }
        entry.status = .failed
        entry.failureReason = "Stopped by user"
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    /// Reorder a queue entry.
    func reorderQueue(id: UUID, newOrder: Int) {
        let entries = fetchTonightQueue()
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        entry.sortOrder = newOrder
        try? modelContext.save()
    }

    /// Total estimated minutes for all queued entries.
    var tonightQueueEstimate: Int {
        fetchPendingQueueEntries().reduce(0) { $0 + $1.estimatedMinutes }
    }

    /// Count of queued entries.
    var tonightQueueCount: Int {
        fetchPendingQueueEntries().count
    }

    // MARK: - Manual Trigger

    /// Manually start a batch (for testing or on-demand execution).
    /// Resets any failed entries back to queued so they can be retried.
    func runNow() {
        guard batchState != .running else { return }

        // Auto-review any previous batch so state can transition
        if let batch = lastUnreviewedBatch() {
            batch.status = .reviewed
            try? modelContext.save()
        }

        // Reset failed entries so they're eligible for retry
        let failedEntries = fetchTonightQueue().filter { $0.status == .failed }
        for entry in failedEntries {
            entry.status = .queued
            entry.failureReason = ""
            entry.sessionID = nil
        }
        if !failedEntries.isEmpty {
            try? modelContext.save()
            NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
        }

        batchState = .idle
        startBatch()
    }

    /// Run a single queue entry immediately.
    func runSingleEntry(id: UUID) {
        guard batchState != .running else { return }
        let entries = fetchTonightQueue()
        guard let entry = entries.first(where: { $0.id == id }) else { return }

        // Reset if failed so it can be retried
        if entry.status == .failed {
            entry.status = .queued
            entry.failureReason = ""
            entry.sessionID = nil
            try? modelContext.save()
        }

        guard entry.status == .queued else { return }

        // Auto-review any previous batch
        if let batch = lastUnreviewedBatch() {
            batch.status = .reviewed
            try? modelContext.save()
        }

        batchState = .idle
        startBatch()
    }

    /// Reset a failed entry back to queued (without starting a batch).
    func retryEntry(id: UUID) {
        let entries = fetchTonightQueue()
        guard let entry = entries.first(where: { $0.id == id }), entry.status == .failed else { return }
        entry.status = .queued
        entry.failureReason = ""
        entry.sessionID = nil
        try? modelContext.save()
        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
    }

    // MARK: - Review

    /// Mark the most recent unreviewed batch as reviewed, dismissing the morning review section.
    func markBatchReviewed() {
        // Use lastUnreviewedBatch() instead of currentBatchID, which is nil after app restart
        guard let batch = lastUnreviewedBatch() else { return }
        batch.status = .reviewed
        if batch.id == currentBatchID {
            batchState = .reviewed
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .overnightBatchDidChange, object: nil)
    }

    /// Reset a failed item to open status for retry.
    func retryFailedItem(_ item: WorkItem) {
        item.statusRaw = WorkItemStatus.open.rawValue
        try? modelContext.save()
    }

    // MARK: - Queries

    /// Most recent batch that hasn't been reviewed yet.
    func lastUnreviewedBatch() -> OvernightBatch? {
        let descriptor = FetchDescriptor<OvernightBatch>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let batches = (try? modelContext.fetch(descriptor)) ?? []
        return batches.first { $0.isUnreviewed }
    }

    /// All batch records, most recent first.
    func allBatches() -> [OvernightBatch] {
        let descriptor = FetchDescriptor<OvernightBatch>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Session Details (for morning review)

    /// Fetch WorkbenchSessions associated with a batch.
    func fetchSessionsForBatch(_ batch: OvernightBatch) -> [WorkbenchSession] {
        let ids = Set(batch.sessionIDs)
        return workbenchManager.allSessions().filter { ids.contains($0.id) }
    }

    /// Read the last N lines of a session's log file.
    func readSessionLogTail(sessionID: UUID, lines: Int = 20) -> String {
        let fullLog = workbenchManager.readFullLog(id: sessionID)
        guard !fullLog.isEmpty else { return "" }
        let allLines = fullLog.components(separatedBy: .newlines)
        let tail = allLines.suffix(lines)
        return tail.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Read the full log content for a session.
    func readSessionFullLog(sessionID: UUID) -> String {
        workbenchManager.readFullLog(id: sessionID)
    }

    // MARK: - Orphaned Queue Recovery

    /// On app launch, reset queue entries stuck at `.running` whose sessions are dead.
    /// This happens when the app is quit/crashed while a batch was executing.
    private func recoverOrphanedQueueEntries() {
        let allEntries = fetchTonightQueue()
        let runningEntries = allEntries.filter { $0.status == .running }
        guard !runningEntries.isEmpty else { return }

        let allSessions = workbenchManager.allSessions()
        var recoveredCount = 0

        for entry in runningEntries {
            if let sessionID = entry.sessionID {
                // Check if the session is still alive
                let session = allSessions.first { $0.id == sessionID }
                if session == nil || !session!.isActive {
                    entry.status = .queued
                    entry.sessionID = nil
                    recoveredCount += 1
                }
            } else {
                // No session was ever created — just reset
                entry.status = .queued
                recoveredCount += 1
            }
        }

        if recoveredCount > 0 {
            try? modelContext.save()
            logger.info("Recovered \(recoveredCount) orphaned queue entries back to queued")
        }
    }

    /// On app launch, reset council sessions stuck in non-terminal phases.
    private func recoverOrphanedCouncilSessions() {
        let descriptor = FetchDescriptor<CouncilSession>(predicate: #Predicate {
            $0.phaseRaw != "completed" && $0.phaseRaw != "failed" && $0.phaseRaw != "executing"
        })
        guard let orphans = try? modelContext.fetch(descriptor), !orphans.isEmpty else { return }
        for session in orphans {
            session.phase = .failed
        }
        try? modelContext.save()
        councilOrchestrator?.resetIfStale()
        logger.info("Recovered \(orphans.count) orphaned council sessions")
    }

    // MARK: - Power Schedule

    /// Centralized method for the Settings UI to toggle wake scheduling.
    func setWakeEnabled(_ enabled: Bool) {
        powerScheduler.wakeEnabled = enabled
        updatePowerSchedule()
    }

    private func updatePowerSchedule() {
        if isEnabled && powerScheduler.wakeEnabled {
            powerScheduler.scheduleNextWake(startHour: startHour)
        } else if powerScheduler.nextScheduledWake != nil {
            powerScheduler.cancelWake()
        }
    }

    // MARK: - Pipeline Crash Recovery

    /// On app launch, recover agent pipelines that were interrupted mid-execution.
    /// Resets running AgentSteps to pending and restarts pipelines for interrupted tasks.
    func recoverInterruptedPipelines() {
        // 1. Reset any AgentSteps that were "running" when the app crashed → pending (so they retry)
        let runningRaw = AgentStepStatus.running.rawValue
        let runningStepsDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.statusRaw == runningRaw }
        )
        if let runningSteps = try? modelContext.fetch(runningStepsDescriptor), !runningSteps.isEmpty {
            for step in runningSteps {
                step.statusRaw = AgentStepStatus.pending.rawValue
                step.errorMessage = "Interrupted by app restart — will retry"
                step.startedAt = nil
                step.attemptCount = 0
            }
            try? modelContext.save()
            logger.info("Reset \(runningSteps.count) interrupted agent step(s) to pending")
        }

        // 2. Find AI tasks that were in-progress or investigating (with existing AgentStep records)
        let aiOwner = TaskOwner.ai.rawValue
        let inProgress = TaskProgress.inProgress.rawValue
        let investigating = TaskProgress.investigating.rawValue
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate {
                $0.ownerRaw == aiOwner && ($0.progressRaw == inProgress || $0.progressRaw == investigating)
            }
        )
        guard let interruptedTasks = try? modelContext.fetch(taskDescriptor), !interruptedTasks.isEmpty else {
            return
        }

        for task in interruptedTasks {
            let tid = task.id
            // Check if this task has AgentStep records (meaning a pipeline was active)
            let stepDescriptor = FetchDescriptor<AgentStep>(
                predicate: #Predicate { $0.taskID == tid }
            )
            guard let steps = try? modelContext.fetch(stepDescriptor), !steps.isEmpty else {
                continue // No steps = no pipeline was active for this task
            }

            // Find the last completed step number
            let completedRaw = AgentStepStatus.completed.rawValue
            let completedDescriptor = FetchDescriptor<AgentStep>(
                predicate: #Predicate { $0.taskID == tid && $0.statusRaw == completedRaw },
                sortBy: [SortDescriptor(\AgentStep.stepNumber, order: .reverse)]
            )
            let lastCompletedStep = try? modelContext.fetch(completedDescriptor).first

            // Post a recovery status message
            let resumeMessage: String
            if let lastStep = lastCompletedStep {
                resumeMessage = "I was interrupted. Resuming from step \(lastStep.stepNumber + 1)."
            } else {
                resumeMessage = "I was interrupted. Restarting."
            }

            let msg = TaskMessage(taskID: tid, content: resumeMessage, sender: .ai, messageType: .status)
            modelContext.insert(msg)
            try? modelContext.save()

            // Restart the pipeline
            startAgentPipeline(for: tid)
            logger.info("Recovered interrupted pipeline for task \(tid): \(resumeMessage)")
        }
    }

    // MARK: - Agent Pipelines

    /// Start an AgentPipeline for a given task and track it.
    /// Resume a pipeline for a task that was in awaiting_review and got a user reply.
    /// Creates a new pipeline and calls resume() (which skips investigate/decompose
    /// and jumps straight to executing any pending steps, including the new follow-up step).
    /// Shared pipeline configuration — wires all services into a pipeline.
    private func configurePipeline(_ pipeline: AgentPipeline) {
        pipeline.whatsAppService = whatsAppService
        if let ollama = ollamaService {
            pipeline.modelRouter = ModelRouter(ollamaService: ollama)
            pipeline.modelRouter?.healthTracker = healthTracker
            pipeline.modelRouter?.qualityGate = qualityGate
            pipeline.modelRouter?.learningService = learningService
            pipeline.modelRouter?.bitNetService = bitNetService
            pipeline.modelRouter?.sanityChecker = sanityChecker
            pipeline.modelRouter?.calibrationEngine = calibrationEngine
        }
        pipeline.fallbackExecutor = pipeline.modelRouter?.fallbackExecutor
        pipeline.personalityRegistry = personalityRegistry
        pipeline.calibrationEngine = calibrationEngine
        pipeline.stepVerifier = StepVerifier(ollamaService: ollamaService)
        pipeline.blastRadiusGuard = blastRadiusGuard
        pipeline.tokenBudgetMonitor = tokenBudgetMonitor
        pipeline.budgetEnforcementService = budgetEnforcementService
        pipeline.auditLedger = auditLedger
        pipeline.policyEngine = policyEngine
        pipeline.roleModelContext = modelContext
        pipeline.roleRecruitmentService = roleRecruitmentService
        pipeline.calibratedModelSelector = calibratedModelSelector
        pipeline.outcomeTracker = outcomeTracker
        
        // Wire cognitive engine for investigation/decomposition phases
        // Cognitive engine components require MainActor isolation.
        // Constructed asynchronously; investigate() has fallback if not yet available.
        if let ollama = ollamaService {
            Task { @MainActor in
                let orchestrator = ModelOrchestrator(
                    ollamaService: ollama,
                    modelRouter: pipeline.modelRouter,
                    fallbackExecutor: pipeline.fallbackExecutor
                )
                let safetyGateway = SafetyGateway(policyEngine: policyEngine)
                let skillEngine = SkillEngine(skillRouter: EmailSkillRouter())
                let verifierLayer = VerifierLayer(modelOrchestrator: orchestrator)
                let persistence = DecisionPersistence(modelContext: modelContext)
                persistence.modelLearningService = self.learningService
                let cognitive = CognitiveEngine(
                    modelOrchestrator: orchestrator,
                    safetyGateway: safetyGateway,
                    skillEngine: skillEngine,
                    verifierLayer: verifierLayer,
                    decisionPersistence: persistence
                )
                pipeline.cognitiveEngine = cognitive
            }
        }
    }

    func resumeOrStartPipeline(for taskID: UUID) {
        // Don't start a duplicate
        guard activePipelines[taskID] == nil else {
            logger.info("Pipeline already active for task \(taskID) — skipping resume")
            return
        }
        guard let router = questionRouter else {
            logger.warning("Cannot resume pipeline — questionRouter not set")
            return
        }

        let pipeline = AgentPipeline(taskID: taskID, modelContext: modelContext, questionRouter: router)
        configurePipeline(pipeline)

        // Assign personality from most recent council decision for this task
        if let council = councilOrchestrator, let registry = personalityRegistry {
            if let decision = council.loadDecisions().last(where: { $0.taskID == taskID }),
               let personality = registry.personality(id: decision.winningProposal) {
                pipeline.activePersonality = personality
                pipeline.modelRouter?.activePersonalityID = personality.id
            }
        }

        activePipelines[taskID] = pipeline

        Task {
            // resume() checks for existing steps and skips investigate/decompose
            await pipeline.resume()
            await MainActor.run {
                self.activePipelines.removeValue(forKey: taskID)
            }
        }

        logger.info("Resumed agent pipeline for task \(taskID) after user reply")
    }

    func startAgentPipeline(for taskID: UUID) {
        guard activePipelines[taskID] == nil else {
            logger.info("Pipeline already active for task \(taskID) — skipping duplicate start")
            return
        }
        guard let router = questionRouter else {
            logger.warning("Cannot start pipeline — questionRouter not set")
            return
        }

        let pipeline = AgentPipeline(taskID: taskID, modelContext: modelContext, questionRouter: router)
        configurePipeline(pipeline)

        // Propagate parentTaskID for subtask audit trail linkage
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })
        if let task = try? modelContext.fetch(taskDescriptor).first, let parentID = task.parentTaskID {
            pipeline.parentTaskID = parentID
        }

        activePipelines[taskID] = pipeline

        Task {
            // Run council deliberation for non-trivial tasks
            if let council = councilOrchestrator, let registry = personalityRegistry {
                // Fetch task from SwiftData
                let taskDescription: String
                let taskContext: String
                let estimatedMinutes: Int
                let descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == taskID })
                if let workItem = try? modelContext.fetch(descriptor).first {
                    taskDescription = workItem.title
                    taskContext = "\(workItem.title)\n\n\(workItem.body)"
                    estimatedMinutes = workItem.estimatedMinutes
                } else {
                    taskDescription = "Task \(taskID)"
                    taskContext = taskDescription
                    estimatedMinutes = 0
                }

                // Complexity gate: skip council for trivial tasks
                let isComplex = estimatedMinutes > 15
                    || taskDescription.count >= 50
                    || taskContext.contains("\n") && taskContext.count > 200
                if isComplex {
                    await council.startSession(
                        taskID: taskID,
                        taskDescription: taskDescription,
                        taskContext: taskContext,
                        modelContext: modelContext
                    )

                    // Assign winning personality to pipeline + model router
                    if let decision = council.loadDecisions().last,
                       decision.taskID == taskID,
                       let personality = registry.personality(id: decision.winningProposal) {
                        pipeline.activePersonality = personality
                        pipeline.modelRouter?.activePersonalityID = personality.id
                        logger.info("Council assigned personality '\(personality.name)' to task \(taskID)")
                    }

                    // Trigger personality discovery if decision was weak
                    if let decision = council.loadDecisions().last,
                       decision.taskID == taskID,
                       PersonalityDiscovery.shouldTrigger(decision: decision),
                       let discovery = personalityDiscovery {
                        Task.detached { [taskDescription] in
                            let _ = await discovery.runDiscovery(taskDescription: taskDescription)
                        }
                    }
                } else {
                    logger.info("Skipping council for trivial task \(taskID) (est: \(estimatedMinutes)min, title: \(taskDescription.count) chars)")
                }
            }

            await pipeline.run()
            await MainActor.run {
                self.activePipelines.removeValue(forKey: taskID)
            }
        }

        logger.info("Started agent pipeline for task \(taskID)")
    }

    /// Spawns pipelines for all child subtasks of a parent task.
    func startChildPipelines(forParentTaskID parentTaskID: UUID) {
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.parentTaskID == parentTaskID })
        guard let children = try? modelContext.fetch(descriptor), !children.isEmpty else {
            logger.warning("No child tasks found for parent \(parentTaskID)")
            return
        }

        logger.info("Spawning \(children.count) child pipelines for parent \(parentTaskID)")
        for child in children {
            startAgentPipeline(for: child.id)
        }
    }

    /// Register a pipeline started by TaskIntakeViewModel so the scheduler knows about it
    /// and won't start a duplicate via `pickUpAgentTasks()`.
    func registerExternalPipeline(taskID: UUID, pipeline: AgentPipeline) {
        activePipelines[taskID] = pipeline
        logger.info("Registered external pipeline for task \(taskID)")
    }

    /// Unregister a pipeline when TaskIntakeViewModel is done with it.
    func unregisterExternalPipeline(taskID: UUID) {
        activePipelines.removeValue(forKey: taskID)
        logger.info("Unregistered external pipeline for task \(taskID)")
    }

    /// Remove pipelines that have reached a terminal phase.
    func cleanupCompletedPipelines() {
        let terminalPhases: Set<AgentPipeline.Phase> = [.completed, .failed]
        let toRemove = activePipelines.filter { terminalPhases.contains($0.value.phase) }
        for key in toRemove.keys {
            activePipelines.removeValue(forKey: key)
        }

        // Recovery check: detect stranded waitingOnSubtasks pipelines whose children are all terminal
        let waitingPipelines = activePipelines.filter { $0.value.phase == .waitingOnSubtasks }
        for (taskID, _) in waitingPipelines {
            let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })
            guard let parentTask = try? modelContext.fetch(descriptor).first else { continue }
            let childIDs = parentTask.childTaskIDs
            guard !childIDs.isEmpty else { continue }

            let allTerminal = childIDs.allSatisfy { childID in
                let childDesc = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == childID })
                guard let child = try? modelContext.fetch(childDesc).first else { return true }
                return child.progress == .done || child.progress == .awaitingReview || child.progressRaw == "failed"
            }
            if allTerminal {
                logger.warning("Stranded waitingOnSubtasks pipeline detected for task \(taskID) — resuming synthesis")
                resumeParentForSynthesis(parentID: taskID)
            }
        }
    }

    /// Pause all active pipelines. Called by DeadManSwitch.
    func pauseAll() {
        for (_, pipeline) in activePipelines {
            pipeline.isPaused = true
        }
        logger.warning("All \(self.activePipelines.count) pipelines paused by external request")
    }

    // MARK: - Helpers

    private func markItemFailed(_ item: WorkItem) {
        if let batch = fetchBatch(id: currentBatchID) {
            batch.failedItems += 1
            try? modelContext.save()
        }
    }

    private func fetchBatch(id: UUID?) -> OvernightBatch? {
        guard let id else { return nil }
        let descriptor = FetchDescriptor<OvernightBatch>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func fetchAllWorkItems() -> [WorkItem] {
        let descriptor = FetchDescriptor<WorkItem>()
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func runningProjectIDSet() -> Set<UUID> {
        let sessions = workbenchManager.allSessions()
        return Set(activeBatchSessionIDs.compactMap { sessionID -> UUID? in
            sessions.first(where: { $0.id == sessionID })?.projectID
        })
    }

    // MARK: - Waiting State Unblock

    /// Shared unblock logic: clears waiting state, sets unblockedAt, updates progress, emits audit event.
    private func unblockTask(_ task: ProjectTask, reason: String) {
        guard let state = task.waitingState else { return }
        let waitedSeconds = task.waitingStateSince.map { Date().timeIntervalSince($0) } ?? 0
        let previousDescription = state.displayDescription

        task.waitingState = nil
        // Do NOT clear waitingStateSince — the dashboard UI uses it to compute "Blocked for X days"
        task.unblockedAt = Date()
        task.progress = .inProgress

        auditLedger?.record(
            .taskUnblocked(previousState: previousDescription, waitedSeconds: waitedSeconds),
            taskID: task.id,
            personalityID: nil,
            modelID: nil
        )

        logger.info("Task \(task.id) unblocked: \(reason) (waited \(Int(waitedSeconds))s)")
        try? modelContext.save()
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
    }

    /// Fetch all tasks currently in a waiting state.
    /// Full table scan required — SwiftData #Predicate cannot filter on Data.isEmpty.
    private func fetchWaitingTasks() -> [ProjectTask] {
        let descriptor = FetchDescriptor<ProjectTask>()
        let all = (try? modelContext.fetch(descriptor)) ?? []
        return all.filter { !$0.waitingStateData.isEmpty }
    }

    /// Called when a task completes — unblocks any tasks waiting on it.
    func checkTaskCompletionUnblocks(completedTaskID: UUID) {
        let waitingTasks = fetchWaitingTasks()
        for task in waitingTasks {
            if case .waitingOnTask(let blockerID, _) = task.waitingState, blockerID == completedTaskID {
                unblockTask(task, reason: "Blocking task completed")
            }
        }

        // Check if this was a subtask — if so, check if parent is ready for synthesis
        checkSubtaskCompletion(completedChildID: completedTaskID)
    }

    /// Checks if all subtasks of a parent are terminal. If so, resumes parent for synthesis.
    private func checkSubtaskCompletion(completedChildID: UUID) {
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == completedChildID })
        guard let childTask = try? modelContext.fetch(descriptor).first,
              let parentID = childTask.parentTaskID else { return }

        let siblingDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.parentTaskID == parentID })
        guard let siblings = try? modelContext.fetch(siblingDescriptor), !siblings.isEmpty else { return }

        // Record subtaskCompleted audit event for this individual child
        if let completedChild = siblings.first(where: { $0.id == completedChildID }) {
            let costCents = auditLedger?.totalCost(forTaskTree: completedChild.id) ?? 0
            let cid = completedChildID
            let stepDescriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.taskID == cid })
            let stepCount = (try? modelContext.fetchCount(stepDescriptor)) ?? 0
            auditLedger?.record(
                .subtaskCompleted(childTaskID: completedChildID, parentTaskID: parentID, stepCount: stepCount, costCents: costCents),
                taskID: completedChildID,
                personalityID: nil,
                modelID: nil,
                parentTaskID: parentID
            )
        }

        let allTerminal = siblings.allSatisfy { sibling in
            sibling.progress == .done || sibling.progress == .awaitingReview || sibling.progressRaw == "failed"
        }

        guard allTerminal else {
            let remaining = siblings.filter { $0.progress != .done && $0.progress != .awaitingReview && $0.progressRaw != "failed" }
            logger.info("Subtask \(completedChildID) done, but \(remaining.count) siblings still running for parent \(parentID)")
            return
        }

        logger.info("All \(siblings.count) subtasks terminal for parent \(parentID) — resuming parent for synthesis")

        if let parentPipeline = activePipelines[parentID] {
            Task {
                await parentPipeline.synthesizeSubtaskResults()
                await MainActor.run {
                    self.activePipelines.removeValue(forKey: parentID)
                }
            }
        } else {
            logger.warning("Parent pipeline not found for \(parentID) — creating fresh pipeline for synthesis")
            resumeParentForSynthesis(parentID: parentID)
        }
    }

    /// Creates a fresh pipeline for a parent task that needs synthesis after app restart.
    private func resumeParentForSynthesis(parentID: UUID) {
        guard let router = questionRouter else { return }

        let pipeline = AgentPipeline(taskID: parentID, modelContext: modelContext, questionRouter: router)
        configurePipeline(pipeline)
        activePipelines[parentID] = pipeline

        Task {
            await pipeline.synthesizeSubtaskResults()
            await MainActor.run {
                self.activePipelines.removeValue(forKey: parentID)
            }
        }
    }

    /// Called after email sync — checks if any reply matches a waited-on email address or thread.
    func checkEmailUnblocks() {
        let waitingTasks = fetchWaitingTasks().filter { task in
            guard let state = task.waitingState else { return false }
            return state.emailAddress != nil || state.emailThreadID != nil
        }

        guard !waitingTasks.isEmpty else { return }

        for task in waitingTasks {
            guard let state = task.waitingState,
                  let since = task.waitingStateSince else { continue }

            // Check thread match first (most precise)
            if let threadID = state.emailThreadID {
                let tid = threadID
                let threadPredicate = #Predicate<EmailMessage> {
                    $0.threadID == tid
                }
                var threadDescriptor = FetchDescriptor<EmailMessage>(predicate: threadPredicate)
                threadDescriptor.fetchLimit = 5
                if let emails = try? modelContext.fetch(threadDescriptor),
                   emails.contains(where: { $0.receivedAt >= since }) {
                    unblockTask(task, reason: "Email reply in thread \(threadID)")
                    continue
                }
            }

            // Check email address match
            if let address = state.emailAddress {
                let addrLower = address.lowercased()
                let addrPredicate = #Predicate<EmailMessage> {
                    $0.fromAddress == addrLower
                }
                var addrDescriptor = FetchDescriptor<EmailMessage>(predicate: addrPredicate)
                addrDescriptor.fetchLimit = 5
                if let emails = try? modelContext.fetch(addrDescriptor),
                   emails.contains(where: { $0.receivedAt >= since }) {
                    unblockTask(task, reason: "Email reply from \(address)")
                    continue
                }
            }
        }
    }

    /// Called on DMS 30-min timer — unblocks schedule-based waits and orphaned task dependencies.
    func checkScheduleUnblocks() {
        let waitingTasks = fetchWaitingTasks()
        let now = Date()

        for task in waitingTasks {
            guard let state = task.waitingState else { continue }

            switch state {
            case .waitingOnSchedule(let date, _):
                if date <= now {
                    unblockTask(task, reason: "Schedule date reached")
                }

            case .waitingOnTask(let blockerID, _):
                // Check for orphaned dependency — blocking task no longer exists
                let blockerDescriptor = FetchDescriptor<ProjectTask>(
                    predicate: #Predicate { $0.id == blockerID }
                )
                let blockerExists = ((try? modelContext.fetch(blockerDescriptor))?.first) != nil
                if !blockerExists {
                    unblockTask(task, reason: "Blocking task deleted")
                }

            default:
                break
            }
        }
    }

    /// All tasks currently in a waiting state, sorted by longest-waiting first.
    func waitingTasks() -> [ProjectTask] {
        let tasks = fetchWaitingTasks()
        return tasks.sorted { ($0.waitingStateSince ?? .distantFuture) < ($1.waitingStateSince ?? .distantFuture) }
    }

    /// Tasks unblocked since the given date (for "Unblocked Today" display).
    func recentlyUnblockedTasks(since: Date) -> [ProjectTask] {
        let sinceDate = since
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.unblockedAt != nil },
            sortBy: [SortDescriptor(\.unblockedAt, order: .reverse)]
        )
        let tasks = (try? modelContext.fetch(descriptor)) ?? []
        return tasks.filter { ($0.unblockedAt ?? .distantPast) >= sinceDate }
    }
}

// MARK: - Phase E Slice 3B.2: Task-pick trace confidence (DecisionRecord)

extension AgentScheduler {
    /// Bounded 0…1 **trace** value for scheduler task picks: maps pick order among the scored candidate list.
    ///
    /// Best-ranked pick (index 0 after sorting by final score) → 1.0; worst → 0.0; linear steps between.
    /// This reflects *relative dominance in the eligible cohort*, not LLM certainty or global task quality.
    static func rankBasedTaskPickTraceConfidence(rankZeroBased: Int, candidateCount: Int) -> Double {
        guard candidateCount >= 1 else { return 0.0 }
        let cappedRank = min(max(rankZeroBased, 0), candidateCount - 1)
        if candidateCount == 1 { return 1.0 }
        let denom = Double(candidateCount - 1)
        return min(1.0, max(0.0, 1.0 - Double(cappedRank) / denom))
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let overnightBatchDidChange = Notification.Name("OvernightBatchDidChange")
    static let tonightQueueDidChange = Notification.Name("TonightQueueDidChange")
    /// Posted by ProjectTasksView to request queuing a task. userInfo: ["taskTitle": String, "projectID": UUID?, "cwd": String, "executionType": String]
    static let queueTaskForTonightRequested = Notification.Name("QueueTaskForTonightRequested")
    /// Posted by TaskChatViewModel when a user replies to an awaiting_review task.
    /// userInfo: ["taskID": UUID]
    static let resumeAgentPipelineRequested = Notification.Name("ResumeAgentPipelineRequested")
    /// Posted by PolicyEngine when a trust pattern graduates to auto-approved. userInfo: ["signature": String]
    static let trustPatternDidGraduate = Notification.Name("TrustPatternDidGraduate")
    /// Posted when a ProjectTask transitions to .completed. userInfo: ["taskID": UUID]
    static let taskDidComplete = Notification.Name("TaskDidComplete")
    /// Posted when a parent pipeline has created subtasks and needs the scheduler to spawn child pipelines.
    static let subtasksDidSpawn = Notification.Name("SubtasksDidSpawn")
}
