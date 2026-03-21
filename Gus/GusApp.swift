import SwiftUI
import SwiftData
import Combine
import UserNotifications

@main
struct GusApp: App {
    @NSApplicationDelegateAdaptor(GusAppDelegate.self) var appDelegate
    let container: ModelContainer

    @State private var menuBarViewModel: MenuBarViewModel?
    @State private var skillPackageService: SkillPackageService?
    @State private var projectConfigService: ProjectConfigService?
    private var apiServer: APIServer?
    private var workbenchManager: WorkbenchManager?
    private var workGraphService: WorkGraphService?
    private let credentialVault = CredentialVault()
    private let simulatorManager = SimulatorManager()
    private var browserAutomationService: BrowserAutomationService?
    private var simulatorAutomationService: SimulatorAutomationService?
    private let healthTracker = ProviderHealthTracker()
    private let bitNetService = BitNetService()
    private var sanityChecker: ModelSanityChecker?
    private let notificationDelegate = NotificationDelegate()
    private var personalityRegistry: PersonalityRegistry?
    private var councilOrchestrator: CouncilOrchestrator?
    private var personalityDiscovery: PersonalityDiscovery?
    private var calibrationEngine: PersonalityCalibrationEngine?
    private var blastRadiusGuard: BlastRadiusGuard?
    private var tokenBudgetMonitor: TokenBudgetMonitor?
    private var costTrendingService: CostTrendingService?
    private var interactionTracker: InteractionTracker?
    private var deadManSwitch: DeadManSwitch?
    private var dmsTimer: Timer?
    private var budgetEnforcementService: BudgetEnforcementService?
    private var auditLedger: AuditLedgerService?
    private var roleRecruitmentService: RoleRecruitmentService?
    private var roleCalibrationEngine: RoleCalibrationEngine?
    private var calibratedModelSelector: CalibratedModelSelector?
    private var outcomeTracker: OutcomeTracker?

    private static let schema = Schema([
        Project.self, ProjectRules.self, Week.self,
        WeeklyOverride.self, Session.self, PlanQueueItem.self,
        ProjectTask.self,
        PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self, PolicyMetrics.self,
        WorkbenchSession.self,
        MeetingTranscript.self, WorkItem.self,
        OvernightBatch.self,
        TonightQueueEntry.self,
        TokenUsageRecord.self,
        AgentStep.self,
        TaskMessage.self,
        SecretEntry.self,
        EmailAccount.self,
        EmailMessage.self,
        EmailFilterRule.self,
        EmailContact.self,
        EmailFolder.self,
        EmailDraft.self,
        EmailWritingStyle.self,
        EmailMetrics.self,
        ConfirmationPattern.self,
        EmailAutoRule.self,
        AutoActDigestEntry.self,
        IntakeQuestion.self,
        UserPreference.self,
        WebTask.self,
        SimulatorTask.self,
        AgentChannel.self,
        CouncilSession.self,
        BudgetAlertRecord.self,
        EmergencyContact.self,
        PersonalityBudget.self,
        AuditEvent.self,
        AgentRole.self,
        CalibrationRun.self,
        CalibrationResponse.self,
        CalibrationEvaluation.self,
        CalibrationTestPrompt.self,
        CalibrationMatrix.self,
        OutcomeRecord.self,
        GUSEmailFilter.self,
        EmailActionRecord.self,
        EmailAttachment.self,
        AutomationRun.self,
        AutomationRunStep.self,
        AutomationTriggerReceipt.self
    ])

    // MARK: - Daily Maintenance Gate

    /// Returns true (and records today's date) only once per calendar day.
    /// Prevents `aggregateOutcomes` and the passive outcome check from running
    /// more than once per day across the 30-minute dmsTimer ticks.
    private static func shouldRunDailyMaintenance() -> Bool {
        let key = "outcomeTracker.lastMaintenanceDate"
        let lastRun = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        let calendar = Calendar.current
        guard !calendar.isDateInToday(lastRun) else { return false }
        UserDefaults.standard.set(Date(), forKey: key)
        return true
    }

    // MARK: - Migration from ShyftBlox

