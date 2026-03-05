import SwiftUI

struct ProjectEditorView: View {
    @Bindable var viewModel: ProjectsViewModel
    let project: Project?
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
    @State private var isActive: Bool = true

    var body: some View {
        Form {
            Section("Project") {
                TextField("Name", text: $name)
                TextField("Color (hex)", text: $colorHex)
                HStack {
                    Circle().fill(Color(hex: colorHex)).frame(width: 20, height: 20)
                    Text("Preview")
                }
            }

            Section("Weekly Goal") {
                Stepper("Hours: \(goalHours)", value: $goalHours, in: 0...80)
                Stepper("Minutes: \(goalMinutes)", value: $goalMinutes, in: 0...55, step: 5)
                Toggle("Allow over goal", isOn: $allowOverGoal)
            }

            Section("Schedule") {
                dayToggles
                bucketToggles
                preferBucketToggles
                Picker("Enforcement", selection: $enforcementMode) {
                    ForEach(EnforcementMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

            Section("Block Size (minutes)") {
                Stepper("Min: \(minBlock)", value: $minBlock, in: 5...120, step: 5)
                Stepper("Preferred: \(preferredBlock)", value: $preferredBlock, in: 5...240, step: 5)
                Stepper("Max: \(maxBlock)", value: $maxBlock, in: 15...480, step: 15)
            }

            Section {
                Toggle("Active", isOn: $isActive)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button(project == nil ? "Create" : "Save") {
                    save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.isEmpty)
            }
        }
        .padding()
        .frame(width: 400, height: 600)
        .onAppear { loadProject() }
    }

    private var dayToggles: some View {
        HStack {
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

    private var bucketToggles: some View {
        HStack {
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

    private var preferBucketToggles: some View {
        HStack {
            Text("Prefer:")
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

    private func loadProject() {
        guard let p = project else { return }
        name = p.name
        colorHex = p.colorHex
        goalHours = p.weeklyGoalMinutes / 60
        goalMinutes = p.weeklyGoalMinutes % 60
        minBlock = p.minBlockMinutes
        preferredBlock = p.preferredBlockMinutes
        maxBlock = p.maxBlockMinutes
        allowOverGoal = p.allowOverGoal
        isActive = p.isActive
        if let rules = p.rules {
            dayMask = rules.dayMask
            bucketMask = rules.bucketMask
            preferBucketMask = rules.preferBucketMask
            enforcementMode = rules.enforcementMode
        }
    }

    private func save() {
        let totalMinutes = goalHours * 60 + goalMinutes

        if let p = project {
            p.name = name
            p.colorHex = colorHex
            p.weeklyGoalMinutes = totalMinutes
            p.minBlockMinutes = minBlock
            p.preferredBlockMinutes = preferredBlock
            p.maxBlockMinutes = maxBlock
            p.allowOverGoal = allowOverGoal
            p.isActive = isActive
            p.updatedAt = Date()
            if let rules = p.rules {
                rules.dayMask = dayMask
                rules.bucketMask = bucketMask
                rules.preferBucketMask = preferBucketMask
                rules.enforcementMode = enforcementMode
            }
            viewModel.saveChanges()
        } else {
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
                maxBlock: maxBlock
            )
        }
    }
}
