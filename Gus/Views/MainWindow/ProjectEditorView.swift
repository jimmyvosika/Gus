import SwiftUI
import AppKit

struct ProjectEditorView: View {
    @Bindable var viewModel: ProjectsViewModel
    @Environment(\.dismiss) var dismiss

    @State private var name: String = ""
    @State private var colorHex: String = ProjectColor.blue
    @State private var iconType: String = "circle"
    @State private var iconEmoji: String = ""
    @State private var logoData: Data? = nil
    @State private var goalHours: Int = 1
    @State private var goalMinutes: Int = 0
    @State private var preferredBlock: Int = 60
    @State private var allowOverGoal: Bool = true
    @State private var enforcementMode: EnforcementMode = .hard
    @State private var scheduledSlots: Data = ScheduleService.emptyGrid()
    @State private var localFolderPath: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                ProjectIconView(
                    iconType: iconType,
                    colorHex: colorHex,
                    emoji: iconEmoji,
                    logoData: logoData,
                    size: 14
                )
                Text("New Project")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Project Name
                    EditorSection("Project Name") {
                        TextField("Project name", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .font(.title3)
                    }

                    // Appearance (3-box selector)
                    EditorSection("Appearance", help: "Choose how this project appears in the menu bar and throughout the app.") {
                        IconTypeSelectorSection(
                            iconType: $iconType,
                            colorHex: $colorHex,
                            iconEmoji: $iconEmoji,
                            logoData: $logoData
                        )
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
                                }
                            }
                            Spacer()
                            Text("\(goalHours)h \(goalMinutes)m / week")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Toggle("Allow work beyond weekly goal", isOn: $allowOverGoal)
                            .help("When enabled, this project can still appear in suggestions after reaching its weekly goal.")
                    }

                    // Preferred Block Duration
                    EditorSection("Block Duration", help: "Default length of focus blocks. Blocks auto-shrink when remaining time is less than preferred.") {
                        BlockStepper(label: "Preferred", value: $preferredBlock, range: 5...240, step: 5)
                    }

                    // Schedule
                    EditorSection("Schedule", help: "Set when you're available to work on this project. Click to toggle, drag to fill a range.") {
                        ScheduleGridView(
                            slots: $scheduledSlots,
                            projectColorHex: colorHex
                        )

                        Picker("Enforcement", selection: $enforcementMode) {
                            ForEach(EnforcementMode.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // Local Folder
                    EditorSection("Local Folder", help: "Link a filesystem folder to this project.") {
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
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }

            Divider()

            // Footer buttons
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create Project") {
                    save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 520, height: 700)
        .onAppear {
            initDefaults()
        }
    }

    // MARK: - Defaults

    private func initDefaults() {
        // Auto-pick a distant color from existing projects
        let existingColors = viewModel.projects.map(\.colorHex)
        colorHex = Color.randomDistantHex(excluding: existingColors)

        // Auto-pick a random unused emoji
        let usedEmojis = viewModel.projects.map(\.iconEmoji)
        iconEmoji = ProjectEmoji.randomUnused(excluding: usedEmojis)

        // Default schedule: 9-5 Mon-Fri (slots 18..<34 for days 0...4)
        var grid = ScheduleService.emptyGrid()
        ScheduleService.ensureSize(&grid)
        for day in 0...4 {
            for slot in 18..<34 {
                ScheduleService.setBit(in: &grid, day: day, slot: slot, value: true)
            }
        }
        scheduledSlots = grid
    }

    // MARK: - Save

    private func save() {
        let totalMinutes = goalHours * 60 + goalMinutes
        viewModel.addProject(
            name: name,
            colorHex: colorHex,
            iconType: iconType,
            iconEmoji: iconEmoji,
            logoData: logoData,
            weeklyGoalMinutes: totalMinutes,
            preferredBlock: preferredBlock,
            scheduledSlots: scheduledSlots,
            enforcementMode: enforcementMode,
            localFolderPath: localFolderPath
        )
    }

    // MARK: - Folder Picker

    private func chooseProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder for this project"
        if panel.runModal() == .OK, let url = panel.url {
            localFolderPath = url.path
        }
    }
}
