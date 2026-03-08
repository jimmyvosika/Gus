import Foundation
import SwiftData
import AppKit

/// ViewModel for the Work Graph tab. Manages transcript imports,
/// work item display, LLM configuration, and overnight batch review.
@Observable
final class WorkGraphViewModel {
    private let modelContext: ModelContext
    let workGraphService: WorkGraphService
    let workbenchManager: WorkbenchManager?
    var overnightScheduler: OvernightScheduler?

    // MARK: - Data

    private(set) var transcripts: [MeetingTranscript] = []
    private(set) var workItems: [WorkItem] = []
    private(set) var itemsByProject: [UUID: [WorkItem]] = [:]
    private(set) var unassignedItems: [WorkItem] = []

    // MARK: - Filters

    var statusFilter: WorkItemStatus? = nil
    var searchText: String = ""

    // MARK: - Import Sheet State

    var showingImportSheet: Bool = false
    var importText: String = ""
    var importTitle: String = ""
    var importProvider: LLMProvider = .claude
    var importModel: String = ""

    // MARK: - Review Sheet State

    var pendingExtractionResult: ExtractionResult?
    var pendingTranscriptID: UUID?
    var showingReviewSheet: Bool = false
    var reviewSelectedIndices: Set<Int> = []
    var reviewEdits: [Int: WorkGraphService.ReviewItemEdits] = [:]

    // MARK: - Settings

    var showingSettingsSheet: Bool = false
    var claudeAPIKey: String = ""
    var openaiAPIKey: String = ""
    var geminiAPIKey: String = ""
    var grokAPIKey: String = ""

    // MARK: - Init

    init(modelContext: ModelContext, workGraphService: WorkGraphService, overnightScheduler: OvernightScheduler? = nil, workbenchManager: WorkbenchManager? = nil) {
        self.modelContext = modelContext
        self.workGraphService = workGraphService
        self.overnightScheduler = overnightScheduler
        self.workbenchManager = workbenchManager
        self.claudeAPIKey = KeychainHelper.load(key: .claudeAPIKey) ?? ""
        self.openaiAPIKey = KeychainHelper.load(key: .openaiAPIKey) ?? ""
        self.geminiAPIKey = KeychainHelper.load(key: .geminiAPIKey) ?? ""
        self.grokAPIKey = KeychainHelper.load(key: .grokAPIKey) ?? ""
    }

    // MARK: - Computed

    var isProcessing: Bool { workGraphService.isProcessing }

    var filteredWorkItems: [WorkItem] {
        var items = workItems

        if let status = statusFilter {
            items = items.filter { $0.status == status }
        }

        if !searchText.isEmpty {
            let lowered = searchText.lowercased()
            items = items.filter {
                $0.title.lowercased().contains(lowered) ||
                $0.body.lowercased().contains(lowered) ||
                $0.assignee.lowercased().contains(lowered)
            }
        }

        return items
    }

    var openItemCount: Int {
        workItems.filter { $0.isOpen }.count
    }

    var completedItemCount: Int {
        workItems.filter { $0.status == .completed }.count
    }

    var availableProjects: [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Actions

    func refresh() {
        transcripts = workGraphService.allTranscripts()
        workItems = workGraphService.allWorkItems()

        // Group by project
        var byProject: [UUID: [WorkItem]] = [:]
        var unassigned: [WorkItem] = []

        for item in filteredWorkItems {
            if let projectID = item.project?.id {
                byProject[projectID, default: []].append(item)
            } else {
                unassigned.append(item)
            }
        }

        itemsByProject = byProject
        unassignedItems = unassigned
        refreshOvernightState()
    }

    // MARK: - Import

    /// Present NSOpenPanel for transcript file import.
    func importFromFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText]
        panel.message = "Select a meeting transcript file (.txt, .vtt, .srt)"

