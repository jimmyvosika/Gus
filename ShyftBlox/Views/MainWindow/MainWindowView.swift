import SwiftUI
import SwiftData

struct MainWindowView: View {
    let modelContext: ModelContext
    let menuBarVM: MenuBarViewModel

    var body: some View {
        TabView {
            DashboardView(
                modelContext: modelContext,
                weekVM: WeekViewModel(
                    modelContext: modelContext,
                    weekService: menuBarVM.weekService
                ),
                projectsVM: ProjectsViewModel(modelContext: modelContext),
                planner: menuBarVM.planner,
                runner: menuBarVM.runner,
                overnightScheduler: menuBarVM.overnightScheduler
            )
            .tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }

            AutopilotView(
                viewModel: AutopilotViewModel(
                    modelContext: modelContext,
                    policyEngine: menuBarVM.policyEngine
                )
            )
            .tabItem { Label("Autopilot", systemImage: "shield.checkered") }

            WorkbenchView(
                viewModel: WorkbenchViewModel(
                    modelContext: modelContext,
                    workbenchManager: menuBarVM.workbenchManager
                )
            )
            .tabItem { Label("Workbench", systemImage: "terminal") }

            WorkGraphView(
                viewModel: WorkGraphViewModel(
                    modelContext: modelContext,
                    workGraphService: menuBarVM.workGraphService,
                    overnightScheduler: menuBarVM.overnightScheduler,
                    workbenchManager: menuBarVM.workbenchManager
                )
            )
            .tabItem { Label("Work Graph", systemImage: "point.3.connected.trianglepath.dotted") }

            HistoryView(viewModel: HistoryViewModel(modelContext: modelContext))
                .tabItem { Label("History", systemImage: "clock") }
        }
        .frame(minWidth: 700, minHeight: 700)
    }
}
