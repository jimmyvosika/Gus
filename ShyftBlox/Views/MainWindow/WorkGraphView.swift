import SwiftUI
import SwiftData
import Combine

struct WorkGraphView: View {
    @Bindable var viewModel: WorkGraphViewModel
    @Environment(\.openSettings) private var openSettings
    @State private var editingEntry: TonightQueueEntry?
    @State private var expandedSessionIDs: Set<UUID> = []
    @State private var logSheetSession: WorkbenchSession?
    @State private var showClearQueueConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            // Status bar
            statusBar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Morning review (unreviewed overnight batch)
                    if let batch = viewModel.lastBatch {
                        morningReviewSection(batch)
                    }

                    // Tonight's Queue
                    tonightQueueSection

                    // Recent Jobs (completed overnight sessions)
                    if !viewModel.recentJobs.isEmpty {
                        recentJobsSection
                    }

                    // Processing banner
                    if viewModel.isProcessing {
                        processingBanner
                    }

                    // Work items grouped by project
                    ForEach(viewModel.availableProjects.filter { project in
                        viewModel.itemsByProject[project.id] != nil
                    }) { project in
                        if let items = viewModel.itemsByProject[project.id], !items.isEmpty {
                            projectSection(project: project, items: items)
                        }
                    }

                    // Unassigned items
                    if !viewModel.unassignedItems.isEmpty {
                        unassignedSection
                    }

                    // Empty state
                    if viewModel.workItems.isEmpty && !viewModel.isProcessing {
                        emptyState
                    }

                    // Meeting Transcripts
                    if !viewModel.transcripts.isEmpty {
                        transcriptsSection
                    }