        if panel.runModal() == .OK, let url = panel.url {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { return }

            importText = content
            importTitle = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
            showingImportSheet = true
        }
    }

    /// Start transcript ingestion pipeline — extracts items then shows review sheet.
    @MainActor
    func startIngestion() async {
        let text = importText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let title = importTitle.isEmpty ? "Meeting \(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none))" : importTitle
        let provider = importProvider
        let model = importModel.isEmpty ? nil : importModel
        let apiKey: String? = switch provider {
        case .claude: claudeAPIKey.isEmpty ? nil : claudeAPIKey
        case .openai: openaiAPIKey.isEmpty ? nil : openaiAPIKey
        case .gemini: geminiAPIKey.isEmpty ? nil : geminiAPIKey
        case .grok: grokAPIKey.isEmpty ? nil : grokAPIKey
        case .ollama, .claudeCode: nil
        }

        // Reset form
        importText = ""
        importTitle = ""
        importModel = ""
        showingImportSheet = false

        do {
            let (transcript, result) = try await workGraphService.extractOnly(
                text: text,
                title: title,
                provider: provider,
                apiKey: apiKey,
                model: model
            )

            // Populate review state — all items selected by default
            pendingExtractionResult = result
            pendingTranscriptID = transcript.id
            reviewSelectedIndices = Set(result.items.indices)
            reviewEdits = [:]
            showingReviewSheet = true

            refresh()
        } catch {
            // Error is stored in the transcript's errorMessage
            refresh()
        }
    }

    func cancelProcessing() {
        workGraphService.cancel()
    }

    // MARK: - Review Actions

    /// Save selected items from the review sheet and dismiss.
    func confirmReview() {
        guard let result = pendingExtractionResult,
              let transcriptID = pendingTranscriptID else { return }

        _ = workGraphService.saveReviewedItems(
            from: result,
            selectedIndices: reviewSelectedIndices,
            edits: reviewEdits,
            transcriptID: transcriptID
        )

        dismissReview()
        refresh()
    }

    /// Clear review state without saving.
    func dismissReview() {
        pendingExtractionResult = nil
        pendingTranscriptID = nil
        reviewSelectedIndices = []
        reviewEdits = [:]
        showingReviewSheet = false
    }

    /// Toggle whether an extracted item is included in the save.
    func toggleReviewItem(at index: Int) {
        if reviewSelectedIndices.contains(index) {
            reviewSelectedIndices.remove(index)
        } else {
            reviewSelectedIndices.insert(index)
        }
    }

    /// Select or deselect all extracted items.
    func selectAllReviewItems(_ selectAll: Bool) {
        if selectAll, let result = pendingExtractionResult {
            reviewSelectedIndices = Set(result.items.indices)
        } else {
            reviewSelectedIndices = []
        }
    }

    // MARK: - Work Item Actions

    func updateStatus(_ workItem: WorkItem, to status: WorkItemStatus) {
        workGraphService.updateStatus(workItem, to: status)
        refresh()
    }

    func cycleStatus(_ workItem: WorkItem) {
        let next: WorkItemStatus
        switch workItem.status {
        case .open: next = .inProgress
        case .inProgress: next = .completed
        case .completed: next = .open
        case .dismissed: next = .open
        }
        updateStatus(workItem, to: next)
    }

    func reassignProject(_ workItem: WorkItem, to project: Project?) {
        workGraphService.reassignProject(workItem, to: project)
        refresh()
    }

    func toggleAutoExecute(_ workItem: WorkItem) {
        workGraphService.toggleAutoExecute(workItem)
    }

    func convertToTask(_ workItem: WorkItem) {
        workGraphService.convertToTask(workItem)
        refresh()
    }

    func deleteWorkItem(_ workItem: WorkItem) {
        workGraphService.deleteWorkItem(workItem)
        refresh()
    }

    func deleteTranscript(_ transcript: MeetingTranscript) {
        workGraphService.deleteTranscript(transcript)
        refresh()
    }

    // MARK: - Settings

    func saveClaudeAPIKey() {
        saveAPIKey(.claudeAPIKey, value: claudeAPIKey)
    }

    func saveAPIKey(_ key: KeychainHelper.Key, value: String) {
        if value.isEmpty {
            KeychainHelper.delete(key: key)
        } else {
            KeychainHelper.save(key: key, value: value)
        }
    }

    // MARK: - Overnight Batch Review

    /// Most recent batch needing review (completed or failed).
    private(set) var lastBatch: OvernightBatch?

    /// Session-level details for the morning review (stored for reactivity).
    private(set) var batchSessionDetails: [BatchSessionSummary] = []

    /// Queue entries that failed before a session was created (policy denial, binary missing, etc.)
    private(set) var failedQueueEntries: [TonightQueueEntry] = []

    /// Work items that were part of the last batch.
    func batchItems(for batch: OvernightBatch) -> [WorkItem] {
        let ids = Set(batch.workItemIDs)
        return workItems.filter { ids.contains($0.id) }
    }

    func markBatchReviewed() {
        overnightScheduler?.markBatchReviewed()
        refreshOvernightState()
    }

    func retryFailedItem(_ item: WorkItem) {
        overnightScheduler?.retryFailedItem(item)
        refresh()
    }

    /// Read the full log for a session (for expandable detail view).
    func readFullLog(sessionID: UUID) -> String {
        overnightScheduler?.readSessionFullLog(sessionID: sessionID) ?? ""
    }

    /// Fetch session details and failed queue entries for the current batch.
    private func fetchBatchSessionDetails() {
        guard let batch = lastBatch, let scheduler = overnightScheduler else {
            batchSessionDetails = []
            failedQueueEntries = []
            return
        }
        let sessions = scheduler.fetchSessionsForBatch(batch)
        batchSessionDetails = sessions.map { session in
            // Show more log lines for failures
            let tailLines = session.exitCode != 0 ? 30 : 10
            let logTail = scheduler.readSessionLogTail(sessionID: session.id, lines: tailLines)
            return BatchSessionSummary(
                id: session.id,
                label: session.label,
                command: session.commandSummary,
                exitCode: session.exitCode,
                duration: session.durationFormatted,
                isActive: session.isActive,
                isFailed: session.exitCode != 0 && !session.isActive,
                logTail: logTail,
                outputBytes: session.outputBytes
            )
        }

        // Also find queue entries that failed/skipped without creating a session
        let allEntries = scheduler.fetchTonightQueue()
        failedQueueEntries = allEntries.filter { entry in
            (entry.status == .failed || entry.status == .skipped) && entry.sessionID == nil
        }
    }

    // MARK: - Tonight's Queue

    /// All tonight queue entries (stored for reactivity).
    private(set) var tonightQueue: [TonightQueueEntry] = []

    /// Pending entries count.
    var tonightQueueCount: Int {
        tonightQueue.filter { $0.isQueued }.count
    }

    /// Estimated total time for queued entries.
    var tonightQueueEstimate: Int {
        tonightQueue.filter { $0.isQueued }.reduce(0) { $0 + $1.estimatedMinutes }
    }

    func queueForTonight(_ workItem: WorkItem, executionType: TonightExecutionType = .shell) {
        overnightScheduler?.queueForTonight(workItem: workItem, executionType: executionType)
        refreshOvernightState()
    }

    func removeFromTonightQueue(id: UUID) {
        overnightScheduler?.removeFromQueue(id: id)
        refreshOvernightState()
    }

    func clearTonightQueue() {
        overnightScheduler?.clearTonightQueue()
        refreshOvernightState()
    }

    func clearFinishedQueueEntries() {
        overnightScheduler?.clearFinishedQueueEntries()
        refreshOvernightState()
    }

    func stopAndClearAllQueueEntries() {
        overnightScheduler?.stopAndClearAllQueueEntries()
        refreshOvernightState()
    }

    func stopEntry(id: UUID) {
        overnightScheduler?.stopEntry(id: id)
        refreshOvernightState()
    }

    func stopSession(id: UUID) {
        workbenchManager?.stopSession(id: id)
        refreshOvernightState()
    }

    func runSingleEntry(id: UUID) {
        overnightScheduler?.runSingleEntry(id: id)
        refreshOvernightState()
    }

    func retryEntry(id: UUID) {
        overnightScheduler?.retryEntry(id: id)
        refreshOvernightState()
    }

    /// Re-fetch overnight state (batch + queue + session details) to trigger SwiftUI re-render.
    func refreshOvernightState() {
        lastBatch = overnightScheduler?.lastUnreviewedBatch()
        tonightQueue = overnightScheduler?.fetchTonightQueue() ?? []
        fetchBatchSessionDetails()
        fetchRecentJobs()
    }

    // MARK: - Recent Jobs

    /// Completed/failed sessions for the job history section.
    private(set) var recentJobs: [RecentJobSummary] = []

    /// Fetch completed sessions and build summaries for the Recent Jobs display.
    private func fetchRecentJobs() {
        guard let wm = workbenchManager else {
            recentJobs = []
            return
        }

        let allSessions = wm.allSessions()
        let completed = allSessions
            .filter { !$0.isActive }
            .sorted { ($0.stoppedAt ?? $0.createdAt) > ($1.stoppedAt ?? $1.createdAt) }
            .prefix(20)

        // Look up tonight queue entries to find notes
        let allEntries = overnightScheduler?.fetchTonightQueue() ?? []
        let entryBySessionID = Dictionary(uniqueKeysWithValues: allEntries.compactMap { entry -> (UUID, TonightQueueEntry)? in
            guard let sid = entry.sessionID else { return nil }
            return (sid, entry)
        })

        recentJobs = completed.map { session in
            let entry = entryBySessionID[session.id]
            let artifacts = wm.listArtifacts(id: session.id)
            let isFailed = session.exitCode != 0 && session.exitCode != -1
            return RecentJobSummary(
                id: session.id,
                label: session.label,
                statusIcon: isFailed ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                statusLabel: isFailed ? "Failed (exit \(session.exitCode))" : "Completed",
                exitCode: session.exitCode,
                duration: session.durationFormatted,
                outputSizeFormatted: formatBytes(session.outputBytes),
                workingDirectory: session.workingDirectory,
                artifactCount: artifacts.count,
                notes: entry?.notes ?? "",
                createdAt: session.stoppedAt ?? session.createdAt,
                isFailed: isFailed
            )
        }
    }

    /// Look up the WorkbenchSession for a given ID (for opening SessionLogView).
    func session(for id: UUID) -> WorkbenchSession? {
        workbenchManager?.allSessions().first { $0.id == id }
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = bytes / 1024
        if kb < 1024 { return "\(kb) KB" }
        let mb = kb / 1024
        return "\(mb) MB"
    }
}

