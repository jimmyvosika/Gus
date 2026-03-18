import SwiftUI
import SwiftData

struct ProjectWindowView: View {
    let modelContext: ModelContext
    let projectID: UUID
    var projectConfigService: ProjectConfigService?

    @State private var tasksViewModel: ProjectTasksViewModel?
    @State private var project: Project?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let project, let vm = tasksViewModel {
                TabView {
                    ProjectTasksView(viewModel: vm)
                        .tabItem { Label("Tasks", systemImage: "checklist") }

                    ProjectKnowledgeView(
                        viewModel: ProjectKnowledgeViewModel(
                            project: project,
                            modelContext: modelContext
                        )
                    )
                    .tabItem { Label("Knowledge", systemImage: "brain.head.profile") }

                    ProjectSettingsView(project: project, modelContext: modelContext, projectConfigService: projectConfigService)
                        .tabItem { Label("Settings", systemImage: "gear") }
                }
            } else {
                ProgressView()
                    .onAppear { loadProject() }
            }
        }
        .frame(minWidth: 420, minHeight: 520)
        .onReceive(NotificationCenter.default.publisher(for: .projectDidDelete)) { notification in
            if let deletedID = notification.userInfo?["projectID"] as? UUID,
               deletedID == projectID {
                dismiss()
            }
        }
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
