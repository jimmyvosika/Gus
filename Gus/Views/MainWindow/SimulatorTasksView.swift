import SwiftUI
import SwiftData

struct SimulatorTasksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SimulatorTask.createdAt, order: .reverse) private var tasks: [SimulatorTask]

    let automationService: SimulatorAutomationService?

    @State private var showAddSheet = false
    @State private var isRunning: Set<UUID> = []
    @State private var showNoServiceAlert = false
    @State private var taskToDelete: SimulatorTask?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Simulator Tasks")
                    .font(.title2.bold())
                Spacer()
                Button {
                    showAddSheet = true
                } label: {
                    Label("New Task", systemImage: "plus")
                }
            }
            .padding()

            Divider()

            if tasks.isEmpty {
                ContentUnavailableView(
                    "No Simulator Tasks",
                    systemImage: "iphone",
                    description: Text("Create automated iOS Simulator tasks to test apps, take screenshots, and verify UI flows.")
                )
            } else {
                List(tasks) { task in
                    SimulatorTaskRow(
                        task: task,
                        isRunning: isRunning.contains(task.id),
                        onRun: { runTask(task) },
                        onDelete: { taskToDelete = task }
                    )
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            SimulatorTaskEditView(modelContext: modelContext)
        }
        .alert("Simulator Automation Unavailable", isPresented: $showNoServiceAlert) {
            Button("OK") {}
        } message: {
            Text("The simulator automation service is not configured. Check that Xcode, Node.js, and Appium are installed.")
        }
        .alert("Delete Task?", isPresented: .init(
            get: { taskToDelete != nil },
            set: { if !$0 { taskToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { taskToDelete = nil }
            Button("Delete", role: .destructive) {
                if let task = taskToDelete {
                    modelContext.delete(task)
                    try? modelContext.save()
                    taskToDelete = nil
                }
            }
        } message: {
            if let task = taskToDelete {
                Text("Are you sure you want to delete \"\(task.name)\"? This cannot be undone.")
            }
        }
    }

    private func runTask(_ task: SimulatorTask) {
        guard let service = automationService else {
            showNoServiceAlert = true
            return
        }

        // Capture values from SwiftData model on MainActor before crossing actor boundary
        let taskID = task.id
        let taskName = task.name
        let taskBundleId = task.bundleId
        let taskSimulatorDeviceName = task.simulatorDeviceName
        let taskSimulatorUDID = task.simulatorUDID
        let taskStepsData = task.stepsData
        let taskCredentialService = task.credentialService
        let taskScreenshotOnFailure = task.screenshotOnFailure
        let taskMaxRetries = task.maxRetries

        isRunning.insert(taskID)

        Task {
            // Build a sendable snapshot for the background work
            let snapshot = SimulatorTask()
            snapshot.name = taskName
            snapshot.bundleId = taskBundleId
            snapshot.simulatorDeviceName = taskSimulatorDeviceName
            snapshot.simulatorUDID = taskSimulatorUDID
            snapshot.stepsData = taskStepsData
            snapshot.credentialService = taskCredentialService
            snapshot.screenshotOnFailure = taskScreenshotOnFailure
            snapshot.maxRetries = taskMaxRetries

            let result = await service.execute(task: snapshot)

            await MainActor.run {
                task.lastRunAt = Date()
                task.lastRunStatus = result.success ? .success : .failed
                task.lastErrorMessage = result.errorMessage ?? ""
                try? modelContext.save()
                isRunning.remove(taskID)
            }
        }
    }
}

// MARK: - Row View

struct SimulatorTaskRow: View {
    let task: SimulatorTask
    let isRunning: Bool
    let onRun: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.name)
                    .fontWeight(.medium)

                HStack(spacing: 8) {
                    Text(task.bundleId)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !task.simulatorDeviceName.isEmpty {
                        Text(task.simulatorDeviceName)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }

                    if let lastRun = task.lastRunAt {
                        Text("Last: \(lastRun, style: .relative) ago")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }

                    statusBadge
                }
            }

            Spacer()

            if isRunning {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Run Now", action: onRun)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch task.lastRunStatus {
        case .success:
            Label("OK", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed:
            Label("Failed", systemImage: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        case .running:
            Label("Running", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(.blue)
        case .pending:
            EmptyView()
        }
    }
}

// MARK: - Edit/Create View

struct SimulatorTaskEditView: View {
    let modelContext: ModelContext

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var bundleId = ""
    @State private var credentialService = ""
    @State private var screenshotOnFailure = true
    @State private var devices: [SimulatorDevice] = []
    @State private var selectedDeviceUDID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Simulator Task")
                .font(.headline)

            TextField("Task Name", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("Bundle ID (e.g., com.example.MyApp)", text: $bundleId)
                .textFieldStyle(.roundedBorder)

            Picker("Simulator Device", selection: $selectedDeviceUDID) {
                ForEach(devices) { device in
                    Text("\(device.name) (\(device.runtime.replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")))")
                        .tag(device.udid)
                }
            }

            TextField("Credential Service (optional)", text: $credentialService)
                .textFieldStyle(.roundedBorder)

            Toggle("Screenshot on Failure", isOn: $screenshotOnFailure)

            Text("Steps will be configured after creation. Describe the workflow in natural language and GUS will generate steps.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Create") {
                    let selectedDevice = devices.first(where: { $0.udid == selectedDeviceUDID })
                    let task = SimulatorTask()
                    task.name = name
                    task.bundleId = bundleId
                    task.simulatorDeviceName = selectedDevice?.name ?? ""
                    task.simulatorUDID = selectedDeviceUDID
                    task.credentialService = credentialService
                    task.screenshotOnFailure = screenshotOnFailure
                    modelContext.insert(task)
                    try? modelContext.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.isEmpty || bundleId.isEmpty || selectedDeviceUDID.isEmpty)
            }
        }
        .padding()
        .frame(width: 450)
        .task {
            let manager = SimulatorManager()
            devices = await manager.listDevices()
            if let first = devices.first {
                selectedDeviceUDID = first.udid
            }
        }
    }
}