// MARK: - Batch Session Summary

/// Summary of a session's execution for the morning review display.
struct BatchSessionSummary: Identifiable {
    let id: UUID
    let label: String
    let command: String
    let exitCode: Int
    let duration: String
    let isActive: Bool
    let isFailed: Bool
    let logTail: String
    let outputBytes: Int

    var statusIcon: String {
        if isActive { return "hourglass" }
        if isFailed { return "exclamationmark.circle.fill" }
        return "checkmark.circle.fill"
    }

    var statusLabel: String {
        if isActive { return "Running" }
        if isFailed { return "Failed (exit \(exitCode))" }
        return "Completed"
    }

    /// Formatted output size
    var outputSizeFormatted: String {
        if outputBytes < 1024 { return "\(outputBytes) B" }
        let kb = outputBytes / 1024
        if kb < 1024 { return "\(kb) KB" }
        let mb = kb / 1024
        return "\(mb) MB"
    }
}

// MARK: - Recent Job Summary

/// Summary of a completed session for the job history display.
struct RecentJobSummary: Identifiable {
    let id: UUID
    let label: String
    let statusIcon: String
    let statusLabel: String
    let exitCode: Int
    let duration: String
    let outputSizeFormatted: String
    let workingDirectory: String
    let artifactCount: Int
    let notes: String
    let createdAt: Date
    let isFailed: Bool
}
