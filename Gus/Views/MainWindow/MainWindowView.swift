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
                ollamaService: menuBarVM.ollamaService,
                modelLearningService: menuBarVM.agentScheduler.learningService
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
        .toolbar {
            ToolbarItem(placement: .automatic) {
                VersionBadgeView()
            }
        }
    }
}

// MARK: - Version Badge

/// Version badge displayed in the upper-right toolbar area.
/// Brain unification Phase A: Development version visibility.
struct VersionBadgeView: View {
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }
    
    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
    }
    
    private var versionString: String {
        "\(version) (\(build))"
    }
    
    /// Deterministic color for version badge based on version/build.
    /// Uses a stable palette of 6 colors that change when version changes.
    private var badgeColor: String {
        let combined = "\(version)-\(build)"
        let hash = combined.hashValue
        let index = abs(hash) % 6
        
        let palette = [
            "#3B82F6",  // Blue
            "#8B5CF6",  // Purple
            "#10B981",  // Green
            "#F59E0B",  // Orange
            "#EC4899",  // Pink
            "#14B8A6"   // Teal
        ]
        
        return palette[index]
    }
    
    var body: some View {
        Text(versionString)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: badgeColor))
            )
            .help("Gus \(versionString) — Brain Unification Phase A")
    }
}
