import SwiftUI

struct ProjectsView: View {
    @Bindable var viewModel: ProjectsViewModel
    @State private var showingEditor = false
    @State private var editingProject: Project?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Projects")
                    .font(.headline)
                Spacer()
                Button("Add Project") { showingEditor = true }
                    .buttonStyle(.bordered)
            }

            List {
                ForEach(viewModel.projects, id: \.id) { project in
                    HStack {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading) {
                            Text(project.name)
                                .font(.body)
                            Text("\(TimeFormatting.duration(minutes: project.weeklyGoalMinutes))/week")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !project.isActive {
                            Text("Inactive")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("Edit") { editingProject = project }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding()
        .onAppear { viewModel.refresh() }
        .sheet(isPresented: $showingEditor) {
            ProjectEditorView(viewModel: viewModel, project: nil)
        }
        .sheet(item: $editingProject) { project in
            ProjectEditorView(viewModel: viewModel, project: project)
        }
    }
}
