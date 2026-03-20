import SwiftUI
import SwiftData

struct ProjectExplorerView: View {
    @Binding var activeProjectID: UUID?
    let modelContext: ModelContext
    let menuBarVM: MenuBarViewModel

    @Query(sort: \Project.name) private var allProjects: [Project]
    @State private var selectedProjectID: UUID?

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                // Back to dashboard header
                HStack {
                    Button {
                        activeProjectID = nil
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Dashboard")
                                .font(.system(size: 13))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()

                // Project list
                List(allProjects, selection: $selectedProjectID) { project in
                    HStack(spacing: 8) {
                        projectIcon(for: project)
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(project.name)
                                .font(.system(size: 13, weight: .medium))
                            if !project.isActive {
                                Text("Inactive")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .tag(project.id)
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 280)
        } detail: {
            if let id = selectedProjectID ?? activeProjectID {
                ProjectWindowView(
                    modelContext: modelContext,
                    projectID: id,
                    projectConfigService: nil
                )
            } else {
                ContentUnavailableView(
                    "Select a Project",
                    systemImage: "folder",
                    description: Text("Choose a project from the sidebar.")
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            selectedProjectID = activeProjectID
        }
        .onChange(of: activeProjectID) { _, newID in
            selectedProjectID = newID
        }
        .onChange(of: selectedProjectID) { _, newID in
            if let newID { activeProjectID = newID }
        }
    }

    @ViewBuilder
    private func projectIcon(for project: Project) -> some View {
        let tint = Color(hex: project.colorHex)
        switch project.iconType {
        case "emoji":
            Text(project.iconEmoji)
                .font(.system(size: 16))
        case "logo":
            if let data = project.logoData, let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "folder.fill")
                    .foregroundStyle(tint)
            }
        default:
            // "circle" or any other
            Circle()
                .fill(tint)
                .frame(width: 16, height: 16)
        }
    }
}
