import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

struct ProjectSettingsView: View {
    let project: Project
    let modelContext: ModelContext
    var projectConfigService: ProjectConfigService?

    @State private var name: String = ""
    @State private var colorHex: String = ProjectColor.blue
    @State private var goalHours: Int = 1
    @State private var goalMinutes: Int = 0
    @State private var enforcementMode: EnforcementMode = .hard
    @State private var scheduledSlots: Data = ScheduleService.emptyGrid()
    @State private var preferredBlock: Int = 60
    @State private var allowOverGoal: Bool = true
    @State private var isActive: Bool = true
    @State private var logoData: Data? = nil
    @State private var iconType: String = "circle"
    @State private var iconEmoji: String = ""
    @State private var localFolderPath: String = ""
    @State private var launchActions: [ProjectLaunchAction] = []
    @State private var hasChanges: Bool = false
    @State private var showingDeleteConfirmation: Bool = false
    @State private var deleteConfirmText: String = ""
    @State private var isExportingConfig = false
    @State private var exportConfigURL: URL? = nil
    @State private var exportConfigError: String? = nil
    @State private var showImportConfigPicker = false
    @State private var importConfigResult: ProjectImportResult? = nil
    @State private var importConfigError: String? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Project Name
                EditorSection("Project Name") {
                    TextField("Project name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .onChange(of: name) { _, _ in hasChanges = true }
                }

                // Appearance (3-box selector)
                EditorSection("Appearance", help: "Choose how this project appears in the menu bar and throughout the app. Click a box to select it, click again to customize.") {
                    IconTypeSelectorSection(
                        iconType: $iconType,
                        colorHex: $colorHex,
                        iconEmoji: $iconEmoji,
                        logoData: $logoData
                    )
                    .onChange(of: iconType) { _, _ in hasChanges = true }
                    .onChange(of: colorHex) { _, _ in hasChanges = true }
                    .onChange(of: iconEmoji) { _, _ in hasChanges = true }
                    .onChange(of: logoData) { _, _ in hasChanges = true }
                }

                // Weekly Goal
                EditorSection("Weekly Goal", help: "Total time you want to spend on this project each week. Goals are pro-rated if you start mid-week.") {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hours")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Text("\(goalHours)")
                                    .font(.title2.monospacedDigit())
                                    .frame(width: 36, alignment: .trailing)
                                Stepper("", value: $goalHours, in: 0...80)
                                    .labelsHidden()
                                    .onChange(of: goalHours) { _, _ in hasChanges = true }
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Minutes")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Text("\(goalMinutes)")
                                    .font(.title2.monospacedDigit())
                                    .frame(width: 36, alignment: .trailing)
                                Stepper("", value: $goalMinutes, in: 0...55, step: 5)
                                    .labelsHidden()
                                    .onChange(of: goalMinutes) { _, _ in hasChanges = true }
                            }
                        }
                        Spacer()
                        Text("\(goalHours)h \(goalMinutes)m / week")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Allow work beyond weekly goal", isOn: $allowOverGoal)
                        .help("When enabled, this project can still appear in suggestions after reaching its weekly goal.")
                        .onChange(of: allowOverGoal) { _, _ in hasChanges = true }
                }

                // Preferred Block Duration
                EditorSection("Block Duration", help: "Default length of focus blocks. Blocks auto-shrink when remaining time is less than preferred.") {
                    BlockStepper(label: "Preferred", value: $preferredBlock, range: 5...240, step: 5)
                        .onChange(of: preferredBlock) { _, _ in hasChanges = true }
                }

                // Schedule
                EditorSection("Schedule", help: "Set when you're available to work on this project. Click to toggle, drag to fill a range.") {
                    ScheduleGridView(
                        slots: Binding(
                            get: { scheduledSlots },
                            set: { scheduledSlots = $0; hasChanges = true }
                        ),
                        projectColorHex: colorHex
                    )

                    Picker("Enforcement", selection: $enforcementMode) {
                        ForEach(EnforcementMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: enforcementMode) { _, _ in hasChanges = true }
                }

                // Status
                EditorSection("Status", help: "Inactive projects won't appear in suggestions or the queue.") {
                    Toggle("Project is active", isOn: $isActive)
                        .onChange(of: isActive) { _, _ in hasChanges = true }
                }

                // Local Folder
                EditorSection("Local Folder", help: "Link a filesystem folder to this project. Used as default when opening folders via launch actions.") {
                    HStack {
                        if localFolderPath.isEmpty {
                            Text("No folder selected")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        } else {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.secondary)
                            Text(localFolderPath)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("Choose…") { chooseProjectFolder() }
                            .controlSize(.small)
                        if !localFolderPath.isEmpty {
                            Button(role: .destructive) {
                                localFolderPath = ""
                                hasChanges = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                // Launch Actions
                EditorSection("Launch Actions", help: "Actions to run automatically when you start a focus block for this project.") {
                    if launchActions.isEmpty {
                        Text("No launch actions configured")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(launchActions.enumerated()), id: \.element.id) { index, action in
                            HStack(spacing: 8) {
                                Image(systemName: action.type.icon)
                                    .frame(width: 16)
                                    .foregroundStyle(.secondary)

                                Picker("", selection: Binding(
                                    get: { launchActions[index].type },
                                    set: { launchActions[index].type = $0; hasChanges = true }
                                )) {
                                    ForEach(LaunchActionType.allCases, id: \.self) { type in
                                        Text(type.label).tag(type)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 110)

                                TextField(launchActionPlaceholder(for: action.type), text: Binding(
                                    get: { launchActions[index].value },
                                    set: { launchActions[index].value = $0; hasChanges = true }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)

                                // Picker button for folder/app types
                                if action.type == .folder {
                                    Button {
                                        chooseLaunchFolder(for: index)
                                    } label: {
                                        Image(systemName: "folder.badge.plus")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Browse for folder")
                                } else if action.type == .app {
                                    Button {
                                        chooseLaunchApp(for: index)
                                    } label: {
                                        Image(systemName: "app.badge.fill")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Browse for application")
                                }

                                Button {
                                    launchActions.remove(at: index)
                                    hasChanges = true
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    Button {
                        launchActions.append(ProjectLaunchAction(type: .url, value: ""))
                        hasChanges = true
                    } label: {
                        Label("Add Action", systemImage: "plus.circle")
                    }
                    .controlSize(.small)
                }

                // Project Config
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Project Config")
                        .font(.headline)
                    Text("Bundle all project roles and MCP config into a portable package.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button {
                            exportConfig()
                        } label: {
                            Label("Export Config", systemImage: "square.and.arrow.up")
                        }
                        .disabled(projectConfigService == nil || isExportingConfig)

                        Button {
                            showImportConfigPicker = true
                        } label: {
                            Label("Import Config", systemImage: "square.and.arrow.down")
                        }
                        .disabled(projectConfigService == nil)
                    }
                    if let url = exportConfigURL {
                        HStack {
                            Image(systemName: "checkmark.circle").foregroundStyle(.green)
                            Text("Exported to \(url.lastPathComponent)")
                            Button("Show in Finder") {
                                NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
                            }
                            .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                        }
                        .font(.caption)
                    }
                    if let err = exportConfigError {
                        Text("Error: \(err)").font(.caption).foregroundStyle(.red)
                    }
                    if let result = importConfigResult {
                        Text("✓ Imported '\(result.projectName)': \(result.importResult.rolesImported) roles")
                            .font(.caption).foregroundStyle(.green)
                    }
                    if let err = importConfigError {
                        Text("Error: \(err)").font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 8)

                // Archive & Delete
                HStack {
                    Button {
                        archiveProject()
                    } label: {
                        Image(systemName: "archivebox")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.orange)
                    .help("Archive this project (hide from views, can unarchive later)")

                    Spacer()

                    Button(role: .destructive) {
                        showingDeleteConfirmation = true
                        deleteConfirmText = ""
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .help("Permanently delete this project")
                }

                // Save button
                if hasChanges {
                    HStack {
                        Spacer()
                        Button("Save Changes") {
                            save()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        Spacer()
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .onAppear { loadProject() }
        .fileImporter(
            isPresented: $showImportConfigPicker,
            allowedContentTypes: [.folder, .zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                importConfig(from: url)
            }
        }
        .sheet(isPresented: $showingDeleteConfirmation) {
            VStack(spacing: 16) {
                Text("Delete \(name)?")
                    .font(.headline)
                Text("This will remove the project and all its sessions and tasks. This cannot be undone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Text("Type **delete \(name)** to confirm:")
                    .font(.callout)

                TextField("", text: $deleteConfirmText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 250)

                HStack(spacing: 12) {
                    Button("Cancel") {
                        showingDeleteConfirmation = false
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Delete") {
                        deleteProject()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(deleteConfirmText != "delete \(name)")
                }
            }
            .padding(24)
            .frame(width: 350)
        }
    }

    private func archiveProject() {
        project.isArchived = true
        project.updatedAt = Date()
        try? modelContext.save()
        dismiss()
    }

    private func deleteProject() {
        let deletedID = project.id
        showingDeleteConfirmation = false
        if let rules = project.rules {
            modelContext.delete(rules)
        }
        modelContext.delete(project)
        try? modelContext.save()

        // Notify system so project windows close and planner refreshes
        NotificationCenter.default.post(
            name: .projectDidDelete,
            object: nil,
            userInfo: ["projectID": deletedID]
        )
        NotificationCenter.default.post(name: .projectListChanged, object: nil)

        dismiss()
    }

    // MARK: - Load / Save

    private func loadProject() {
        name = project.name
        colorHex = project.colorHex
        goalHours = project.weeklyGoalMinutes / 60
        goalMinutes = project.weeklyGoalMinutes % 60
        preferredBlock = project.preferredBlockMinutes
        allowOverGoal = project.allowOverGoal
        isActive = project.isActive
        logoData = project.logoData
        iconType = project.iconType
        iconEmoji = project.iconEmoji
        localFolderPath = project.localFolderPath
        launchActions = project.launchActions
        if let rules = project.rules {
            enforcementMode = rules.enforcementMode

            // Load slot grid (auto-migrate from buckets if empty)
            if rules.allowedSlots.isEmpty {
                let migrated = ScheduleService.convertFromBuckets(
                    dayMask: rules.dayMask,
                    bucketMask: rules.bucketMask,
                    preferBucketMask: rules.preferBucketMask
                )
                scheduledSlots = migrated.allowed
            } else {
                scheduledSlots = rules.allowedSlots
            }
        }
        hasChanges = false
    }

    private func save() {
        let totalMinutes = goalHours * 60 + goalMinutes
        project.name = name
        project.colorHex = colorHex
        project.weeklyGoalMinutes = totalMinutes
        // Auto-derive min/max from preferred
        project.minBlockMinutes = max(15, preferredBlock - 15)
        project.preferredBlockMinutes = preferredBlock
        project.maxBlockMinutes = preferredBlock * 2
        project.allowOverGoal = allowOverGoal
        project.isActive = isActive
        project.logoData = logoData
        project.iconType = iconType
        project.iconEmoji = iconEmoji
        project.localFolderPath = localFolderPath
        project.launchActions = launchActions
        project.updatedAt = Date()
        if let rules = project.rules {
            rules.enforcementMode = enforcementMode
            rules.allowedSlots = scheduledSlots
            rules.preferredSlots = scheduledSlots
        }
        try? modelContext.save()
        hasChanges = false
    }

    // MARK: - Folder / App Pickers

    private func chooseProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder for this project"
        if panel.runModal() == .OK, let url = panel.url {
            localFolderPath = url.path
            hasChanges = true
        }
    }

    private func chooseLaunchFolder(for index: Int) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder to open when starting this project"
        if panel.runModal() == .OK, let url = panel.url {
            launchActions[index].value = url.path
            hasChanges = true
        }
    }

    private func chooseLaunchApp(for index: Int) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose an application to launch"
        if panel.runModal() == .OK, let url = panel.url {
            launchActions[index].value = url.path
            hasChanges = true
        }
    }

    private func launchActionPlaceholder(for type: LaunchActionType) -> String {
        switch type {
        case .url: "https://example.com"
        case .app: "Terminal"
        case .folder: "/path/to/folder"
        case .command: "open -a Terminal"
        }
    }

    // MARK: - Project Config

    private func exportConfig() {
        guard let service = projectConfigService else { return }
        isExportingConfig = true
        exportConfigError = nil
        exportConfigURL = nil
        Task {
            do {
                let slug = project.name.lowercased().replacingOccurrences(of: " ", with: "")
                let url = try await service.exportProjectConfig(
                    projectSlug: slug,
                    projectName: project.name,
                    projectPath: project.localFolderPath
                )
                exportConfigURL = url
            } catch {
                exportConfigError = error.localizedDescription
            }
            isExportingConfig = false
        }
    }

    private func importConfig(from url: URL) {
        guard let service = projectConfigService else { return }
        importConfigResult = nil
        importConfigError = nil
        Task {
            do {
                let result = try await service.importProjectConfig(
                    from: url,
                    projectPath: project.localFolderPath
                )
                importConfigResult = result
            } catch {
                importConfigError = error.localizedDescription
            }
        }
    }
}
