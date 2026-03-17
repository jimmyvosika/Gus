import Foundation
import SwiftData
import AppKit
import UserNotifications
import Combine

@Observable
final class MenuBarViewModel {
    let runner: RunnerService
    let planner: PlannerService
    let weekService: WeekService
    let reminderService: ReminderService
    let nudgeService: NudgeService
    let policyEngine: PolicyEngine
    let whatsAppService: WhatsAppService
    let workbenchManager: WorkbenchManager
    let workGraphService: WorkGraphService
    let agentScheduler: AgentScheduler
    let questionRouter: QuestionRouter
    let oauthService: OAuthService
    let emailSyncService: EmailSyncService
    let idleDetectionService: IdleDetectionService
    let calendarService: CalendarService
    let ollamaService: OllamaService
    private let modelContext: ModelContext

    /// Bumped when task data changes in another window, forcing re-evaluation of task queries
    var taskDataVersion: Int = 0
    private var taskObserver: Any?
    private var projectListObserver: Any?
    private var reminderObserver: Any?
    private var whatsAppReplyObserver: Any?
    private var trustPatternObserver: Any?
    private var overnightBatchObserver: Any?

    // Task timing (from per-task timers in project windows)
    var taskTimingProjectName: String?
    private(set) var taskTimingProjectColorHex: String?
    private(set) var taskTimingStartedAt: Date?
    var taskTimingElapsed: Int = 0
    private var taskTimingTimer: AnyCancellable?
    private var calendarNotificationTimer: AnyCancellable?
    private var taskTimerObserver: Any?
    private var ollamaHealthTask: Task<Void, Never>?

    // Unblocked today count for badge
    var unblockedTodayCount: Int = 0

    // Task timing icon fields (carried via notification)
    private(set) var taskTimingIconType: String = "circle"
    private(set) var taskTimingIconEmoji: String = ""
    private(set) var taskTimingLogoData: Data?

