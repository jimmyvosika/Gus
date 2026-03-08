import Foundation
import SwiftData

/// Orchestrates the meeting transcript → work item pipeline.
/// Parses transcripts, calls LLM extraction, fuzzy-matches projects,
/// and manages WorkItem lifecycle.
@Observable
final class WorkGraphService: @unchecked Sendable {
    private let modelContext: ModelContext
    private(set) var isProcessing: Bool = false
    let llmService = LLMExtractionService()

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Full Pipeline

    /// Import a transcript from file content, extract work items, and persist everything.
    func ingestTranscript(
        fileContent: String,
        fileName: String,
        provider: LLMProvider = .claude,
        apiKey: String? = nil,
        model: String? = nil
    ) async throws -> MeetingTranscript {
        let format = TranscriptParser.detectFormat(filename: fileName)
        let parsed = TranscriptParser.parse(content: fileContent, format: format)

        let title = fileName
            .replacingOccurrences(of: ".\(format.rawValue)", with: "")
            .replacingOccurrences(of: "_", with: " ")

        let transcript = MeetingTranscript(title: title, content: parsed.normalizedText, format: format)
        transcript.sourceFileName = fileName

        modelContext.insert(transcript)
        try? modelContext.save()

        return try await processTranscript(transcript, provider: provider, apiKey: apiKey, model: model)
    }

    /// Import from raw text with a custom title.
    func ingestText(
        text: String,
        title: String,
        provider: LLMProvider = .claude,
        apiKey: String? = nil,
        model: String? = nil
    ) async throws -> MeetingTranscript {
        let transcript = MeetingTranscript(title: title, content: text, format: .plainText)

        modelContext.insert(transcript)
        try? modelContext.save()

        return try await processTranscript(transcript, provider: provider, apiKey: apiKey, model: model)
    }

    // MARK: - Extract Only (for review flow)

    /// Extract work items from text but do NOT create WorkItems — returns the result for UI review.
    /// Creates and persists the MeetingTranscript with rawResponseData.
    func extractOnly(
        text: String,
        title: String,
        provider: LLMProvider = .claude,
        apiKey: String? = nil,
        model: String? = nil
    ) async throws -> (MeetingTranscript, ExtractionResult) {
        let transcript = MeetingTranscript(title: title, content: text, format: .plainText)

        modelContext.insert(transcript)
        try? modelContext.save()

        let result = try await runExtraction(transcript, provider: provider, apiKey: apiKey, model: model)
        return (transcript, result)
    }

    // MARK: - Save Reviewed Items

    /// Edits that can be applied to extracted items during review.
    struct ReviewItemEdits {
        var title: String?
        var body: String?
        var suggestedProject: String?
        var assignee: String?
        var estimatedMinutes: Int?
    }

    /// Save only the selected items from a review, optionally applying per-item edits.
    func saveReviewedItems(
        from result: ExtractionResult,
        selectedIndices: Set<Int>,
        edits: [Int: ReviewItemEdits],
        transcriptID: UUID
    ) -> [WorkItem] {
        // Build a filtered ExtractionResult with edits applied
        var filteredItems: [ExtractedItem] = []
        for index in result.items.indices where selectedIndices.contains(index) {
            let original = result.items[index]
            if let edit = edits[index] {
                let edited = ExtractedItem(
                    title: edit.title ?? original.title,
                    body: edit.body ?? original.body,
                    suggestedProject: edit.suggestedProject ?? original.suggestedProject,
                    assignee: edit.assignee ?? original.assignee,
                    estimatedMinutes: edit.estimatedMinutes ?? original.estimatedMinutes,
                    tags: original.tags,
                    confidence: original.confidence,
                    dependencies: original.dependencies
                )
                filteredItems.append(edited)
            } else {
                filteredItems.append(original)
            }
        }

        let filteredResult = ExtractionResult(items: filteredItems, summary: result.summary)
        let items = createWorkItems(from: filteredResult, transcriptID: transcriptID)

        // Update transcript's extracted item count
        let targetID = transcriptID
        let descriptor = FetchDescriptor<MeetingTranscript>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let transcript = try? modelContext.fetch(descriptor).first {
            transcript.extractedItemCount = items.count
            try? modelContext.save()
        }

        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
        return items
    }

