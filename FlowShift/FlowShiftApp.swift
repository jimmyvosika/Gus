import SwiftUI
import SwiftData

@main
struct FlowShiftApp: App {
    let container: ModelContainer

    @State private var menuBarViewModel: MenuBarViewModel?

    init() {
        do {
            container = try ModelContainer(
                for: Project.self, ProjectRules.self, Week.self,
                     WeeklyOverride.self, Session.self, PlanQueueItem.self,
                     ProjectTask.self
            )
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        MenuBarExtra {
            if let vm = menuBarViewModel {
                MenuBarView(viewModel: vm)
            } else {
                Text("Loading...")
                    .onAppear {
                        let context = container.mainContext
                        SeedDataService.seedIfNeeded(context: context)
                        menuBarViewModel = MenuBarViewModel(modelContext: context)
                        menuBarViewModel?.requestNotificationPermission()
                        menuBarViewModel?.refreshSuggestions()
                    }
            }
        } label: {
            HStack(spacing: 4) {
                if let nsImage = menuBarViewModel?.menuBarIconNSImage {
                    Image(nsImage: nsImage)
                } else {
                    Image(systemName: menuBarViewModel?.menuBarIcon ?? "circle")
                }
                Text(menuBarViewModel?.menuBarTitle ?? "FlowShift")
            }
        }
        .menuBarExtraStyle(.window)

        Window("FlowShift", id: "main") {
            if let vm = menuBarViewModel {
                MainWindowView(modelContext: container.mainContext, menuBarVM: vm)
            }
        }

        WindowGroup("Project", id: "tasks", for: UUID.self) { $projectID in
            if let id = projectID {
                ProjectWindowView(
                    modelContext: container.mainContext,
                    projectID: id
                )
            }
        }
        .defaultSize(width: 480, height: 580)

        Window("FlowShift Widget", id: "widget") {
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
    }
}