    init(modelContext: ModelContext, workbenchManager: WorkbenchManager? = nil, workGraphService: WorkGraphService? = nil) {
        self.modelContext = modelContext
        self.weekService = WeekService(modelContext: modelContext)
        self.runner = RunnerService(modelContext: modelContext)
        self.planner = PlannerService(modelContext: modelContext, weekService: weekService)
        self.reminderService = ReminderService(modelContext: modelContext)
        self.nudgeService = NudgeService(runner: runner, planner: planner, modelContext: modelContext)
        self.policyEngine = PolicyEngine(modelContext: modelContext)
        self.whatsAppService = WhatsAppService()
        let wb = workbenchManager ?? WorkbenchManager(modelContext: modelContext)
        self.workbenchManager = wb
        self.workGraphService = workGraphService ?? WorkGraphService(modelContext: modelContext)
        self.agentScheduler = AgentScheduler(modelContext: modelContext, workbenchManager: wb)
        self.agentScheduler.whatsAppService = self.whatsAppService
        self.oauthService = OAuthService()
        self.emailSyncService = EmailSyncService(modelContext: modelContext, oauthService: self.oauthService)
        self.emailSyncService.startPolling()
        self.idleDetectionService = IdleDetectionService()
        self.calendarService = CalendarService()
        self.ollamaService = OllamaService()
        self.agentScheduler.ollamaService = self.ollamaService

        self.agentScheduler.idleDetectionService = self.idleDetectionService
        self.agentScheduler.calendarService = self.calendarService
        self.idleDetectionService.startMonitoring()
        self.calendarService.startMonitoring()
        self.questionRouter = QuestionRouter()
        self.questionRouter.whatsAppService = self.whatsAppService
        self.questionRouter.emailEscalationService = EmailEscalationService(
            modelContext: modelContext,
            syncService: self.emailSyncService
        )
        self.agentScheduler.questionRouter = self.questionRouter

        calendarNotificationTimer = Timer.publish(every: 15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                let nowAllowed = !self.calendarService.isBusy && !self.calendarService.isFocusBlock
                let wasAllowed = self.questionRouter.notificationsAllowed
                self.questionRouter.notificationsAllowed = nowAllowed
                if !wasAllowed && nowAllowed {
                    self.questionRouter.flushHeldEscalations()
                }
            }

        // Wire work graph into planner for urgency boost
        planner.workGraphService = self.workGraphService

        // Seed default policy rules on first launch
        policyEngine.seedDefaultRules()

        // Reset recurring tasks that were completed in previous weeks
        weekService.resetRecurringTasks()

        taskObserver = NotificationCenter.default.addObserver(
            forName: .taskDataDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.taskDataVersion += 1
            self?.refreshUnblockedCount()
        }

        taskTimerObserver = NotificationCenter.default.addObserver(
            forName: .taskTimerDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleTaskTimerChange(notification)
        }

        projectListObserver = NotificationCenter.default.addObserver(
            forName: .projectListChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.planner.refresh()

            // If the running project was deleted, cancel the block
            if let runningID = self.runner.state.currentProjectID,
               self.fetchProject(id: runningID) == nil {
                self.runner.cancel()
            }
        }

        reminderObserver = NotificationCenter.default.addObserver(
            forName: .reminderFired,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Force the menu bar view to update when a reminder fires
            self?.taskDataVersion += 1
        }

        whatsAppReplyObserver = NotificationCenter.default.addObserver(
            forName: .whatsAppReply,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let text = notification.userInfo?["text"] as? String else { return }
            Task { await self?.whatsAppService.sendMessage(text) }
        }

        overnightBatchObserver = NotificationCenter.default.addObserver(
            forName: .overnightBatchDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // Send WhatsApp notification when batch completes
            if self.agentScheduler.batchState == .completed || self.agentScheduler.batchState == .failed,
               self.whatsAppService.isEnabled {
                let completed = self.agentScheduler.lastUnreviewedBatch()?.completedItems ?? 0
                let failed = self.agentScheduler.lastUnreviewedBatch()?.failedItems ?? 0
                let service = self.whatsAppService
                Task { @MainActor in
                    await service.sendOvernightBatchCompleted(completed: completed, failed: failed)
                }
            }
        }

        trustPatternObserver = NotificationCenter.default.addObserver(
            forName: .trustPatternDidGraduate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self, self.whatsAppService.isEnabled,
                  let signature = notification.userInfo?["signature"] as? String else { return }
            let service = self.whatsAppService
            Task { @MainActor in
                await service.sendTrustPatternGraduated(signature: signature)
            }
        }

        // Start Ollama health check — runs on launch and every 5 minutes
        let ollama = self.ollamaService
        ollamaHealthTask = Task {
            await ollama.checkStatus()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await ollama.checkStatus()
            }
        }
    }

    deinit {
        if let observer = taskObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = taskTimerObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = projectListObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = reminderObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = whatsAppReplyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = overnightBatchObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = trustPatternObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        taskTimingTimer?.cancel()
        calendarNotificationTimer?.cancel()
        ollamaHealthTask?.cancel()
    }

    // MARK: - Falling Behind

    /// Check if the active/current project is falling behind its weekly pace
    var isFallingBehind: Bool {
        guard let projectID = runner.state.currentProjectID ?? activeTaskTimingProjectID,
              let project = fetchProject(id: projectID) else { return false }
        return isProjectFallingBehind(project)
    }

    /// Check if a specific project is behind pace (schedule-aware)
    func isProjectFallingBehind(_ project: Project) -> Bool {
        let week = weekService.getOrCreateCurrentWeek()
        let logged = weekService.minutesLogged(for: project, in: week)
        let goal = weekService.effectiveGoal(for: project, in: week)
        guard goal > 0 else { return false }

        // Use the project's schedule to determine allowed days
        let totalDays: Int
        let daysLeft: Int
        if let rules = project.rules, !rules.allowedSlots.isEmpty {
            totalDays = ScheduleService.totalAllowedDaysInWeek(allowedSlots: rules.allowedSlots)
            daysLeft = ScheduleService.allowedDaysLeft(allowedSlots: rules.allowedSlots, from: Date())
        } else {
            let dayMask = project.rules?.dayMask ?? Weekday.allDays
            totalDays = BucketService.totalAllowedDaysInWeek(dayMask: dayMask)
            daysLeft = BucketService.allowedDaysLeft(dayMask: dayMask, from: Date())
        }
        guard totalDays > 0 else { return false }

        // How many allowed days have already passed
        let daysElapsed = totalDays - daysLeft
        // Don't flag as behind until at least one full allowed day has passed
        guard daysElapsed > 0 else { return false }

        // Expected progress based on elapsed scheduled days
        let expectedByNow = Double(goal) * (Double(daysElapsed) / Double(totalDays))
        // Only flag behind when below 50% of expected pace
        return Double(logged) < expectedByNow * 0.5
    }

    private var activeTaskTimingProjectID: UUID? {
        guard taskTimingProjectName != nil else { return nil }
        // Find by name (task timer only carries name, not ID)
        let projects = allProjects
        return projects.first { $0.name == taskTimingProjectName }?.id
    }

    // MARK: - Computed properties

    var menuBarTitle: String {
        let urgent = hasAnyUrgentTasks ? " 🚨" : ""
        let behind = isFallingBehind ? "⏰ " : ""
        let bell = reminderService.hasActiveReminders ? "🔔 " : ""
        let autopilot = policyEngine.isEnabled ? "🤖 " : ""
        let overnight = agentScheduler.batchState == .running ? "🌙 " : ""
        let idle = idleDetectionService.isIdle ? "💤 " : ""
        let review = morningReviewCount > 0 ? "⚡\(morningReviewCount) " : ""
        switch runner.state {
        case .idle:
            if let projectName = taskTimingProjectName {
                return "\(overnight)\(autopilot)\(bell)\(behind)\(projectName) | \(TimeFormatting.countdown(seconds: taskTimingElapsed))\(urgent)"
            }
            return "\(overnight)\(idle)\(review)\(autopilot)\(bell)Gus\(urgent)"
        case .running(_, _, let remaining):
            let name = currentProjectName ?? "Working"
            return "\(overnight)\(autopilot)\(bell)\(behind)\(name) | \(TimeFormatting.countdown(seconds: remaining))\(urgent)"
        case .paused(_, let remaining):
            let name = currentProjectName ?? "Paused"
            return "\(overnight)\(autopilot)\(bell)\(behind)\(name) | \(TimeFormatting.countdown(seconds: remaining))\(urgent)"
        }
    }

    var menuBarIcon: String {
        switch runner.state {
        case .idle:
            return taskTimingProjectName != nil ? "circle.fill" : "circle"
        case .running:
            return "circle.fill"
        case .paused:
            return "pause.circle.fill"
        }
    }

    /// Active project color for tinting the menu bar icon
    var activeProjectColorHex: String? {
        if !runner.state.isIdle {
            return currentProjectColor
        }
        return taskTimingProjectColorHex
    }

    /// Create a project icon NSImage for the menu bar (non-template so macOS shows color/emoji/logo)
    var menuBarIconNSImage: NSImage? {
        let iconType: String
        let colorHex: String
        let emoji: String
        let logoData: Data?

        if let id = runner.state.currentProjectID, let project = fetchProject(id: id) {
            iconType = project.iconType
            colorHex = project.colorHex
            emoji = project.iconEmoji
            logoData = project.logoData
        } else if taskTimingProjectName != nil {
            iconType = taskTimingIconType
            colorHex = taskTimingProjectColorHex ?? "#888"
            emoji = taskTimingIconEmoji
            logoData = taskTimingLogoData
        } else {
            return nil
        }

        let size: CGFloat = 16

        switch iconType {
        case "emoji" where !emoji.isEmpty:
            return renderEmojiIcon(emoji, size: size)
        case "logo":
            if let data = logoData, let nsImage = NSImage(data: data) {
                return renderLogoIcon(nsImage, size: size)
            }
            return renderCircleIcon(hex: colorHex, size: size)
        default:
            return renderCircleIcon(hex: colorHex, size: size)
        }
    }

    // MARK: - Icon Rendering Helpers

    private func renderCircleIcon(hex: String, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()

        var hexStr = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexStr.hasPrefix("#") { hexStr.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: hexStr).scanHexInt64(&rgb)
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0

        NSColor(red: r, green: g, blue: b, alpha: 1.0).setFill()
        NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: size - 4, height: size - 4)).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func renderEmojiIcon(_ emoji: String, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        let str = emoji as NSString
        let fontSize = size * 0.85
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize)
        ]
        let strSize = str.size(withAttributes: attributes)
        let point = NSPoint(
            x: (size - strSize.width) / 2,
            y: (size - strSize.height) / 2
        )
        str.draw(at: point, withAttributes: attributes)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func renderLogoIcon(_ source: NSImage, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        source.draw(
            in: NSRect(x: 0, y: 0, width: size, height: size),
            from: NSRect(origin: .zero, size: source.size),
            operation: .sourceOver,
            fraction: 1.0
        )
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    /// Project summaries for today (from planner)
    var todaySummaries: [ProjectDaySummary] {
        planner.projectSummaries
    }

    /// Look up today's summary for a specific project
    func todaySummary(for projectID: UUID) -> ProjectDaySummary? {
        planner.projectSummaries.first { $0.projectID == projectID }
    }

    var currentProjectName: String? {
        guard let id = runner.state.currentProjectID else { return nil }
        return fetchProject(id: id)?.name
    }

    var currentProjectColor: String? {
        guard let id = runner.state.currentProjectID else { return nil }
        return fetchProject(id: id)?.colorHex
    }

    var allProjects: [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Actions

    func startBlock(project: Project, durationMinutes: Int? = nil) {
        let duration = durationMinutes ?? project.preferredBlockMinutes
        runner.start(project: project, durationMinutes: duration)
        let actions = project.launchActions
        let folderPath = project.localFolderPath
        Task { @MainActor in
            LaunchActionRunner.execute(actions: actions, projectFolderPath: folderPath)
        }
        planner.refresh()
    }

    func startNextSuggestion() {
        guard let suggestion = planner.nextBlock,
              let project = fetchProject(id: suggestion.projectID) else { return }
        runner.start(project: project, durationMinutes: suggestion.durationMinutes)
        planner.refresh()
    }

    func pauseResume() {
        if runner.state.isRunning {
            runner.pause()
        } else if runner.state.isPaused {
            runner.resume()
        }
    }

    func extend(minutes: Int) {
        runner.extend(minutes: minutes)
    }

    func finishBlock() {
        let projectName = currentProjectName ?? "Unknown"
        let duration = runner.state.isIdle ? 0 : ((runner.state.remainingSeconds ?? 0) > 0 ? 0 : 0)
        runner.finish()
        planner.refresh()

        // Send WhatsApp notification
        if whatsAppService.isEnabled {
            let service = whatsAppService
            Task { @MainActor in
                await service.sendBlockCompleted(projectName: projectName, durationMinutes: duration)
            }
        }
    }

    func cancelBlock() {
        runner.cancel()
        planner.refresh()
    }

    func switchProject(_ project: Project) {
        let duration = project.preferredBlockMinutes
        runner.switchTo(project: project, durationMinutes: duration)
        let actions = project.launchActions
        let folderPath = project.localFolderPath
        Task { @MainActor in
            LaunchActionRunner.execute(actions: actions, projectFolderPath: folderPath)
        }
        planner.refresh()
    }

    /// Start the project suggested by the nudge panel
    func startNudgeSuggestion() {
        guard let project = nudgeService.suggestedProject else { return }
        nudgeService.startSuggested()
        startBlock(project: project, durationMinutes: nudgeService.suggestedDuration)
    }

    func refreshSuggestions() {
        planner.refresh()
    }

    func refreshUnblockedCount() {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        unblockedTodayCount = agentScheduler.recentlyUnblockedTasks(since: startOfDay).count
    }

    // MARK: - Notifications

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func sendFiveMinuteWarning() {
        let content = UNMutableNotificationContent()
        content.title = "Gus"
        content.body = "5 minutes remaining on \(currentProjectName ?? "current block")"
        content.sound = .default
        content.userInfo = ["type": "timer"]

        let request = UNNotificationRequest(
            identifier: "fiveMinWarning",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Helpers

    /// Tooltip showing top 3 incomplete tasks for a project
    func taskTooltip(for project: Project) -> String {
        _ = taskDataVersion
        let tasks = ProjectTasksViewModel.topIncompleteTasks(
            for: project,
            limit: 3,
            modelContext: modelContext
        )
        if tasks.isEmpty {
            return project.name
        }
        let lines = tasks.map { ($0.isUrgent ? "🚨 " : "☐ ") + $0.title }
        return lines.joined(separator: "\n")
    }

    /// Count of incomplete tasks for a project
    func incompleteTaskCount(for project: Project) -> Int {
        _ = taskDataVersion
        return ProjectTasksViewModel.incompleteTaskCount(for: project, modelContext: modelContext)
    }

    /// Whether a project has urgent incomplete tasks
    func hasUrgentTasks(for project: Project) -> Bool {
        _ = taskDataVersion
        return ProjectTasksViewModel.hasUrgentTasks(for: project, modelContext: modelContext)
    }

    /// Count of pending agent questions awaiting human reply (for menu bar badge)
    var pendingAgentQuestionCount: Int {
        _ = taskDataVersion // trigger refresh
        let descriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.awaitingReply == true }
        )
        return (try? modelContext.fetch(descriptor).count) ?? 0
    }

    /// Count of morning review triage items (for menu bar badge)
    var morningReviewCount: Int {
        _ = taskDataVersion
        let questionDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.awaitingReply == true && $0.senderRaw == "ai" }
        )
        let questions = (try? modelContext.fetch(questionDescriptor).count) ?? 0

        let awaitingRaw = TaskProgress.awaitingReview.rawValue
        let reviewDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.progressRaw == awaitingRaw && $0.isAITask == true }
        )
        let reviews = (try? modelContext.fetch(reviewDescriptor).count) ?? 0

        let failedRaw = AgentStepStatus.failed.rawValue
        let failedDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.statusRaw == failedRaw }
        )
        let failures = (try? modelContext.fetch(failedDescriptor).count) ?? 0

        return questions + reviews + failures
    }

    /// Whether any project has urgent tasks (for menu bar title indicator)
    var hasAnyUrgentTasks: Bool {
        _ = taskDataVersion
        return ProjectTasksViewModel.hasAnyUrgentTasks(modelContext: modelContext)
    }

    /// Top 3 incomplete tasks for the currently running project (for menu bar display)
    func topTasksForRunningProject() -> [ProjectTask] {
        _ = taskDataVersion
        guard let projectID = runner.state.currentProjectID,
              let project = fetchProject(id: projectID) else { return [] }
        return ProjectTasksViewModel.topIncompleteTasks(
            for: project,
            limit: 3,
            modelContext: modelContext
        )
    }

    /// Number of active agent pipelines currently running
    var activePipelineCount: Int {
        agentScheduler.activePipelines.count
    }

    /// Summary of active pipeline phases (e.g., "2 investigating, 1 executing")
    var activePipelineSummary: String? {
        let pipelines = agentScheduler.activePipelines
        guard !pipelines.isEmpty else { return nil }
        let phases = pipelines.values.map { $0.phase.rawValue }
        let counts = Dictionary(grouping: phases) { $0 }.mapValues { $0.count }
        return counts.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
    }

    /// Whether a per-task timer is currently running (for menu bar dropdown)
    var isTaskTimerRunning: Bool {
        taskTimingProjectName != nil
    }

    private func handleTaskTimerChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let isRunning = userInfo["isRunning"] as? Bool else { return }

        if isRunning {
            taskTimingProjectName = userInfo["projectName"] as? String
            taskTimingProjectColorHex = userInfo["projectColorHex"] as? String
            taskTimingStartedAt = userInfo["startedAt"] as? Date
            taskTimingIconType = (userInfo["iconType"] as? String) ?? "circle"
            taskTimingIconEmoji = (userInfo["iconEmoji"] as? String) ?? ""
            taskTimingLogoData = userInfo["logoData"] as? Data
            taskTimingElapsed = 0

            taskTimingTimer?.cancel()
            taskTimingTimer = Timer.publish(every: 1.0, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in
                    guard let self, let startedAt = self.taskTimingStartedAt else { return }
                    self.taskTimingElapsed = Int(Date().timeIntervalSince(startedAt))
                }
        } else {
            taskTimingProjectName = nil
            taskTimingProjectColorHex = nil
            taskTimingStartedAt = nil
            taskTimingIconType = "circle"
            taskTimingIconEmoji = ""
            taskTimingLogoData = nil
            taskTimingElapsed = 0
            taskTimingTimer?.cancel()
            taskTimingTimer = nil
        }
    }

    func fetchProject(id: UUID) -> Project? {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }
}
