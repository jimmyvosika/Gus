import SwiftUI
import SwiftData

struct MainWindowView: View {
    let modelContext: ModelContext
    let menuBarVM: MenuBarViewModel

    var body: some View {
        TabView {
            TodayView(viewModel: TodayViewModel(
                modelContext: modelContext,
                planner: menuBarVM.planner,
                runner: menuBarVM.runner
            ))
            .tabItem { Label("Today", systemImage: "calendar.day.timeline.left") }

            WeekView(viewModel: WeekViewModel(
                modelContext: modelContext,
                weekService: menuBarVM.weekService
            ))
            .tabItem { Label("Week", systemImage: "chart.bar") }

            ProjectsView(viewModel: ProjectsViewModel(modelContext: modelContext))
                .tabItem { Label("Projects", systemImage: "folder") }

            HistoryView(viewModel: HistoryViewModel(modelContext: modelContext))
                .tabItem { Label("History", systemImage: "clock") }
        }
        .frame(minWidth: 600, minHeight: 450)
    }
}