    /// Moves ~/.shyftblox → ~/.gus on first launch after rename
    private static func migrateHomeDirectory() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let oldDir = home.appendingPathComponent(".shyftblox")
        let newDir = home.appendingPathComponent(".gus")
        if fm.fileExists(atPath: oldDir.path) && !fm.fileExists(atPath: newDir.path) {
            try? fm.moveItem(at: oldDir, to: newDir)
        }
    }

    /// Copies UserDefaults from old bundle ID (com.shyftblox.app) to new (com.gus.app)
    private static func migrateUserDefaults() {
        let newDefaults = UserDefaults.standard
        let migrationKey = "didMigrateFromShyftBlox"
        guard !newDefaults.bool(forKey: migrationKey) else { return }
        guard let oldDefaults = UserDefaults(suiteName: "com.shyftblox.app") else {
            newDefaults.set(true, forKey: migrationKey)
            return
        }
        let keys = ["overnight.enabled", "overnight.startHour", "overnight.endHour",
                    "overnight.maxConcurrentSessions", "overnight.wakeEnabled",
                    "settings.selectedSection"]
        for k in keys {
            if let val = oldDefaults.object(forKey: k) {
                newDefaults.set(val, forKey: k)
            }
        }
        newDefaults.set(true, forKey: migrationKey)
    }

    init() {
        Self.migrateHomeDirectory()
        Self.migrateUserDefaults()

        // NEVER auto-delete the database. If migration fails, crash loudly
        // so the developer can fix the schema issue rather than silently losing user data.
        do {
            container = try ModelContainer(for: Self.schema)
        } catch {
            fatalError("""
            ❌ ModelContainer failed to initialize: \(error)

            This likely means a schema migration issue. Fix the model change
            to be compatible with lightweight migration (add default values
            to new properties). DO NOT delete the user's database.
            """)
        }

        // Create WorkbenchManager with its own ModelContext for concurrency safety
        let wbContext = ModelContext(container)
        let wb = WorkbenchManager(modelContext: wbContext)
        self.workbenchManager = wb

        // Create WorkGraphService with its own ModelContext
        let wgContext = ModelContext(container)
        let wg = WorkGraphService(modelContext: wgContext)
        self.workGraphService = wg

        // Create ViewModel eagerly so Settings and all scenes have access immediately.
        // Uses its own ModelContext (not container.mainContext which requires main actor).
        let vmContext = ModelContext(container)
        SeedDataService.seedIfNeeded(context: vmContext)
        AgentRoleSeeder.seedIfNeeded(context: vmContext)
        let vm = MenuBarViewModel(modelContext: vmContext, workbenchManager: wb, workGraphService: wg)
        _menuBarViewModel = State(initialValue: vm)

        // Sanity checker for local model validation
        let checker = ModelSanityChecker(ollamaService: vm.ollamaService)
        self.sanityChecker = checker

        // Council system — multi-agent collaboration with personalities
        let registry = PersonalityRegistry()
        let votingEngine = CouncilVotingEngine()
        let councilContext = ModelContext(container)
        let council = CouncilOrchestrator(registry: registry, votingEngine: votingEngine, modelContext: councilContext)
        council.ollamaService = vm.ollamaService
        let discovery = PersonalityDiscovery(registry: registry)
        discovery.ollamaService = vm.ollamaService
        self.personalityRegistry = registry
        self.councilOrchestrator = council
        self.personalityDiscovery = discovery

        // Smart model routing services (shared across all pipelines)
        let qualityGate = QualityGate()
        let learningService = ModelLearningService()
        vm.agentScheduler.healthTracker = healthTracker
        vm.agentScheduler.qualityGate = qualityGate
        vm.agentScheduler.learningService = learningService
        vm.agentScheduler.bitNetService = bitNetService
        vm.agentScheduler.sanityChecker = checker
        vm.agentScheduler.councilOrchestrator = council
        council.questionRouter = vm.agentScheduler.questionRouter
        vm.agentScheduler.personalityRegistry = registry
        vm.agentScheduler.personalityDiscovery = discovery

        // Wire FallbackChainExecutor so council can use cloud providers (Claude, GPT-4, etc.)
        let councilRouter = ModelRouter(ollamaService: vm.ollamaService)
        councilRouter.healthTracker = healthTracker
        councilRouter.qualityGate = qualityGate
        councilRouter.learningService = learningService
        council.fallbackExecutor = councilRouter.fallbackExecutor
        discovery.fallbackExecutor = councilRouter.fallbackExecutor

        // Role Recruitment Service — must be after councilRouter so fallbackExecutor is available
        let recruitmentContext = ModelContext(container)
        let recruitment = RoleRecruitmentService(
            modelContext: recruitmentContext,
            fallbackExecutor: councilRouter.fallbackExecutor
        )
        // Brain unification Phase A: Wire ModelOrchestrator and DecisionPersistence for staffing routing
        let recruitmentDecisionContext = ModelContext(container)
        let recruitmentOrchestrator = ModelOrchestrator(
            ollamaService: vm.ollamaService,
            modelRouter: councilRouter,
            fallbackExecutor: councilRouter.fallbackExecutor
        )
        let recruitmentDecisionPersistence = DecisionPersistence(modelContext: recruitmentDecisionContext)
        recruitmentDecisionPersistence.modelLearningService = learningService
        recruitment.modelOrchestrator = recruitmentOrchestrator
        recruitment.decisionPersistence = recruitmentDecisionPersistence
        self.roleRecruitmentService = recruitment
        vm.agentScheduler.roleRecruitmentService = recruitment

        // Wire threat filter pipeline for email security scoring
        if let executor = councilRouter.fallbackExecutor {
            let threatPipeline = ThreatFilterPipeline(fallbackExecutor: executor)
            vm.emailSyncService.threatPipeline = threatPipeline
        }

        // Wire folder sync service
        let folderContext = ModelContext(container)
        let folderService = EmailFolderService(modelContext: folderContext)
        vm.emailSyncService.folderService = folderService
        GUSEmailFilter.seedDefaults(in: container.mainContext)
        GUSEmailFilter.seedDefaults(in: folderContext)

        // One-time cleanup: delete orphaned email records whose accountID no longer maps
        // to any known EmailAccount (left behind before cascade-delete was implemented).
        let ctx = container.mainContext
        let knownAccountIDs = Set(
            ((try? ctx.fetch(FetchDescriptor<EmailAccount>())) ?? []).map(\.id)
        )
        let orphanMsgs = ((try? ctx.fetch(FetchDescriptor<EmailMessage>())) ?? [])
            .filter { !knownAccountIDs.contains($0.accountID) }
        let orphanFolders = ((try? ctx.fetch(FetchDescriptor<EmailFolder>())) ?? [])
            .filter { !knownAccountIDs.contains($0.accountID) }
        let orphanDrafts = ((try? ctx.fetch(FetchDescriptor<EmailDraft>())) ?? [])
            .filter { !knownAccountIDs.contains($0.accountID) }
        if !orphanMsgs.isEmpty || !orphanFolders.isEmpty || !orphanDrafts.isEmpty {
            orphanMsgs.forEach { ctx.delete($0) }
            orphanFolders.forEach { ctx.delete($0) }
            orphanDrafts.forEach { ctx.delete($0) }
            try? ctx.save()
        }

        // Migration: ensure all "GUS - " prefixed folders have isGusManaged = true
        // (folders created before this flag was added may have it defaulting to false)
        let allEmailFolders = (try? ctx.fetch(FetchDescriptor<EmailFolder>())) ?? []
        var needsSave = false
        for folder in allEmailFolders {
            if folder.displayName.hasPrefix("GUS - ") && !folder.isGusManaged {
                folder.isGusManaged = true
                needsSave = true
            }
        }
        if needsSave { try? ctx.save() }

        // Per-model personality calibration — empirically tests which model is best for each personality
        let calibration = PersonalityCalibrationEngine(personalityRegistry: registry, modelRouter: councilRouter)
        council.calibrationEngine = calibration
        vm.agentScheduler.calibrationEngine = calibration
        self.calibrationEngine = calibration
        
        // Brain unification Phase A: Wire ModelOrchestrator and DecisionPersistence for council routing
        let councilDecisionContext = ModelContext(container)
        let councilOrchestratorService = ModelOrchestrator(
            ollamaService: vm.ollamaService,
            modelRouter: councilRouter,
            fallbackExecutor: councilRouter.fallbackExecutor
        )
        let councilDecisionPersistence = DecisionPersistence(modelContext: councilDecisionContext)
        councilDecisionPersistence.modelLearningService = learningService
        council.modelOrchestrator = councilOrchestratorService
        council.decisionPersistence = councilDecisionPersistence

        // Enhanced Circuit Breakers
        let circuitBreakerContext = ModelContext(container)
        let brGuard = BlastRadiusGuard()
        self.blastRadiusGuard = brGuard

        let budgetMonitor = TokenBudgetMonitor(modelContext: circuitBreakerContext)
        self.tokenBudgetMonitor = budgetMonitor

        let costService = CostTrendingService(modelContext: circuitBreakerContext)
        self.costTrendingService = costService

        let tracker = InteractionTracker()
        self.interactionTracker = tracker

        let dms = DeadManSwitch(interactionTracker: tracker, agentScheduler: vm.agentScheduler)
        dms.configure(whatsAppService: vm.whatsAppService, modelContext: circuitBreakerContext)
        self.deadManSwitch = dms

        // Wire circuit breaker services into AgentScheduler
        vm.agentScheduler.blastRadiusGuard = brGuard
        vm.agentScheduler.tokenBudgetMonitor = budgetMonitor

        // Budget Enforcement
        let budgetService = BudgetEnforcementService(modelContext: circuitBreakerContext)
        budgetService.resetIfNewMonth()
        self.budgetEnforcementService = budgetService
        vm.agentScheduler.budgetEnforcementService = budgetService

        // Audit Ledger
        let auditLedger = AuditLedgerService(modelContext: circuitBreakerContext)
        auditLedger.archiveIfNeeded()
        self.auditLedger = auditLedger
        vm.agentScheduler.auditLedger = auditLedger
        budgetService.auditLedger = auditLedger
        council.auditLedger = auditLedger

        // Role Calibration Engine — empirically maps local models to AgentRoles
        let calibrationContext = ModelContext(container)
        let judgePanel = JudgePanel(ollamaService: vm.ollamaService)
        let batteryContext = ModelContext(container)
        let testBattery = CalibrationTestBattery(modelContext: batteryContext)
        let roleCalEngine = RoleCalibrationEngine(
            modelContext: calibrationContext,
            ollamaService: vm.ollamaService,
            judgePanel: judgePanel,
            testBattery: testBattery,
            auditLedger: auditLedger
        )
        Task { try? await testBattery.seedIfNeeded() }
        // Wire Claude API key for judge calls — avoids self-judging bias from local models
        let keyLookupContext = ModelContext(container)
        let claudeKey = SecretsStore.resolve(key: "claude-api-key", projectID: nil, context: keyLookupContext)
        Task { await roleCalEngine.setClaudeAPIKey(claudeKey) }
        self.roleCalibrationEngine = roleCalEngine
        vm.agentScheduler.roleCalibrationEngine = roleCalEngine

        // Calibrated model selector — queries matrix for routing decisions
        let selectorContext = ModelContext(container)
        let modelSelector = CalibratedModelSelector(modelContext: selectorContext)
        self.calibratedModelSelector = modelSelector
        vm.agentScheduler.calibratedModelSelector = modelSelector

        // Outcome Tracker — records quality signals and aggregates them into CalibrationMatrix
        let outcomeContext = ModelContext(container)
        self.outcomeTracker = OutcomeTracker(modelContext: outcomeContext, auditLedger: auditLedger)
        // Phase E Slice 4: Wire outcome feedback → learning service bridge
        self.outcomeTracker?.modelLearningService = learningService
        vm.agentScheduler.outcomeTracker = self.outcomeTracker

        // Dead man's switch check every 30 minutes (skip under unit-test host: avoids background Tasks/timers during xcodebuild test)
        if !GusLaunchContext.isUnitTestHostProcess {
            let scheduler = vm.agentScheduler
            let capturedOutcomeTracker = self.outcomeTracker
            let capturedContainer = self.container
            self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms, weak budgetService, weak auditLedger, weak scheduler, weak recruitment] _ in
                dms?.checkAndTrip()
                budgetService?.resetIfNewMonth()
                auditLedger?.archiveIfNeeded()
                scheduler?.checkScheduleUnblocks()
                recruitment?.archiveUnusedRoles()
                if GusApp.shouldRunDailyMaintenance() {
                    Task {
                        await capturedOutcomeTracker?.aggregateOutcomes()
                    }
                    Task { @MainActor in
                        GusApp.runPassiveOutcomeCheck(container: capturedContainer, tracker: capturedOutcomeTracker)
                    }
                }
            }
        }

        // Local API server for agent integration — skip when acting as XCTest app host (avoids 127.0.0.1:19820–29 contention)
        if !GusLaunchContext.isUnitTestHostProcess {
            let server = APIServer(container: container)
            server.workbenchManager = wb
            server.workGraphService = wg
            server.agentScheduler = vm.agentScheduler
            server.start()
            apiServer = server
        }

        // Create automation services
        self.browserAutomationService = BrowserAutomationService(credentialVault: credentialVault)
        self.simulatorAutomationService = SimulatorAutomationService(
            credentialVault: credentialVault,
            simulatorManager: simulatorManager
        )

        // Set notification delegate so tapping notifications opens the right view
        UNUserNotificationCenter.current().delegate = notificationDelegate

        vm.requestNotificationPermission()
        vm.refreshSuggestions()
    }

    // MARK: - Passive Outcome Detection

    /// Checks for tasks completed >24h ago that still have no OutcomeRecord.
    /// Records a passive .accepted signal (weight 0.8) — the assumption that if no one
    /// complained about the output in 24h, it was probably good enough.
    /// Static so it can be called from a Timer closure without capturing `self` (GusApp is a struct).
    @MainActor
    static func runPassiveOutcomeCheck(container: ModelContainer, tracker: OutcomeTracker?) {
        guard let tracker else { return }
        let modelContext = container.mainContext
        let cutoff = Date().addingTimeInterval(-86400)
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.lastPipelineModelID != "" }
        )
        let candidates = (try? modelContext.fetch(descriptor)) ?? []
        let old = candidates.filter { task in
            guard let completedDate = task.completedAt else { return false }
            // Only process tasks that are still in done state — guards against re-opened tasks
            return completedDate < cutoff && task.progressRaw == "done"
        }
        for task in old {
            let taskID = task.id
            let existing = (try? modelContext.fetch(
                FetchDescriptor<OutcomeRecord>(
                    predicate: #Predicate { $0.taskID == taskID }
                )
            )) ?? []
            guard existing.isEmpty else { continue }
            let modelID = task.lastPipelineModelID
            Task {
                await tracker.recordOutcome(
                    taskID: taskID,
                    modelID: modelID,
                    roleSlug: task.staffingPlan?.assignments.first(where: { $0.phase != "recruitment" })?.roleSlug ?? "",
                    signal: .accepted,
                    weight: 0.8
                )
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            if let vm = menuBarViewModel {
                ZStack {
                    MenuBarView(viewModel: vm)
                    NudgeWindowController(nudgeService: vm.nudgeService)
                    DashboardAutoOpener()
                    NotificationWindowOpener()
                }
            }
        } label: {
            HStack(spacing: 4) {
                if let nsImage = menuBarViewModel?.menuBarIconNSImage {
                    Image(nsImage: nsImage)
                } else {
                    Image(systemName: menuBarViewModel?.menuBarIcon ?? "circle")
                }
                Text(menuBarViewModel?.menuBarTitle ?? "Gus")
            }
        }
        .menuBarExtraStyle(.window)

        Window("Gus", id: "main") {
            if let vm = menuBarViewModel {
                MainWindowView(
                    modelContext: container.mainContext,
                    menuBarVM: vm,
                    browserAutomationService: browserAutomationService,
                    simulatorAutomationService: simulatorAutomationService,
                    healthTracker: healthTracker,
                    outcomeTracker: outcomeTracker,
                    costTrendingService: costTrendingService
                )
            }
        }
        .modelContainer(container)
        .defaultLaunchBehavior(.presented)

        WindowGroup("Project", id: "tasks", for: UUID.self) { $projectID in
            if let id = projectID {
                ProjectWindowView(
                    modelContext: container.mainContext,
                    projectID: id,
                    projectConfigService: projectConfigService
                )
            }
        }
        .modelContainer(container)
        .defaultSize(width: 480, height: 580)

        Window("Gus Widget", id: "widget") {
            if let vm = menuBarViewModel {
                FloatingWidgetView(runner: vm.runner)
            }
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .defaultWindowPlacement { _, context in
            let display = context.defaultDisplay.visibleRect
            let position = CGPoint(
                x: display.maxX - 200,
                y: display.minY + 20
            )
            return WindowPlacement(.init(x: position.x, y: position.y))
        }
        .windowLevel(.floating)

        Window("Nudge", id: "nudge") {
            if let vm = menuBarViewModel {
                NudgeView(nudgeService: vm.nudgeService) {
                    vm.startNudgeSuggestion()
                }
            }
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .defaultWindowPlacement { _, context in
            let display = context.defaultDisplay.visibleRect
            let position = CGPoint(
                x: display.midX - 120,
                y: display.minY + 80
            )
            return WindowPlacement(.init(x: position.x, y: position.y))
        }
        .windowLevel(.floating)

        Settings {
            SettingsView(
                agentScheduler: menuBarViewModel?.agentScheduler,
                whatsAppService: menuBarViewModel?.whatsAppService,
                oauthService: menuBarViewModel?.oauthService,
                idleDetectionService: menuBarViewModel?.idleDetectionService,
                calendarService: menuBarViewModel?.calendarService,
                ollamaService: menuBarViewModel?.ollamaService,
                bitNetService: bitNetService,
                sanityChecker: sanityChecker,
                personalityRegistry: personalityRegistry,
                calibrationEngine: calibrationEngine,
                deadManSwitch: deadManSwitch,
                tokenBudgetMonitor: tokenBudgetMonitor,
                budgetEnforcementService: budgetEnforcementService,
                roleCalibrationEngine: roleCalibrationEngine,
                skillPackageService: skillPackageService,
                policyEngine: menuBarViewModel?.policyEngine,
                modelContext: container.mainContext
            )
            .modelContainer(container)
            .task {
                if skillPackageService == nil {
                    let ctx = ModelContext(container)
                    skillPackageService = SkillPackageService(modelContext: ctx)
                    if let sps = skillPackageService {
                        projectConfigService = ProjectConfigService(skillPackageService: sps, modelContext: ctx)
                    }
                }
            }
        }
    }
}

// MARK: - Nudge Window Controller

/// Hidden view inside MenuBarExtra that opens/closes the nudge window based on NudgeService state
struct NudgeWindowController: View {
    let nudgeService: NudgeService
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: nudgeService.shouldShowNudge) { _, show in
                if show {
                    openWindow(id: "nudge")
                } else {
                    dismissWindow(id: "nudge")
                }
            }
    }
}

// MARK: - Dashboard Auto-Opener

/// Hidden view inside MenuBarExtra that opens the main dashboard window on first launch.
struct DashboardAutoOpener: View {
    @Environment(\.openWindow) private var openWindow
    @State private var hasOpened = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task {
                guard !hasOpened else { return }
                hasOpened = true
                openWindow(id: "main")
                AppActivation.bringAllWindowsToFront()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openMainDashboard)) { _ in
                openWindow(id: "main")
                AppActivation.bringAllWindowsToFront()
            }
    }
}

// MARK: - Notification Window Opener

/// Hidden view that listens for notification taps and opens the correct window.
struct NotificationWindowOpener: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onReceive(NotificationCenter.default.publisher(for: .notificationOpenProject)) { notification in
                if let projectID = notification.userInfo?["projectID"] as? UUID {
                    openWindow(id: "tasks", value: projectID)
                    AppActivation.bringAllWindowsToFront()
                }
            }
    }
}
