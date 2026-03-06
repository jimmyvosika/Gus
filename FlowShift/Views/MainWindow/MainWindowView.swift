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
                runner: menuBarVM.runner
            )
            .tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }

            HistoryView(viewModel: HistoryViewModel(modelContext: modelContext))
                .tabItem { Label("History", systemImage: "clock") }
        }
        .frame(minWidth: 700, minHeight: 700)
    }
}
