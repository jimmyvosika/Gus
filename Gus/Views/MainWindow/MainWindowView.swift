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

    var body: some View {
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
                councilOrchestrator: menuBarVM.agentScheduler.councilOrchestrator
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

            AutopilotView(
                viewModel: AutopilotViewModel(
                    modelContext: modelContext,
                    policyEngine: menuBarVM.policyEngine
                )
            )
            .tabItem { Label("Autopilot", systemImage: "shield.checkered") }
            .tag("autopilot")

            WorkbenchView(
                viewModel: WorkbenchViewModel(
                    modelContext: modelContext,
                    workbenchManager: menuBarVM.workbenchManager
                )
            )
            .tabItem { Label("Workbench", systemImage: "terminal") }
            .tag("workbench")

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

            HistoryView(viewModel: HistoryViewModel(modelContext: modelContext))
                .tabItem { Label("History", systemImage: "clock") }
                .tag("history")

            WebTasksView(automationService: browserAutomationService)
                .tabItem { Label("Web Tasks", systemImage: "globe") }
                .tag("webtasks")

            SimulatorTasksView(automationService: simulatorAutomationService)
                .tabItem { Label("Simulator", systemImage: "iphone") }
                .tag("simulator")

            TaskIntakeView(
                viewModel: {
                    let prefEngine = PreferenceInferenceEngine(modelContext: modelContext)
                    let engine = IntakeEngine(modelContext: modelContext)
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
        }
        .frame(minWidth: 700, minHeight: 700)
        .onReceive(NotificationCenter.default.publisher(for: .openTaskChat)) { notification in
            if let taskID = notification.userInfo?["taskID"] as? UUID {
                pendingAgentTaskID = taskID
            }
            selectedTab = "taskChat"
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAgentChat)) { notification in
            // Backward compatibility: old callers still using .openAgentChat
            if let taskID = notification.userInfo?["taskID"] as? UUID {
                pendingAgentTaskID = taskID
            }
            selectedTab = "taskChat"
        }
    }
}