    // MARK: - Processing

    private func processTranscript(
        _ transcript: MeetingTranscript,
        provider: LLMProvider,
        apiKey: String?,
        model: String?
    ) async throws -> MeetingTranscript {
        let result = try await runExtraction(transcript, provider: provider, apiKey: apiKey, model: model)

        let items = createWorkItems(from: result, transcriptID: transcript.id)
        transcript.extractedItemCount = items.count
        try? modelContext.save()

        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
        return transcript
    }

    /// Shared extraction logic used by both `extractOnly()` and `processTranscript()`.
    private func runExtraction(
        _ transcript: MeetingTranscript,
        provider: LLMProvider,
        apiKey: String?,
        model: String?
    ) async throws -> ExtractionResult {
        isProcessing = true
        defer { isProcessing = false }

        transcript.status = .processing
        transcript.provider = provider
        transcript.modelName = model ?? ""
        try? modelContext.save()

        let startTime = Date()

        do {
            let projectNames = fetchActiveProjectNames()

            let result = try await llmService.extract(
                transcript: transcript.content,
                projectNames: projectNames,
                provider: provider,
                apiKey: apiKey,
                model: model
            )

            transcript.rawResponseData = try? JSONEncoder().encode(result)
            transcript.processingDurationSeconds = Date().timeIntervalSince(startTime)
            transcript.status = .completed
            try? modelContext.save()

            return result

        } catch {
            transcript.errorMessage = error.localizedDescription
            transcript.processingDurationSeconds = Date().timeIntervalSince(startTime)
            transcript.status = .failed
            try? modelContext.save()
            throw error
        }
    }

    // MARK: - Work Item Creation (internal for testing)

    /// Create WorkItems from extraction results. Made internal (not private) for direct testing.
    func createWorkItems(from result: ExtractionResult, transcriptID: UUID) -> [WorkItem] {
        var items: [WorkItem] = []

        for (index, extracted) in result.items.enumerated() {
            let item = WorkItem(title: extracted.title, transcriptID: transcriptID)
            item.body = extracted.body
            item.assignee = extracted.assignee
            item.estimatedMinutes = extracted.estimatedMinutes
            item.tags = extracted.tags
            item.confidence = extracted.confidence
            item.suggestedProjectName = extracted.suggestedProject
            item.isAutoExecute = false

            // Fuzzy match project
            item.project = fuzzyMatchProject(suggestedName: extracted.suggestedProject)

            // Resolve dependencies (indices into same array)
            var depIDs: [UUID] = []
            for depIndex in extracted.dependencies {
                if depIndex >= 0 && depIndex < index, depIndex < items.count {
                    depIDs.append(items[depIndex].id)
                }
            }
            item.dependencyIDs = depIDs

            modelContext.insert(item)
            items.append(item)
        }

        try? modelContext.save()
        return items
    }

    // MARK: - Fuzzy Project Matching

    /// Match an LLM-suggested project name to an existing Project.
    /// 1. Exact match (case-insensitive)
    /// 2. Contains match (either direction)
    /// 3. Levenshtein distance <= 3 for short names
    func fuzzyMatchProject(suggestedName: String) -> Project? {
        let projects = fetchActiveProjects()
        let lowered = suggestedName.lowercased().trimmingCharacters(in: .whitespaces)
        guard !lowered.isEmpty else { return nil }

        // 1. Exact match (case-insensitive)
        if let exact = projects.first(where: { $0.name.lowercased() == lowered }) {
            return exact
        }

        // 2. Contains match (either direction)
        if let contains = projects.first(where: {
            $0.name.lowercased().contains(lowered) || lowered.contains($0.name.lowercased())
        }) {
            return contains
        }

        // 3. Levenshtein distance for short names
        if lowered.count <= 20 {
            var bestMatch: Project? = nil
            var bestDistance = Int.max

            for project in projects {
                let dist = levenshteinDistance(lowered, project.name.lowercased())
                if dist <= 3 && dist < bestDistance {
                    bestDistance = dist
                    bestMatch = project
                }
            }

            if let match = bestMatch {
                return match
            }
        }

        return nil
    }

