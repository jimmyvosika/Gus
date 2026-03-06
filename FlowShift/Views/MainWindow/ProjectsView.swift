import SwiftUI
import AppKit

struct ProjectsView: View {
    @Bindable var viewModel: ProjectsViewModel
    @State private var showingEditor = false
    @Environment(\.openWindow) private var openWindow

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
                        Button("Edit") {
                            openWindow(id: "tasks", value: project.id)
                            NSApp.activate(ignoringOtherApps: true)
                        }
                        .buttonStyle(.borderless)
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
}
