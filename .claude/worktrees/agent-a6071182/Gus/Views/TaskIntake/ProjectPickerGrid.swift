import SwiftUI
import AppKit

/// Grid of project cards for selecting which project a new task belongs to.
///
/// Shows active, non-archived projects. When a project without a local folder
/// is selected, shows an inline prompt to choose a folder before continuing.
struct ProjectPickerGrid: View {
    let projects: [Project]
    let onSelect: (Project) -> Void
    var pendingFolderProject: Project?
    var onSetFolder: ((String) -> Void)?
    var onCancelFolder: (() -> Void)?

    private let columns = [
        GridItem(.adaptive(minimum: 160, maximum: 200), spacing: 12),
    ]

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "plus.circle")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)

            Text("Select a Project")
                .font(.title2.bold())

            Text("Choose which project this task belongs to")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if projects.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(projects, id: \.id) { project in
                            projectCard(project)
                        }
                    }
                    .padding(.horizontal)
                }
                .frame(maxHeight: 400)
            }

            // Folder requirement prompt
            if let pending = pendingFolderProject {
                folderPrompt(for: pending)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.2), value: pendingFolderProject?.id)
    }

    // MARK: - Project Card

    private func projectCard(_ project: Project) -> some View {
        let isPending = pendingFolderProject?.id == project.id

        return Button {
            onSelect(project)
        } label: {
            VStack(spacing: 8) {
                // Icon
                Group {
                    if project.iconType == "emoji" && !project.iconEmoji.isEmpty {
                        Text(project.iconEmoji)
                            .font(.title)
                    } else {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 32, height: 32)
                    }
                }
                .frame(height: 36)

                // Name
                Text(project.name)
                    .font(.headline)
                    .lineLimit(1)

                // Folder status
                if project.localFolderPath.isEmpty {
                    Label("No folder linked", systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Label("Ready", systemImage: "checkmark")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        isPending ? Color.orange : Color.secondary.opacity(0.2),
                        lineWidth: isPending ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Folder Prompt

    private func folderPrompt(for project: Project) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.title3)
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(project.name) needs a project folder")
                        .font(.headline)
                    Text("Select the local folder for this project so Gus can scan it for context.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    chooseFolder()
                } label: {
                    Label("Choose Folder", systemImage: "folder")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button("Cancel") {
                    onCancelFolder?()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.callout)
            }
        }
        .padding(16)
        .frame(maxWidth: 460)
        .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.orange.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Folder Picker

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the project folder for \(pendingFolderProject?.name ?? "this project")"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        onSetFolder?(url.path)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No projects found")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Create a project with a local folder in Project Settings first.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}
