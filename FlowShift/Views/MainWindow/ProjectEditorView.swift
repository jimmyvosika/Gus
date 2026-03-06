import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ProjectEditorView: View {
    @Bindable var viewModel: ProjectsViewModel
    @Environment(\.dismiss) var dismiss

    @State private var name: String = ""
    @State private var colorHex: String = ProjectColor.blue
    @State private var goalHours: Int = 1
    @State private var goalMinutes: Int = 0
    @State private var dayMask: Int = Weekday.allDays
    @State private var bucketMask: Int = TimeBucket.allMask
    @State private var preferBucketMask: Int = 0
    @State private var enforcementMode: EnforcementMode = .hard
    @State private var minBlock: Int = 30
    @State private var preferredBlock: Int = 60
    @State private var maxBlock: Int = 120
    @State private var allowOverGoal: Bool = true
    @State private var logoData: Data? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Circle()
                    .fill(Color(hex: colorHex))
                    .frame(width: 14, height: 14)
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
                    // Logo
                    EditorSection("Logo") {
                        LogoPickerSection(logoData: $logoData, colorHex: colorHex)
                    }

                    // Name & Color
                    EditorSection("Project") {
                        TextField("Project name", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .font(.title3)

                        ColorPickerSection(colorHex: $colorHex)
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

                    // Schedule
                    EditorSection("Schedule", help: "Allowed Days: which days this project can be scheduled. Time Slots: Daytime (9am-5pm), Evening (5pm-9am), Weekend. Preferred slots get a scoring boost. Hard enforcement blocks work outside allowed slots; Soft just deprioritizes it.") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Allowed Days")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                ForEach(Weekday.allCases, id: \.rawValue) { day in
                                    Toggle(day.label, isOn: Binding(
                                        get: { day.isIn(mask: dayMask) },
                                        set: { on in
                                            if on { dayMask |= day.rawValue }
                                            else { dayMask &= ~day.rawValue }
                                        }
                                    ))
                                    .toggleStyle(.button)
                                    .controlSize(.small)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Allowed Time Slots")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(TimeBucket.allCases, id: \.rawValue) { bucket in
                                    Toggle(bucket.label, isOn: Binding(
                                        get: { bucket.isIn(mask: bucketMask) },
                                        set: { on in
                                            if on { bucketMask |= bucket.rawValue }
                                            else { bucketMask &= ~bucket.rawValue }
                                        }
                                    ))
                                    .toggleStyle(.button)
                                    .controlSize(.small)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Preferred Time Slots")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(TimeBucket.allCases, id: \.rawValue) { bucket in
                                    Toggle(bucket.label, isOn: Binding(
                                        get: { bucket.isIn(mask: preferBucketMask) },
                                        set: { on in
                                            if on { preferBucketMask |= bucket.rawValue }
                                            else { preferBucketMask &= ~bucket.rawValue }
                                        }
                                    ))
                                    .toggleStyle(.button)
                                    .controlSize(.small)
                                }
                            }
                        }

                        Picker("Enforcement", selection: $enforcementMode) {
                            ForEach(EnforcementMode.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // Block Size
                    EditorSection("Block Duration", help: "Min: shortest block FlowShift will suggest. Preferred: default block length. Max: longest single block. Blocks auto-shrink when remaining time is less than preferred.") {
                        HStack(spacing: 24) {
                            BlockStepper(label: "Min", value: $minBlock, range: 5...120, step: 5)
                            BlockStepper(label: "Preferred", value: $preferredBlock, range: 5...240, step: 5)
                            BlockStepper(label: "Max", value: $maxBlock, range: 15...480, step: 15)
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
    }

    // MARK: - Save

    private func save() {
        let totalMinutes = goalHours * 60 + goalMinutes
        viewModel.addProject(
            name: name,
            colorHex: colorHex,
            weeklyGoalMinutes: totalMinutes,
            dayMask: dayMask,
            bucketMask: bucketMask,
            preferBucketMask: preferBucketMask,
            enforcementMode: enforcementMode,
            minBlock: minBlock,
            preferredBlock: preferredBlock,
            maxBlock: maxBlock,
            logoData: logoData
        )
    }
}
