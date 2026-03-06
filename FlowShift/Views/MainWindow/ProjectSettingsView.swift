import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

struct ProjectSettingsView: View {
    let project: Project
    let modelContext: ModelContext

    @State private var name: String = ""
    @State private var colorHex: String = ProjectColor.blue
    @State private var goalHours: Int = 1
    @State private var goalMinutes: Int = 0
    @State private var dayMask: Int = Weekday.allDays
    @State private var bucketMask: Int = TimeBucket.allMask
    @State private var preferBucketMask: Int = 0
    @State private var enforcementMode: EnforcementMode = .hard
    @State private var allowedSlots: Data = ScheduleService.emptyGrid()
    @State private var preferredSlots: Data = ScheduleService.emptyGrid()
    @State private var minBlock: Int = 30
    @State private var preferredBlock: Int = 60
    @State private var maxBlock: Int = 120
    @State private var allowOverGoal: Bool = true
    @State private var isActive: Bool = true
    @State private var logoData: Data? = nil
    @State private var iconType: String = "circle"
    @State private var iconEmoji: String = ""
    @State private var hasChanges: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Logo
                EditorSection("Logo") {
                    LogoPickerSection(logoData: $logoData, colorHex: colorHex)
                        .onChange(of: logoData) { _, _ in hasChanges = true }
                }

                // Menu Bar Icon
                EditorSection("Menu Bar Icon", help: "Choose what represents this project in the menu bar and throughout the app.") {
                    Picker("Icon Type", selection: $iconType) {
                        Text("Circle").tag("circle")
                        Text("Emoji").tag("emoji")
                        Text("Logo").tag("logo")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: iconType) { _, _ in hasChanges = true }

                    HStack(spacing: 16) {
                        // Preview
                        ProjectIconView(
                            iconType: iconType,
                            colorHex: colorHex,
                            emoji: iconEmoji,
                            logoData: logoData,
                            size: 32
                        )
                        .frame(width: 40, height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.primary.opacity(0.05))
                        )

                        if iconType == "emoji" {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Emoji character")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("e.g. 🎨", text: $iconEmoji)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 60)
                                    .onChange(of: iconEmoji) { _, newValue in
                                        // Keep only the first emoji character
                                        if newValue.count > 1 {
                                            iconEmoji = String(newValue.prefix(1))
                                        }
                                        hasChanges = true
                                    }
                            }
                        } else if iconType == "logo" {
                            if logoData == nil {
                                Text("Upload a logo above to use it as your icon.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Using uploaded logo")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Uses the project color")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                }

                // Name & Color
                EditorSection("Project") {
                    TextField("Project name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .onChange(of: name) { _, _ in hasChanges = true }

                    ColorPickerSection(colorHex: $colorHex)
                        .onChange(of: colorHex) { _, _ in hasChanges = true }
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

                // Schedule
                EditorSection("Schedule", help: "Click a cell to cycle: blocked → allowed → preferred. Drag to paint multiple slots. Preferred slots get a scoring boost when the planner suggests blocks.") {
                    ScheduleGridView(
                        allowedSlots: Binding(
                            get: { allowedSlots },
                            set: { allowedSlots = $0; hasChanges = true }
                        ),
                        preferredSlots: Binding(
                            get: { preferredSlots },
                            set: { preferredSlots = $0; hasChanges = true }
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

                // Block Size
                EditorSection("Block Duration", help: "Min: shortest block FlowShift will suggest. Preferred: default block length. Max: longest single block. Blocks auto-shrink when remaining time is less than preferred.") {
                    HStack(spacing: 24) {
                        BlockStepper(label: "Min", value: $minBlock, range: 5...120, step: 5)
                            .onChange(of: minBlock) { _, _ in hasChanges = true }
                        BlockStepper(label: "Preferred", value: $preferredBlock, range: 5...240, step: 5)
                            .onChange(of: preferredBlock) { _, _ in hasChanges = true }
                        BlockStepper(label: "Max", value: $maxBlock, range: 15...480, step: 15)
                            .onChange(of: maxBlock) { _, _ in hasChanges = true }
                    }
                }

                // Active toggle
                EditorSection("Status", help: "Inactive projects won't appear in suggestions or the queue.") {
                    Toggle("Project is active", isOn: $isActive)
                        .onChange(of: isActive) { _, _ in hasChanges = true }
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
    }

    // MARK: - Load / Save

    private func loadProject() {
        name = project.name
        colorHex = project.colorHex
        goalHours = project.weeklyGoalMinutes / 60
        goalMinutes = project.weeklyGoalMinutes % 60
        minBlock = project.minBlockMinutes
        preferredBlock = project.preferredBlockMinutes
        maxBlock = project.maxBlockMinutes
        allowOverGoal = project.allowOverGoal
        isActive = project.isActive
        logoData = project.logoData
        iconType = project.iconType
        iconEmoji = project.iconEmoji
        if let rules = project.rules {
            dayMask = rules.dayMask
            bucketMask = rules.bucketMask
            preferBucketMask = rules.preferBucketMask
            enforcementMode = rules.enforcementMode

            // Load slot grids (auto-migrate from buckets if empty)
            if rules.allowedSlots.isEmpty {
                let migrated = ScheduleService.convertFromBuckets(
                    dayMask: rules.dayMask,
                    bucketMask: rules.bucketMask,
                    preferBucketMask: rules.preferBucketMask
                )
                allowedSlots = migrated.allowed
                preferredSlots = migrated.preferred
            } else {
                allowedSlots = rules.allowedSlots
                preferredSlots = rules.preferredSlots
            }
        }
        hasChanges = false
    }

    private func save() {
        let totalMinutes = goalHours * 60 + goalMinutes
        project.name = name
        project.colorHex = colorHex
        project.weeklyGoalMinutes = totalMinutes
        project.minBlockMinutes = minBlock
        project.preferredBlockMinutes = preferredBlock
        project.maxBlockMinutes = maxBlock
        project.allowOverGoal = allowOverGoal
        project.isActive = isActive
        project.logoData = logoData
        project.iconType = iconType
        project.iconEmoji = iconEmoji
        project.updatedAt = Date()
        if let rules = project.rules {
            rules.dayMask = dayMask
            rules.bucketMask = bucketMask
            rules.preferBucketMask = preferBucketMask
            rules.enforcementMode = enforcementMode
            rules.allowedSlots = allowedSlots
            rules.preferredSlots = preferredSlots
        }
        try? modelContext.save()
        hasChanges = false
    }
}
