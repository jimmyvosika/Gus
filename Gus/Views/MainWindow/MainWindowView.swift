import SwiftUI
import SwiftData

struct MainWindowView: View {
    let modelContext: ModelContext
    let menuBarVM: MenuBarViewModel
    var browserAutomationService: BrowserAutomationService?
    var simulatorAutomationService: SimulatorAutomationService?
    var healthTracker: ProviderHealthTracker?
    var outcomeTracker: OutcomeTracker?
    var costTrendingService: CostTrendingService?
    @State private var selectedTab: String = "dashboard"
    @State private var pendingAgentTaskID: UUID?
    @State private var activeProjectID: UUID? = nil

    var body: some View {
        Group {
            if let projectID = activeProjectID {
                ProjectExplorerView(
                    activeProjectID: $activeProjectID,
                    modelContext: modelContext,
                    menuBarVM: menuBarVM
                )
            } else {
                mainTabView
            }
        }
        .frame(minWidth: 700, minHeight: 700)
        .onReceive(NotificationCenter.default.publisher(for: .openTaskChat)) { notification in
            if let taskID = notification.userInfo?["taskID"] as? UUID {
                pendingAgentTaskID = taskID
            }
            activeProjectID = nil
            selectedTab = "taskChat"
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAgentChat)) { notification in
            if let taskID = notification.userInfo?["taskID"] as? UUID {
                pendingAgentTaskID = taskID
            }
            activeProjectID = nil
            selectedTab = "taskChat"
        }
    }

    private var mainTabView: some View {
        TabView(selection: $selectedTab) {
            DashboardView(
                modelContext: modelContext,
                weekVM: WeekViewModel(
                    modelContext: modelContext,
                    weekService: menuBarVM.weekService
                ),
                projectsVM: ProjectsViewModel(modelContext: modelContext),
                planner: menuBarVM.planner,
                runner: menuBarVM.runner,
                agentScheduler: menuBarVM.agentScheduler,
                dashboardVM: DashboardViewModel(
                    modelContext: modelContext,
                    calendarService: menuBarVM.calendarService,
                    agentScheduler: menuBarVM.agentScheduler
                ),
                calendarService: menuBarVM.calendarService,
                healthTracker: healthTracker,
                councilOrchestrator: menuBarVM.agentScheduler.councilOrchestrator,
                onOpenProject: { id in activeProjectID = id }
            )
            .tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }
            .tag("dashboard")

            MorningReviewView(
                modelContext: modelContext,
                outcomeTracker: outcomeTracker,
                costTrendingService: costTrendingService
            )
            .tabItem { Label("Morning Review", systemImage: "sun.horizon.fill") }
            .tag("morningReview")

            EmailInboxView(
                viewModel: EmailInboxViewModel(
                    modelContext: modelContext,
                    syncService: menuBarVM.emailSyncService
                ),
                modelContext: modelContext,
                ollamaService: menuBarVM.ollamaService
            )
            .tabItem { Label("Email", systemImage: "envelope") }
            .tag("email")

            TaskChatView(
                modelContext: modelContext,
                pendingTaskID: $pendingAgentTaskID,
                councilOrchestrator: menuBarVM.agentScheduler.councilOrchestrator,
                personalityRegistry: menuBarVM.agentScheduler.personalityRegistry
            )
            .tabItem { Label("Task Chat", systemImage: "bubble.left.and.bubble.right") }
            .tag("taskChat")

            WorkGraphView(
                viewModel: WorkGraphViewModel(
                    modelContext: modelContext,
                    workGraphService: menuBarVM.workGraphService,
                    agentScheduler: menuBarVM.agentScheduler,
                    workbenchManager: menuBarVM.workbenchManager
                )
            )
            .tabItem { Label("Work Graph", systemImage: "point.3.connected.trianglepath.dotted") }
            .tag("workgraph")

            TaskIntakeView(
                viewModel: {
                    let prefEngine = PreferenceInferenceEngine(modelContext: modelContext)
                    let taskRouter = ModelRouter(ollamaService: menuBarVM.ollamaService)
                    taskRouter.healthTracker = menuBarVM.agentScheduler.healthTracker
                    taskRouter.qualityGate = menuBarVM.agentScheduler.qualityGate
                    taskRouter.learningService = menuBarVM.agentScheduler.learningService
                    taskRouter.bitNetService = menuBarVM.agentScheduler.bitNetService
                    taskRouter.sanityChecker = menuBarVM.agentScheduler.sanityChecker
                    let engine = IntakeEngine(
                        modelContext: modelContext,
                        ollamaService: menuBarVM.ollamaService,
                        modelRouter: taskRouter,
                        fallbackExecutor: taskRouter.fallbackExecutor,
                        policyEngine: menuBarVM.policyEngine
                    )
                    engine.preferenceEngine = prefEngine
                    let vm = TaskIntakeViewModel(
                        modelContext: modelContext,
                        agentScheduler: menuBarVM.agentScheduler,
                        intakeEngine: engine,
                        intelService: ProjectIntelService()
                    )
                    vm.preferenceInferenceEngine = prefEngine
                    return vm
                }()
            )
            .tabItem { Label("New Task", systemImage: "plus.circle") }
            .tag("newTask")

            OtherTabView(
                workbenchVM: WorkbenchViewModel(modelContext: modelContext, workbenchManager: menuBarVM.workbenchManager),
                historyVM: HistoryViewModel(modelContext: modelContext),
                browserAutomationService: browserAutomationService,
                simulatorAutomationService: simulatorAutomationService,
                councilOrchestrator: menuBarVM.agentScheduler.councilOrchestrator,
                personalityRegistry: menuBarVM.agentScheduler.personalityRegistry
            )
            .tabItem { Label("Other", systemImage: "ellipsis.circle") }
            .tag("other")
        }
    }
}
