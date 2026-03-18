import SwiftUI
import AppKit

struct ProjectsView: View {
    @Bindable var viewModel: ProjectsViewModel
    @State private var showingEditor = false
    @State private var showingArchived = false
    @Environment(\.openWindow) private var openWindow

    private var activeProjects: [Project] {
        viewModel.projects.filter { !$0.isArchived }
    }

    private var archivedProjects: [Project] {
        viewModel.projects.filter(\.isArchived)
    }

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
                ForEach(activeProjects, id: \.id) { project in
                    projectRow(project)
                }

                if !archivedProjects.isEmpty {
                    DisclosureGroup(isExpanded: $showingArchived) {
                        ForEach(archivedProjects, id: \.id) { project in
                            HStack {
                                ProjectIconView(project: project, size: 10)
                                VStack(alignment: .leading) {
                                    Text(project.name)
                                        .font(.body)
                                        .foregroundStyle(.secondary)
                                    Text("\(TimeFormatting.duration(minutes: project.weeklyGoalMinutes))/week")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button("Unarchive") {
                                    project.isArchived = false
                                    project.updatedAt = Date()
                                    viewModel.saveChanges()
                                    viewModel.refresh()
                                    NotificationCenter.default.post(name: .projectListChanged, object: nil)
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                        }
                    } label: {
                        Text("Archived (\(archivedProjects.count))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding()
        .onAppear { viewModel.refresh() }
        .sheet(isPresented: $showingEditor) {
            ProjectEditorView(viewModel: viewModel)
        }
    }

    @ViewBuilder
    private func projectRow(_ project: Project) -> some View {
        HStack {
            ProjectIconView(project: project, size: 10)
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
            Button("Edit") {
                openWindow(id: "tasks", value: project.id)
                AppActivation.showInDock()
            }
            .buttonStyle(.borderless)
        }
    }
}