    /// Simple Levenshtein distance implementation.
    private func levenshteinDistance(_ s1: String, _ s2: String) -> Int {
        let a = Array(s1)
        let b = Array(s2)
        let m = a.count
        let n = b.count

        if m == 0 { return n }
        if n == 0 { return m }

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)

        for i in 0...m { dp[i][0] = i }
        for j in 0...n { dp[0][j] = j }

        for i in 1...m {
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                dp[i][j] = min(
                    dp[i - 1][j] + 1,      // deletion
                    dp[i][j - 1] + 1,      // insertion
                    dp[i - 1][j - 1] + cost // substitution
                )
            }
        }

        return dp[m][n]
    }

    // MARK: - WorkItem → ProjectTask Conversion

    /// Convert a WorkItem into a ProjectTask linked to the same project.
    func convertToTask(_ workItem: WorkItem) {
        guard let project = workItem.project else { return }

        let task = ProjectTask(title: workItem.title, project: project)
        task.estimatedMinutes = workItem.estimatedMinutes
        task.isAITask = workItem.isAutoExecute

        modelContext.insert(task)
        workItem.linkedTaskID = task.id
        try? modelContext.save()

        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
    }

    // MARK: - Queries

    func allTranscripts() -> [MeetingTranscript] {
        let descriptor = FetchDescriptor<MeetingTranscript>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func allWorkItems(projectID: UUID? = nil, status: WorkItemStatus? = nil) -> [WorkItem] {
        let descriptor = FetchDescriptor<WorkItem>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        var items = (try? modelContext.fetch(descriptor)) ?? []

        if let projectID {
            items = items.filter { $0.project?.id == projectID }
        }
        if let status {
            items = items.filter { $0.status == status }
        }

        return items
    }

    func openWorkItemCount(for projectID: UUID) -> Int {
        let descriptor = FetchDescriptor<WorkItem>()
        let items = (try? modelContext.fetch(descriptor)) ?? []
        return items.filter { $0.project?.id == projectID && $0.isOpen }.count
    }

    func totalEstimatedMinutes(for projectID: UUID) -> Int {
        let descriptor = FetchDescriptor<WorkItem>()
        let items = (try? modelContext.fetch(descriptor)) ?? []
        return items
            .filter { $0.project?.id == projectID && $0.isOpen }
            .reduce(0) { $0 + $1.estimatedMinutes }
    }

    // MARK: - Mutations

    func updateStatus(_ workItem: WorkItem, to status: WorkItemStatus) {
        workItem.status = status
        if status == .completed {
            workItem.completedAt = Date()
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
    }

    func reassignProject(_ workItem: WorkItem, to project: Project?) {
        workItem.project = project
        try? modelContext.save()
        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
    }

    func toggleAutoExecute(_ workItem: WorkItem) {
        workItem.isAutoExecute.toggle()
        try? modelContext.save()
    }

    func deleteWorkItem(_ workItem: WorkItem) {
        modelContext.delete(workItem)
        try? modelContext.save()
        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
    }

    /// Delete a transcript and all its related work items.
    func deleteTranscript(_ transcript: MeetingTranscript) {
        let transcriptID = transcript.id

        // Cascade delete related work items
        let descriptor = FetchDescriptor<WorkItem>()
        let items = (try? modelContext.fetch(descriptor)) ?? []
        for item in items where item.transcriptID == transcriptID {
            modelContext.delete(item)
        }

        modelContext.delete(transcript)
        try? modelContext.save()
        NotificationCenter.default.post(name: .workGraphDidChange, object: nil)
    }

    func cancel() {
        llmService.cancel()
        isProcessing = false
    }

    // MARK: - Helpers

    private func fetchActiveProjects() -> [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func fetchActiveProjectNames() -> [String] {
        fetchActiveProjects().map { $0.name }
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let workGraphDidChange = Notification.Name("WorkGraphDidChange")
}
