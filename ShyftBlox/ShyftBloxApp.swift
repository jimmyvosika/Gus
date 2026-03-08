import SwiftUI
import SwiftData
import Combine

@main
struct ShyftBloxApp: App {
    let container: ModelContainer

    @State private var menuBarViewModel: MenuBarViewModel?
    private var apiServer: APIServer?
    private var workbenchManager: WorkbenchManager?
    private var workGraphService: WorkGraphService?

    private static let schema = Schema([
        Project.self, ProjectRules.self, Week.self,
        WeeklyOverride.self, Session.self, PlanQueueItem.self,
        ProjectTask.self,
        PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
        WorkbenchSession.self,
        MeetingTranscript.self, WorkItem.self,
        OvernightBatch.self,
        TonightQueueEntry.self
    ])

    init() {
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

        // Start the local API server for agent integration
        let server = APIServer(container: container)
        server.workbenchManager = wb
        server.workGraphService = wg
        server.start()
        apiServer = server
    }

    var body: some Scene {
        MenuBarExtra {
            if let vm = menuBarViewModel {
                ZStack {
                    MenuBarView(viewModel: vm)
                    NudgeWindowController(nudgeService: vm.nudgeService)
                }
            } else {
                Text("Loading...")
                    .onAppear {
                        let context = container.mainContext
                        SeedDataService.seedIfNeeded(context: context)
                        menuBarViewModel = MenuBarViewModel(modelContext: context, workbenchManager: workbenchManager, workGraphService: workGraphService)
                        apiServer?.overnightScheduler = menuBarViewModel?.overnightScheduler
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
                Text(menuBarViewModel?.menuBarTitle ?? "ShyftBlox")
            }
        }
        .menuBarExtraStyle(.window)

        Window("ShyftBlox", id: "main") {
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

        Window("ShyftBlox Widget", id: "widget") {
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
                overnightScheduler: menuBarViewModel?.overnightScheduler,
                whatsAppService: menuBarViewModel?.whatsAppService
            )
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
