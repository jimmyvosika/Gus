import SwiftUI
import SwiftData

struct ProjectWindowView: View {
    let modelContext: ModelContext
    let projectID: UUID

    @State private var tasksViewModel: ProjectTasksViewModel?
    @State private var project: Project?

    var body: some View {
        Group {
            if let project, let vm = tasksViewModel {
                TabView {
                    ProjectTasksView(viewModel: vm)
                        .tabItem { Label("Tasks", systemImage: "checklist") }

                    ProjectSettingsView(project: project, modelContext: modelContext)
                        .tabItem { Label("Settings", systemImage: "gear") }
                }
            } else {
                ProgressView()
                    .onAppear { loadProject() }
            }
        }
        .frame(minWidth: 420, minHeight: 520)
    }

    private func loadProject() {
        let id = projectID
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == id }
        )
        guard let found = try? modelContext.fetch(descriptor).first else { return }
        project = found
        tasksViewModel = ProjectTasksViewModel(modelContext: modelContext, project: found)
    }
}
