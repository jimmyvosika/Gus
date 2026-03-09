import SwiftUI
import SwiftData

struct MainWindowView: View {
    let modelContext: ModelContext
    let menuBarVM: MenuBarViewModel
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
                calendarService: menuBarVM.calendarService
            )
            .tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }
            .tag("dashboard")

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
                modelContext: modelContext
            )
            .tabItem { Label("Email", systemImage: "envelope") }
            .tag("email")

            AgentChatView(modelContext: modelContext, pendingTaskID: $pendingAgentTaskID)
                .tabItem { Label("Agent", systemImage: "sparkle") }
                .tag("agent")

            HistoryView(viewModel: HistoryViewModel(modelContext: modelContext))
                .tabItem { Label("History", systemImage: "clock") }
                .tag("history")
        }
        .frame(minWidth: 700, minHeight: 700)
        .onReceive(NotificationCenter.default.publisher(for: .openAgentChat)) { notification in
            if let taskID = notification.userInfo?["taskID"] as? UUID {
                pendingAgentTaskID = taskID
            }
            selectedTab = "agent"
        }
    }
}
