import SwiftUI
import SwiftData

struct WebTasksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WebTask.createdAt, order: .reverse) private var tasks: [WebTask]

    let automationService: BrowserAutomationService?

    @State private var showAddSheet = false
    @State private var isRunning: Set<UUID> = []
    @State private var showNoServiceAlert = false
    @State private var taskToDelete: WebTask?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Web Tasks")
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
                    "No Web Tasks",
                    systemImage: "globe",
                    description: Text("Create automated browser tasks to download reports, check websites, and more.")
                )
            } else {
                List(tasks) { task in
                    WebTaskRow(
                        task: task,
                        isRunning: isRunning.contains(task.id),
                        onRun: { runTask(task) },
                        onDelete: { taskToDelete = task }
                    )
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            WebTaskEditView(modelContext: modelContext)
        }
        .alert("Browser Automation Unavailable", isPresented: $showNoServiceAlert) {
            Button("OK") {}
        } message: {
            Text("The browser automation service is not configured. Check that Node.js and Playwright are installed.")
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

    private func runTask(_ task: WebTask) {
        guard let service = automationService else {
            showNoServiceAlert = true
            return
        }

        // Capture values from SwiftData model on MainActor before crossing actor boundary
        let taskID = task.id
        let taskName = task.name
        let taskURL = task.url
        let taskSteps = task.steps
        let taskCredentialService = task.credentialService
        let taskDownloadPath = task.downloadPath
        let taskMaxRetries = task.maxRetries
        let taskScreenshotOnFailure = task.screenshotOnFailure

        isRunning.insert(taskID)

        Task {
            // Build a sendable snapshot for the background work
            let snapshot = WebTask()
            snapshot.name = taskName
            snapshot.url = taskURL
            snapshot.steps = taskSteps
            snapshot.credentialService = taskCredentialService
            snapshot.downloadPath = taskDownloadPath
            snapshot.maxRetries = taskMaxRetries
            snapshot.screenshotOnFailure = taskScreenshotOnFailure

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

struct WebTaskRow: View {
    let task: WebTask
    let isRunning: Bool
    let onRun: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(task.name)
                        .fontWeight(.medium)
                    if !task.cronExpression.isEmpty {
                        Text(task.cronExpression)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary)
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Text(task.url)
                        .font(.caption)
                        .foregroundStyle(.secondary)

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
        case .needsAuth:
            Label("Auth Required", systemImage: "key.fill")
                .font(.caption)
                .foregroundStyle(.orange)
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

struct WebTaskEditView: View {
    let modelContext: ModelContext

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var credentialService = ""
    @State private var cronExpression = ""
    @State private var downloadPath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Web Task")
                .font(.headline)

            TextField("Task Name", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("Start URL", text: $url)
                .textFieldStyle(.roundedBorder)

            TextField("Credential Service (e.g., ups.com)", text: $credentialService)
                .textFieldStyle(.roundedBorder)

            TextField("Schedule (cron, e.g., 0 6 * * 1-5)", text: $cronExpression)
                .textFieldStyle(.roundedBorder)

            TextField("Download Path", text: $downloadPath)
                .textFieldStyle(.roundedBorder)

            Text("Steps will be configured after creation. Describe the workflow in natural language and GUS will generate steps.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Create") {
                    let task = WebTask()
                    task.name = name
                    task.url = url
                    task.credentialService = credentialService
                    task.cronExpression = cronExpression
                    task.downloadPath = downloadPath
                    modelContext.insert(task)
                    try? modelContext.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.isEmpty || url.isEmpty)
            }
        }
        .padding()
        .frame(width: 450)
    }
}