                    // Settings link (replaces llmConfigSection and OvernightSettingsView)
                    HStack {
                        Spacer()
                        Button {
                            openSettings()
                        } label: {
                            Label("Configure AI & Overnight in Settings (⌘,)", systemImage: "gear")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                }
                .padding(16)
            }
        }
        .onAppear { viewModel.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .overnightBatchDidChange)) { _ in
            viewModel.refreshOvernightState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tonightQueueDidChange)) { _ in
            viewModel.refreshOvernightState()
        }
        .sheet(isPresented: $viewModel.showingImportSheet) {
            importSheet
        }
        .sheet(isPresented: $viewModel.showingReviewSheet) {
            reviewSheet
        }
        .sheet(item: $editingEntry) { entry in
            TonightQueueEditSheet(entry: entry) {
                viewModel.refreshOvernightState()
            }
        }
        .sheet(item: $logSheetSession) { session in
            if let wm = viewModel.workbenchManager {
                SessionLogView(
                    session: session,
                    workbenchManager: wm,
                    onSendInput: { _ in },
                    onStop: {
                        viewModel.stopSession(id: session.id)
                        logSheetSession = nil
                    }
                )
                .frame(minWidth: 600, minHeight: 400)
            }
        }
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            Label("\(viewModel.openItemCount) open", systemImage: "circle")
                .font(.caption)
                .foregroundStyle(.secondary)

            Label("\(viewModel.completedItemCount) done", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)

            Spacer()

            TextField("Search...", text: $viewModel.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 180)
                .onChange(of: viewModel.searchText) { _, _ in
                    viewModel.refresh()
                }

            Button {
                viewModel.showingImportSheet = true
            } label: {
                Label("Import", systemImage: "doc.badge.plus")
            }

            Button {
                viewModel.importFromFile()
            } label: {
                Label("File", systemImage: "folder")
            }
        }
    }

    // MARK: - Processing Banner

    private var processingBanner: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Extracting action items...")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") {
                viewModel.cancelProcessing()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Project Section

    private func projectSection(project: Project, items: [WorkItem]) -> some View {
        EditorSection("\(project.name) (\(items.count) items)") {
            ForEach(items) { item in
                workItemRow(item)
            }
        }
    }

    // MARK: - Unassigned Section

    private var unassignedSection: some View {
        EditorSection("Unassigned (\(viewModel.unassignedItems.count) items)") {
            ForEach(viewModel.unassignedItems) { item in
                workItemRow(item)
            }
        }
    }

    // MARK: - Work Item Row

    private func workItemRow(_ item: WorkItem) -> some View {
        HStack(spacing: 8) {
            // Status button (tap to cycle)
            Button {
                viewModel.cycleStatus(item)
            } label: {
                Image(systemName: item.status.icon)
                    .foregroundStyle(statusColor(item.status))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .strikethrough(item.status == .completed || item.status == .dismissed)

                if !item.body.isEmpty {
                    Text(item.body)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if !item.assignee.isEmpty {
                Text(item.assignee)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(Capsule())
            }

            if item.estimatedMinutes > 0 {
                Text("\(item.estimatedMinutes)m")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if item.isAutoExecute {
                Image(systemName: "bolt.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if item.hasLinkedTask {
                Image(systemName: "link")
                    .font(.caption2)
                    .foregroundStyle(.blue)
            }

            // Context menu
            Menu {
                if item.hasProject {
                    Button("Convert to Task") {
                        viewModel.convertToTask(item)
                    }
                }

                Menu("Reassign Project") {
                    Button("None (Unassigned)") {
                        viewModel.reassignProject(item, to: nil)
                    }
                    Divider()
                    ForEach(viewModel.availableProjects) { project in
                        Button(project.name) {
                            viewModel.reassignProject(item, to: project)
                        }
                    }
                }

                if !item.commandTemplate.isEmpty {
                    Menu("Run Tonight") {
                        Button {
                            viewModel.queueForTonight(item, executionType: .shell)
                        } label: {
                            Label("Shell Command", systemImage: "terminal")
                        }

                        Button {
                            viewModel.queueForTonight(item, executionType: .agent)
                        } label: {
                            Label("Claude Code Agent", systemImage: "sparkle")
                        }
                    }
                }

                Toggle("Auto-Execute", isOn: Binding(
                    get: { item.isAutoExecute },
                    set: { _ in viewModel.toggleAutoExecute(item) }
                ))

                Divider()

                Button("Dismiss") {
                    viewModel.updateStatus(item, to: .dismissed)
                }

                Button("Delete", role: .destructive) {
                    viewModel.deleteWorkItem(item)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
        .padding(.vertical, 4)
    }

    private func statusColor(_ status: WorkItemStatus) -> Color {
        switch status {
        case .open: Color.secondary
        case .inProgress: Color.blue
        case .completed: Color.green
        case .dismissed: Color.gray
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)

            Text("No Work Items")
                .font(.headline)

            Text("Import a meeting transcript to extract action items, or add items manually.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button("Import Transcript") {
                    viewModel.showingImportSheet = true
                }
                Button("Import File") {
                    viewModel.importFromFile()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Transcripts Section

    private var transcriptsSection: some View {
        EditorSection("Meeting Transcripts") {
            ForEach(viewModel.transcripts) { transcript in
                HStack(spacing: 8) {
                    Image(systemName: transcript.status.icon)
                        .foregroundStyle(transcriptStatusColor(transcript.status))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(transcript.title)
                            .font(.body)

                        HStack(spacing: 6) {
                            if transcript.extractedItemCount > 0 {
                                Text("\(transcript.extractedItemCount) items")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if transcript.processingDurationSeconds > 0 {
                                Text(String(format: "%.1fs", transcript.processingDurationSeconds))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if transcript.hasFailed {
                                Text(transcript.errorMessage)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                        }
                    }

                    Spacer()

                    Text(transcript.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Button(role: .destructive) {
                        viewModel.deleteTranscript(transcript)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red.opacity(0.7))
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func transcriptStatusColor(_ status: TranscriptStatus) -> Color {
        switch status {
        case .imported: Color.secondary
        case .processing: Color.orange
        case .completed: Color.green
        case .failed: Color.red
        }
    }

    // MARK: - Morning Review

    private func morningReviewSection(_ batch: OvernightBatch) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header row
            HStack {
                Image(systemName: "moon.fill")
                    .foregroundStyle(.orange)
                Text("Overnight Batch Review")
                    .font(.subheadline.weight(.semibold))

                Spacer()

                HStack(spacing: 12) {
                    Label("\(batch.completedItems) completed", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)

                    if batch.failedItems > 0 {
                        Label("\(batch.failedItems) failed", systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Text(batch.durationFormatted)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Mark Reviewed") {
                    viewModel.markBatchReviewed()
                }
                .font(.callout)
            }

            // Session-level details (tasks that ran)
            let sessions = viewModel.batchSessionDetails
            if !sessions.isEmpty {
                ForEach(sessions) { session in
                    batchSessionRow(session)
                }
            }

            // Queue entries that failed before a session was created
            let failedEntries = viewModel.failedQueueEntries
            if !failedEntries.isEmpty {
                ForEach(failedEntries) { entry in
                    failedQueueEntryRow(entry)
                }
            }

            // Fallback: show WorkItem-level data if nothing else to show
            if sessions.isEmpty && failedEntries.isEmpty {
                let items = viewModel.batchItems(for: batch)
                if !items.isEmpty {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.status == .completed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(item.status == .completed ? .green : .red)
                                .font(.caption)

                            Text(item.title)
                                .font(.callout)
                                .strikethrough(item.status == .completed)

                            Spacer()

                            if item.status != .completed {
                                Button("Retry") {
                                    viewModel.retryFailedItem(item)
                                }
                                .font(.caption)
                                .buttonStyle(.plain)
                                .foregroundStyle(.blue)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Batch Session Row

    private func batchSessionRow(_ session: BatchSessionSummary) -> some View {
        DisclosureGroup(
            isExpanded: Binding(
                get: { expandedSessionIDs.contains(session.id) },
                set: { isExpanded in
                    if isExpanded { expandedSessionIDs.insert(session.id) }
                    else { expandedSessionIDs.remove(session.id) }
                }
            )
        ) {
            sessionLogDetail(session)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: session.statusIcon)
                    .foregroundStyle(session.isFailed ? .red : (session.isActive ? .orange : .green))
                    .font(.caption)

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.label)
                        .font(.callout.weight(.medium))

                    HStack(spacing: 8) {
                        Text(session.duration)
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Text(session.outputSizeFormatted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Text(session.statusLabel)
                            .font(.caption2)
                            .foregroundStyle(session.isFailed ? .red : .secondary)
                    }

                    // Inline error context for failures — visible without expanding
                    if session.isFailed {
                        if session.outputBytes == 0 {
                            Text("Process failed to start — check Claude CLI installation or command syntax")
                                .font(.caption2)
                                .foregroundStyle(.red.opacity(0.8))
                                .textSelection(.enabled)
                        } else if !session.logTail.isEmpty {
                            // Show last meaningful line of log inline
                            let lastLine = session.logTail
                                .components(separatedBy: .newlines)
                                .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
                            if !lastLine.isEmpty {
                                Text(lastLine)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.red.opacity(0.8))
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }

                Spacer()
            }
        }
        .padding(.vertical, 2)
        .onAppear {
            // Auto-expand failed sessions so the user sees error details immediately
            if session.isFailed {
                expandedSessionIDs.insert(session.id)
            }
        }
    }

    // MARK: - Failed Queue Entry Row (no session was created)

    private func failedQueueEntryRow(_ entry: TonightQueueEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: entry.status == .skipped ? "forward.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.label)
                        .font(.callout.weight(.medium))

                    if !entry.failureReason.isEmpty {
                        Text(entry.failureReason)
                            .font(.caption2)
                            .foregroundStyle(.red.opacity(0.9))
                            .textSelection(.enabled)
                    } else {
                        Text(entry.status == .skipped ? "Skipped" : "Failed (no details)")
                            .font(.caption2)
                            .foregroundStyle(.red.opacity(0.9))
                            .textSelection(.enabled)
                    }
                }

                Spacer()

                Text(entry.executionType == .agent ? "Claude Code" : "Shell")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Session Log Detail

    private func sessionLogDetail(_ session: BatchSessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Command that was executed
            HStack(spacing: 4) {
                Text("Command:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(session.command)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            // Log tail
            if !session.logTail.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(session.isFailed ? "Error Context (last ~30 lines):" : "Output Summary (last ~10 lines):")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(session.isFailed ? .red : .secondary)

                        Spacer()

                        Button {
                            showFullLog(sessionID: session.id)
                        } label: {
                            Label("Full Log", systemImage: "doc.text.magnifyingglass")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.blue)
                    }

                    ScrollView(.vertical) {
                        Text(session.logTail)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(session.isFailed ? .red.opacity(0.9) : .primary.opacity(0.8))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: session.isFailed ? 200 : 120)
                    .padding(8)
                    .background(Color(.textBackgroundColor).opacity(0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(session.isFailed ? Color.red.opacity(0.3) : Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No output captured — the process may have failed to start.")
                        .font(.caption2)
                        .foregroundStyle(session.isFailed ? .red : .secondary)
                        .italic()
                        .textSelection(.enabled)

                    if session.isFailed {
                        Text("Full command: \(session.command)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(.leading, 24)
        .padding(.vertical, 4)
    }

    /// Open full log in a panel/popover via TextEdit or a sheet.
    private func showFullLog(sessionID: UUID) {
        let log = viewModel.readFullLog(sessionID: sessionID)
        guard !log.isEmpty else { return }

        // Write to a temp file and open in TextEdit
        let tmpDir = FileManager.default.temporaryDirectory
        let tmpFile = tmpDir.appendingPathComponent("shyftblox-session-\(sessionID.uuidString.prefix(8)).log")
        try? log.write(to: tmpFile, atomically: true, encoding: .utf8)
        NSWorkspace.shared.open(tmpFile)
    }

    // MARK: - Recent Jobs Section

    private var recentJobsSection: some View {
        EditorSection("Recent Jobs") {
            ForEach(viewModel.recentJobs) { job in
                recentJobRow(job)
            }
        }
    }

    private func recentJobRow(_ job: RecentJobSummary) -> some View {
        HStack(spacing: 8) {
            Image(systemName: job.statusIcon)
                .foregroundStyle(job.isFailed ? .red : .green)
                .font(.caption)

            VStack(alignment: .leading, spacing: 2) {
                Text(job.label)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(job.duration)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Text(job.outputSizeFormatted)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Text(job.statusLabel)
                        .font(.caption2)
                        .foregroundStyle(job.isFailed ? .red : .secondary)

                    if job.artifactCount > 0 {
                        Label("\(job.artifactCount)", systemImage: "doc.fill")
                            .font(.caption2)
                            .foregroundStyle(.blue)
                    }
                }

                if !job.notes.isEmpty {
                    Text(job.notes)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .italic()
                }
            }

            Spacer()

            Text(job.createdAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)

            if !job.workingDirectory.isEmpty,
               FileManager.default.fileExists(atPath: job.workingDirectory) {
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: job.workingDirectory, isDirectory: true))
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
                .help("Open in Finder")
            }

            Button {
                if let session = viewModel.session(for: job.id) {
                    logSheetSession = session
                }
            } label: {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
            .help("View Log")
        }
        .padding(.vertical, 2)
    }

    // MARK: - Tonight's Queue Section

    private var tonightQueueSection: some View {
        let entries = viewModel.tonightQueue
        return Group {
            if !entries.isEmpty || viewModel.overnightScheduler != nil {
                EditorSection("Tonight's Queue") {
                    if entries.isEmpty {
                        HStack {
                            Image(systemName: "moon.stars")
                                .foregroundStyle(.secondary)
                            Text("Queue tasks by right-clicking work items or projects")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(entries) { entry in
                            tonightQueueRow(entry)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if entry.isQueued {
                                        editingEntry = entry
                                    }
                                }
                        }

                        // Footer: estimated time + clear
                        HStack {
                            let estimate = viewModel.tonightQueueEstimate
                            if estimate > 0 {
                                Label("~\(estimate) min estimated", systemImage: "clock")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text("\(viewModel.tonightQueueCount) queued")
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            Spacer()

                            Button("Clear Queue") {
                                showClearQueueConfirmation = true
                            }
                            .font(.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(.red.opacity(0.8))
                            .confirmationDialog("Clear Tonight's Queue?", isPresented: $showClearQueueConfirmation) {
                                Button("Clear Finished Only") {
                                    viewModel.clearFinishedQueueEntries()
                                }
                                Button("Stop All & Clear", role: .destructive) {
                                    viewModel.stopAndClearAllQueueEntries()
                                }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Choose how to clear the queue.")
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    private func tonightQueueRow(_ entry: TonightQueueEntry) -> some View {
        HStack(spacing: 8) {
            if entry.executionType == .agent && entry.provider != .claudeCode {
                Image(systemName: entry.provider.icon)
                    .foregroundStyle(.blue)
                    .font(.caption)
                    .help(entry.provider.label)
            } else {
                Image(systemName: entry.executionType.icon)
                    .foregroundStyle(entry.executionType == .agent ? .purple : .orange)
                    .font(.caption)
            }

            Image(systemName: entry.status.icon)
                .foregroundStyle(queueStatusColor(entry.status))
                .font(.caption2)

            Text(entry.label)
                .font(.callout)
                .lineLimit(1)

            if entry.outputFormat != .markdown {
                Image(systemName: entry.outputFormat.icon)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help(entry.outputFormat.label)
            }

            Spacer()

            if entry.estimatedMinutes > 0 {
                Text("\(entry.estimatedMinutes)m")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(entry.status.label)
                .font(.caption2)
                .foregroundStyle(entry.status == .failed ? .red : .secondary)

            // Folder button — open working directory
            if !entry.workingDirectory.isEmpty,
               FileManager.default.fileExists(atPath: entry.workingDirectory) {
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: entry.workingDirectory, isDirectory: true))
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
                .help("Open Folder")
            }

            if entry.isQueued {
                // Play button — run this entry immediately
                Button {
                    viewModel.runSingleEntry(id: entry.id)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
                .help("Run Now")

                // Remove button
                Button {
                    viewModel.removeFromTonightQueue(id: entry.id)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.7))
                }
                .buttonStyle(.plain)
            } else if entry.status == .running {
                // Stop button — stop this running entry
                Button {
                    viewModel.stopEntry(id: entry.id)
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Stop")
            } else if entry.status == .failed {
                // Retry button — reset to queued
                Button {
                    viewModel.retryEntry(id: entry.id)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .help("Retry")

                // Remove button
                Button {
                    viewModel.removeFromTonightQueue(id: entry.id)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    private func queueStatusColor(_ status: TonightQueueStatus) -> Color {
        switch status {
        case .queued: Color.secondary
        case .running: Color.orange
        case .completed: Color.green
        case .failed: Color.red
        case .skipped: Color.gray
        }
    }

    // MARK: - Review Sheet

    private var reviewSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Text("Review Extracted Items")
                    .font(.headline)

                Spacer()

                if let result = viewModel.pendingExtractionResult {
                    Text("\(viewModel.reviewSelectedIndices.count)/\(result.items.count) selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // LLM summary
            if let result = viewModel.pendingExtractionResult, !result.summary.isEmpty {
                Text(result.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            // Select All checkbox
            if let result = viewModel.pendingExtractionResult {
                let allSelected = viewModel.reviewSelectedIndices.count == result.items.count
                Toggle(isOn: Binding(
                    get: { allSelected },
                    set: { viewModel.selectAllReviewItems($0) }
                )) {
                    Text("Select All")
                        .font(.subheadline.weight(.medium))
                }
                .toggleStyle(.checkbox)
            }

            // Scrollable item list
            ScrollView {
                VStack(spacing: 6) {
                    if let result = viewModel.pendingExtractionResult {
                        ForEach(Array(result.items.enumerated()), id: \.offset) { index, item in
                            reviewItemRow(index: index, item: item)
                        }
                    }
                }
            }

            Divider()

            // Action buttons
            HStack {
                Spacer()

                Button("Cancel") {
                    viewModel.dismissReview()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save Selected") {
                    viewModel.confirmReview()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(viewModel.reviewSelectedIndices.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 600)
        .frame(minHeight: 500, maxHeight: 700)
    }

    private func reviewItemRow(index: Int, item: ExtractedItem) -> some View {
        let isSelected = viewModel.reviewSelectedIndices.contains(index)

        return HStack(spacing: 8) {
            // Checkbox
            Toggle(isOn: Binding(
                get: { isSelected },
                set: { _ in viewModel.toggleReviewItem(at: index) }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(.medium))

                if !item.body.isEmpty {
                    Text(item.body)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            // Project label
            if !item.suggestedProject.isEmpty {
                Text(item.suggestedProject)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(Capsule())
            }

            // Assignee badge
            if !item.assignee.isEmpty {
                Text(item.assignee)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.blue.opacity(0.1))
                    .clipShape(Capsule())
            }

            // Estimated minutes
            if item.estimatedMinutes > 0 {
                Text("\(item.estimatedMinutes)m")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // Confidence badge
            confidenceBadge(item.confidence)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(isSelected ? Color.clear : Color.secondary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .opacity(isSelected ? 1.0 : 0.4)
    }

    private func confidenceBadge(_ confidence: Double) -> some View {
        let color: Color = confidence > 0.8 ? .green : confidence >= 0.5 ? .yellow : .red
        return Text("\(Int(confidence * 100))%")
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    // MARK: - Import Sheet

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import Transcript")
                .font(.headline)

            TextField("Title", text: $viewModel.importTitle)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $viewModel.importText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 200)
                .border(Color.secondary.opacity(0.3))

            HStack(spacing: 12) {
                Picker("Provider:", selection: $viewModel.importProvider) {
                    ForEach(LLMProvider.allCases, id: \.self) { provider in
                        Text(provider.label).tag(provider)
                    }
                }
                .frame(maxWidth: 220)

                TextField("Model override (optional)", text: $viewModel.importModel)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    viewModel.showingImportSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Import & Extract") {
                    Task { @MainActor in await viewModel.startIngestion() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(viewModel.importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500, height: 450)
    }
}

// MARK: - Tonight Queue Edit Sheet

struct TonightQueueEditSheet: View {
    let entry: TonightQueueEntry
    var onSave: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var label: String = ""
    @State private var command: String = ""
    @State private var notes: String = ""
    @State private var executionType: TonightExecutionType = .shell
    @State private var outputFormat: OutputFormat = .markdown
    @State private var provider: LLMProvider = .claudeCode
    @State private var workingDirectory: String = ""
    @State private var estimatedMinutes: Int = 5

    /// Providers available for selection (Claude Code + any with API keys configured)
    private var availableProviders: [LLMProvider] {
        LLMProvider.overnightProviders.filter { p in
            if p == .claudeCode { return true }
            guard let key = p.apiKeychainKey else { return false }
            return KeychainHelper.load(key: key) != nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Queue Entry")
                .font(.headline)

            Form {
                TextField("Label:", text: $label)
                    .textFieldStyle(.roundedBorder)

                Picker("Type:", selection: $executionType) {
                    ForEach(TonightExecutionType.allCases, id: \.self) { type in
                        Label(type.label, systemImage: type.icon).tag(type)
                    }
                }
                .pickerStyle(.segmented)

                if executionType == .agent {
                    Picker("AI Provider:", selection: $provider) {
                        ForEach(availableProviders, id: \.self) { p in
                            Label(p.label, systemImage: p.icon).tag(p)
                        }
                    }
                }

                Picker("Output Format:", selection: $outputFormat) {
                    ForEach(OutputFormat.allCases, id: \.self) { format in
                        Label(format.label, systemImage: format.icon).tag(format)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    Text(executionType == .agent ? "Prompt:" : "Command:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $command)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 80)
                        .border(Color.secondary.opacity(0.3))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Notes (context for the agent — output location, format, length, etc.):")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $notes)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 60)
                        .border(Color.secondary.opacity(0.3))
                }

                TextField("Working Directory:", text: $workingDirectory)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Text("Estimated:")
                    TextField("min", value: $estimatedMinutes, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 60)
                    Text("minutes")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    entry.label = label
                    entry.command = command
                    entry.notes = notes
                    entry.executionType = executionType
                    entry.outputFormat = outputFormat
                    entry.provider = provider
                    entry.workingDirectory = workingDirectory
                    entry.estimatedMinutes = estimatedMinutes
                    try? entry.modelContext?.save()
                    NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
                    onSave()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(label.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 450, height: 500)
        .onAppear {
            label = entry.label
            command = entry.command
            notes = entry.notes
            executionType = entry.executionType
            outputFormat = entry.outputFormat
            provider = entry.provider
            workingDirectory = entry.workingDirectory
            estimatedMinutes = entry.estimatedMinutes
        }
    }
}
