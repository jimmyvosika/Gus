import Foundation
import SwiftData
import AppKit

// MARK: - Sidebar Data Types

/// A single task row in the Task Chat sidebar.
struct TaskChatSidebarItem: Identifiable, Sendable {
    let id: UUID
    let taskTitle: String
    let projectID: UUID?
    let projectName: String
    let projectColorHex: String
    let projectIconType: String
    let projectIconEmoji: String
    let lastMessageContent: String
    let lastMessageDate: Date
    let unreadCount: Int
    let hasAwaitingReply: Bool
    let progress: TaskProgress

    // Enriched sidebar fields
    var liveStatus: String = ""
    var totalSteps: Int = 0
    var completedSteps: Int = 0
    var personalityEmojis: [String] = []
    var localCallCount: Int = 0
    var cloudCallCount: Int = 0
}

/// Section types for the 4-section sidebar layout.
enum SidebarSectionType: String {
    case needsAttention = "Needs Attention"
    case active = "Active"
    case queued = "Queued"
    case completed = "Completed"
}

/// A grouped section in the Task Chat sidebar.
struct TaskChatSidebarSection: Identifiable {
    let id: String
    let title: String
    let project: Project?
    let items: [TaskChatSidebarItem]
    let type: SidebarSectionType
}

// MARK: - ViewModel

/// ViewModel for the iMessage-style Task Chat Hub.
///
/// Groups tasks by project, surfaces "Needs Attention" items at top,
/// shows unread badges, last-message previews, and search filtering.
@Observable
final class TaskChatViewModel {
    private let modelContext: ModelContext

    // MARK: - Sidebar State

    var sections: [TaskChatSidebarSection] = []
    var selectedTaskID: UUID?
    var searchText: String = ""

    // MARK: - Chat State

    var messages: [TaskMessage] = []
    var replyText: String = ""
    var selectedArtifactPath: String?
    var selectedTask: ProjectTask?
    var showDevDetails: Bool = true  // default ON per user preference
    var scrollToMessageIndex: Int?

    var filteredMessages: [TaskMessage] {
        if showDevDetails {
            return messages
        } else {
            return messages.filter { !$0.isDev }
        }
    }

    // MARK: - Init

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        refresh()
    }

    // MARK: - Refresh Sidebar

    /// Rebuilds sidebar sections from all tasks that have messages.
    /// Uses a 4-section layout: Needs Attention, Active, Queued, Completed.
    func refresh() {
        // 1. Fetch all messages sorted by createdAt descending
        let messageDescriptor = FetchDescriptor<TaskMessage>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let allMessages = (try? modelContext.fetch(messageDescriptor)) ?? []

        // 2. Group by taskID
        var grouped: [UUID: [TaskMessage]] = [:]
        for msg in allMessages {
            grouped[msg.taskID, default: []].append(msg)
        }

        let taskIDs = Set(grouped.keys)
        guard !taskIDs.isEmpty else {
            sections = []
            return
        }

        // 3. Fetch all tasks and filter to those with messages
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let allTasks = (try? modelContext.fetch(taskDescriptor)) ?? []
        let tasksWithMessages = allTasks.filter { taskIDs.contains($0.id) }

        // 4. Fetch all agent steps for step counts
        let allStepsDescriptor = FetchDescriptor<AgentStep>()
        let allSteps = (try? modelContext.fetch(allStepsDescriptor)) ?? []
        var stepsByTaskID: [UUID: [AgentStep]] = [:]
        for step in allSteps {
            stepsByTaskID[step.taskID, default: []].append(step)
        }

        // 5. Build sidebar items with enriched fields
        var allItems: [TaskChatSidebarItem] = []
        for task in tasksWithMessages {
            let msgs = grouped[task.id] ?? []
            let lastMsg = msgs.first // already sorted desc
            let unread = msgs.filter { !$0.isRead }.count
            let awaiting = msgs.contains { $0.awaitingReply }

            let snippet = lastMsg.map { msg in
                let prefix = msg.sender == .ai ? "Gus: " : "You: "
                let content = msg.content.replacingOccurrences(of: "\n", with: " ")
                return String((prefix + content).prefix(80))
            } ?? ""

            // Live status: find latest status/stepStart/councilStart message
            let statusTypes: Set<String> = [
                TimelineEventType.status.rawValue,
                TimelineEventType.stepStart.rawValue,
                TimelineEventType.councilStart.rawValue
            ]
            let liveStatus = msgs
                .first { statusTypes.contains($0.timelineEventTypeRaw) }?
                .content ?? ""

            // Step counts
            let taskSteps = stepsByTaskID[task.id] ?? []
            let totalSteps = taskSteps.count
            let completedSteps = taskSteps.filter { $0.status == .completed }.count

            // Personality emojis (unique, from all messages)
            let emojis = Array(Set(
                msgs.compactMap { $0.personalityEmoji.isEmpty ? nil : $0.personalityEmoji }
            ))

            // Provider counts
            let localProviders: Set<String> = ["ollama", "bitnet"]
            let localCallCount = msgs.filter { localProviders.contains($0.providerRaw) }.count
            let cloudCallCount = msgs.filter { !$0.providerRaw.isEmpty && !localProviders.contains($0.providerRaw) }.count

            let item = TaskChatSidebarItem(
                id: task.id,
                taskTitle: task.title,
                projectID: task.project?.id,
                projectName: task.project?.name ?? "No Project",
                projectColorHex: task.project?.colorHex ?? "#888888",
                projectIconType: task.project?.iconType ?? "circle",
                projectIconEmoji: task.project?.iconEmoji ?? "",
                lastMessageContent: snippet,
                lastMessageDate: lastMsg?.createdAt ?? task.createdAt,
                unreadCount: unread,
                hasAwaitingReply: awaiting,
                progress: task.progress,
                liveStatus: liveStatus,
                totalSteps: totalSteps,
                completedSteps: completedSteps,
                personalityEmojis: emojis,
                localCallCount: localCallCount,
                cloudCallCount: cloudCallCount
            )

            allItems.append(item)
        }

        // 6. Apply search filter
        let filtered: [TaskChatSidebarItem]
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filtered = allItems
        } else {
            let query = searchText.lowercased()
            filtered = allItems.filter {
                $0.taskTitle.lowercased().contains(query) ||
                $0.projectName.lowercased().contains(query)
            }
        }

        // 7. Partition into 4 sections based on TaskProgress and awaiting state
        let needsAttentionItems = filtered
            .filter { $0.hasAwaitingReply }
            .sorted { $0.lastMessageDate > $1.lastMessageDate }

        let needsAttentionIDs = Set(needsAttentionItems.map(\.id))

        let activeItems = filtered
            .filter { !needsAttentionIDs.contains($0.id) &&
                      ($0.progress == .investigating || $0.progress == .inProgress) }
            .sorted { $0.lastMessageDate > $1.lastMessageDate }

        let queuedItems = filtered
            .filter { !needsAttentionIDs.contains($0.id) &&
                      ($0.progress == .fresh || $0.progress == .awaitingReview ||
                       $0.progress == .awaitingHuman || $0.progress == .paused) }
            .sorted { $0.lastMessageDate > $1.lastMessageDate }

        let completedItems = filtered
            .filter { !needsAttentionIDs.contains($0.id) && $0.progress == .done }
            .sorted { $0.lastMessageDate > $1.lastMessageDate }

        // 8. Build sections
        var result: [TaskChatSidebarSection] = []

        if !needsAttentionItems.isEmpty {
            result.append(TaskChatSidebarSection(
                id: "attention",
                title: SidebarSectionType.needsAttention.rawValue,
                project: nil,
                items: needsAttentionItems,
                type: .needsAttention
            ))
        }

        if !activeItems.isEmpty {
            result.append(TaskChatSidebarSection(
                id: "active",
                title: SidebarSectionType.active.rawValue,
                project: nil,
                items: activeItems,
                type: .active
            ))
        }

        if !queuedItems.isEmpty {
            result.append(TaskChatSidebarSection(
                id: "queued",
                title: SidebarSectionType.queued.rawValue,
                project: nil,
                items: queuedItems,
                type: .queued
            ))
        }

        if !completedItems.isEmpty {
            result.append(TaskChatSidebarSection(
                id: "completed",
                title: SidebarSectionType.completed.rawValue,
                project: nil,
                items: completedItems,
                type: .completed
            ))
        }

        sections = result
    }

    // MARK: - Load Messages

    /// Load the chat thread for a specific task, marking all messages as read.
    func loadMessages(for taskID: UUID) {
        selectedTaskID = taskID

        // Fetch task
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        selectedTask = (try? modelContext.fetch(taskDescriptor))?.first

        // Fetch messages
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        messages = (try? modelContext.fetch(msgDescriptor)) ?? []

        // Record first unread index for scroll-to
        scrollToMessageIndex = messages.firstIndex(where: { !$0.isRead })

        // Mark as read
        var didMark = false
        for msg in messages where !msg.isRead {
            msg.isRead = true
            didMark = true
        }
        if didMark {
            try? modelContext.save()
            refresh() // Update sidebar unread counts
        }
    }

    // MARK: - Send Reply

    /// Post a human reply to the currently selected task's chat.
    /// If the task is awaiting review, creates a follow-up step from the user's message
    /// and transitions the task back to inProgress so the scheduler picks it up.
    func sendReply() {
        guard let taskID = selectedTaskID, !replyText.isEmpty else { return }
        let userMessage = replyText

        let msg = TaskMessage(taskID: taskID, content: userMessage, sender: .human, messageType: .text)
        modelContext.insert(msg)

        // Clear awaiting reply flags
        for m in messages where m.awaitingReply {
            m.awaitingReply = false
        }

        try? modelContext.save()
        replyText = ""

        // If task is awaiting review, create a follow-up step from the user's feedback
        // and transition back to inProgress so the scheduler picks it up
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        if let task = (try? modelContext.fetch(taskDescriptor))?.first,
           task.progress == .awaitingReview || task.progress == .awaitingHuman {

            // Find the highest existing step number
            let stepsDescriptor = FetchDescriptor<AgentStep>(
                predicate: #Predicate { $0.taskID == taskID },
                sortBy: [SortDescriptor(\AgentStep.stepNumber, order: .reverse)]
            )
            let existingSteps = (try? modelContext.fetch(stepsDescriptor)) ?? []
            let nextStepNumber = (existingSteps.first?.stepNumber ?? 0) + 1

            // Build context from previous step outputs for the follow-up instruction
            let previousContext = existingSteps
                .filter { $0.status == .completed }
                .sorted { $0.stepNumber < $1.stepNumber }
                .map { "Step \($0.stepNumber) (\($0.title)): \(String($0.output.prefix(500)))" }
                .joined(separator: "\n")

            let followUpInstruction = """
            The user reviewed the previous work and sent this feedback:
            "\(userMessage)"

            Previous step results for context:
            \(previousContext)

            Address the user's feedback. Fix any issues they mentioned, re-download files that failed, or perform whatever action they're requesting. Be thorough and verify your work succeeds.
            """

            let followUpStep = AgentStep(
                taskID: taskID,
                stepNumber: nextStepNumber,
                title: "Follow-up: \(String(userMessage.prefix(60)))",
                instruction: followUpInstruction,
                resourceWeight: .lightweight,
                estimatedMinutes: 5
            )
            modelContext.insert(followUpStep)

            // Transition task back to inProgress
            task.progress = .inProgress
            try? modelContext.save()

            // Post a thinking indicator so the user sees the AI is working
            let thinkingMsg = TaskMessage(taskID: taskID, content: "Processing your feedback…", sender: .ai, messageType: .status)
            modelContext.insert(thinkingMsg)
            try? modelContext.save()

            // Notify the scheduler to resume the pipeline immediately
            // (uses resume() which skips investigate/decompose and runs pending steps)
            NotificationCenter.default.post(
                name: .resumeAgentPipelineRequested,
                object: nil,
                userInfo: ["taskID": taskID]
            )
        }

        loadMessages(for: taskID)
    }

    // MARK: - Answer Question (inline)

    /// Handle an answer submitted inline on a question bubble.
    /// Marks the question as answered, posts a human reply message,
    /// and resumes the pipeline once all questions are answered.
    func answerQuestion(message: TaskMessage, answer: String) {
        guard let taskID = selectedTaskID else { return }

        // 1. Mark this question as answered
        message.awaitingReply = false

        // 2. Create human reply message
        let reply = TaskMessage(taskID: taskID, content: answer, sender: .human, messageType: .text)
        modelContext.insert(reply)
        try? modelContext.save()

        // 3. Check if ALL questions for this task now have awaitingReply == false
        let allAnswered = messages
            .filter { $0.messageType == .question }
            .allSatisfy { !$0.awaitingReply }

        if allAnswered {
            // All questions answered — resume the pipeline
            let taskDescriptor = FetchDescriptor<ProjectTask>(
                predicate: #Predicate { $0.id == taskID }
            )
            if let task = (try? modelContext.fetch(taskDescriptor))?.first {
                task.progress = .inProgress
                try? modelContext.save()

                NotificationCenter.default.post(
                    name: .resumeAgentPipelineRequested,
                    object: nil,
                    userInfo: ["taskID": taskID]
                )
            }
        }

        loadMessages(for: taskID)
    }

    // MARK: - Create Task and Open Chat

    /// Creates a new AI task and immediately opens its chat thread.
    func createTaskAndOpenChat(title: String, project: Project?) {
        // Fetch any existing project as fallback for the required init parameter
        let fallbackProject: Project
        if let project {
            fallbackProject = project
        } else {
            var desc = FetchDescriptor<Project>()
            desc.fetchLimit = 1
            fallbackProject = (try? modelContext.fetch(desc))?.first ?? Project(name: "Default", colorHex: "#888888", weeklyGoalMinutes: 0)
        }
        let task = ProjectTask(title: title, project: fallbackProject)
        if project == nil {
            task.project = nil
        }
        task.isAITask = true
        task.owner = .ai
        task.progressRaw = TaskProgress.investigating.rawValue
        modelContext.insert(task)
        try? modelContext.save()

        let msg = TaskMessage(taskID: task.id, content: "Starting...", sender: .system, messageType: .status)
        msg.timelineEventTypeRaw = TimelineEventType.phaseTransition.rawValue
        msg.isRead = false
        modelContext.insert(msg)
        try? modelContext.save()

        selectedTaskID = task.id
        loadMessages(for: task.id)
    }

    // MARK: - Navigate from Notification

    /// Select a task by ID (called from notification handler).
    func selectTask(_ taskID: UUID) {
        loadMessages(for: taskID)
    }

    // MARK: - Delete Task Chat

    /// Deletes all messages for a task and resets the associated task's agent state.
    func deleteTaskChat(_ taskID: UUID) {
        // Delete all messages for this task
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        if let msgs = try? modelContext.fetch(msgDescriptor) {
            for msg in msgs { modelContext.delete(msg) }
        }

        // Delete associated agent steps
        let stepDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        if let steps = try? modelContext.fetch(stepDescriptor) {
            for step in steps { modelContext.delete(step) }
        }

        // Reset the task's agent state so it can be re-run
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        if let task = (try? modelContext.fetch(taskDescriptor))?.first {
            task.progressRaw = TaskProgress.fresh.rawValue
            task.intakeCompleted = false
            task.intakeSkipped = false
            task.taskSpecData = Data()
            task.agentNotes = ""
        }

        try? modelContext.save()

        // Clear selection if we deleted the active chat
        if selectedTaskID == taskID {
            selectedTaskID = nil
            selectedTask = nil
            messages = []
            selectedArtifactPath = nil
        }

        refresh()
    }

    // MARK: - Delete Task Entirely

    /// Permanently deletes a task along with all its messages and agent steps.
    func deleteTask(_ taskID: UUID) {
        // Delete all messages
        let msgDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        if let msgs = try? modelContext.fetch(msgDescriptor) {
            for msg in msgs { modelContext.delete(msg) }
        }

        // Delete agent steps
        let stepDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == taskID }
        )
        if let steps = try? modelContext.fetch(stepDescriptor) {
            for step in steps { modelContext.delete(step) }
        }

        // Delete the task itself
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        if let task = (try? modelContext.fetch(taskDescriptor))?.first {
            modelContext.delete(task)
        }

        try? modelContext.save()

        // Clear selection if we deleted the active task
        if selectedTaskID == taskID {
            selectedTaskID = nil
            selectedTask = nil
            messages = []
            selectedArtifactPath = nil
        }

        refresh()
    }

    // MARK: - Export Chat as JSON

    /// Builds a JSON representation of the entire chat (task + messages + steps) and copies to clipboard.
    func exportChatJSON() {
        guard let taskID = selectedTaskID else { return }

        // Fetch task
        let taskDesc = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        guard let task = (try? modelContext.fetch(taskDesc))?.first else { return }

        // Fetch messages
        let msgDesc = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        let msgs = (try? modelContext.fetch(msgDesc)) ?? []

        // Fetch steps
        let stepDesc = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.stepNumber)]
        )
        let steps = (try? modelContext.fetch(stepDesc)) ?? []

        // Build export dictionary
        let fmt = ISO8601DateFormatter()

        let taskDict: [String: Any] = [
            "id": task.id.uuidString,
            "title": task.title,
            "project": task.project?.name ?? "None",
            "progress": task.progressRaw,
            "owner": task.ownerRaw,
            "isAITask": task.isAITask,
            "estimatedMinutes": task.estimatedMinutes,
            "intakeCompleted": task.intakeCompleted,
            "intakeSkipped": task.intakeSkipped,
            "intakeAttachmentPaths": task.intakeAttachmentPaths,
            "agentNotes": task.agentNotes,
            "createdAt": fmt.string(from: task.createdAt)
        ]

        let messagesArray: [[String: Any]] = msgs.map { msg in
            var dict: [String: Any] = [
                "id": msg.id.uuidString,
                "sender": msg.senderRaw,
                "type": msg.messageTypeRaw,
                "content": msg.content,
                "createdAt": fmt.string(from: msg.createdAt)
            ]
            if !msg.artifactPaths.isEmpty {
                dict["artifactPaths"] = msg.artifactPaths
            }
            if msg.awaitingReply {
                dict["awaitingReply"] = true
            }
            return dict
        }

        let stepsArray: [[String: Any]] = steps.map { step in
            var dict: [String: Any] = [
                "stepNumber": step.stepNumber,
                "title": step.title,
                "instruction": step.instruction,
                "status": step.statusRaw,
                "output": step.output,
                "totalTokens": step.totalTokens,
                "estimatedCostCents": step.estimatedCostCents,
                "createdAt": fmt.string(from: step.createdAt)
            ]
            if !step.artifactPaths.isEmpty {
                dict["artifactPaths"] = step.artifactPaths
            }
            if !step.errorMessage.isEmpty {
                dict["errorMessage"] = step.errorMessage
            }
            if let provider = step.provider {
                dict["provider"] = provider.rawValue
                dict["model"] = step.model
            }
            return dict
        }

        // TaskSpec if present
        var specDict: [String: Any]?
        if let spec = task.taskSpec {
            specDict = [
                "scope": spec.scope.rawValue,
                "estimatedMinutes": spec.estimatedMinutes,
                "deliverables": spec.deliverables,
                "successCriteria": spec.successCriteria,
                "techDecisions": spec.techDecisions,
                "contextSummary": spec.contextSummary,
                "userPreferences": spec.userPreferences
            ]
        }

        var export: [String: Any] = [
            "task": taskDict,
            "messages": messagesArray,
            "steps": stepsArray,
            "exportedAt": fmt.string(from: Date())
        ]
        if let specDict {
            export["taskSpec"] = specDict
        }

        // Serialize and copy to clipboard
        if let data = try? JSONSerialization.data(withJSONObject: export, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(json, forType: .string)
        }
    }

    // MARK: - Copy to Clipboard

    /// Copies the chat as formatted plain text to the system clipboard.
    func copyToClipboard() {
        guard let taskID = selectedTaskID else { return }
        let msgDesc = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        let msgs = (try? modelContext.fetch(msgDesc)) ?? []

        let formatted = msgs.map { msg in
            let provider = msg.provider?.label ?? (msg.sender == .human ? "You" : "System")
            let time = msg.createdAt.formatted(date: .omitted, time: .shortened)
            return "[\(time)] \(provider): \(msg.content)"
        }.joined(separator: "\n\n")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
    }

    /// Per-model token breakdown for the current task.
    var perModelStats: [(provider: String, model: String, inputTokens: Int, outputTokens: Int, cost: Double)] {
        guard let taskID = selectedTaskID else { return [] }
        let label = String(taskID.uuidString.prefix(8))
        // Fetch all records and filter in-memory — #Predicate with .contains() on a captured
        // local variable can crash at runtime in some SwiftData versions.
        let allDesc = FetchDescriptor<TokenUsageRecord>()
        let records = ((try? modelContext.fetch(allDesc)) ?? []).filter {
            $0.contextLabel.contains(label)
        }

        var grouped: [String: (input: Int, output: Int, cost: Int)] = [:]
        for r in records {
            let key = "\(r.providerRaw)|\(r.model)"
            var existing = grouped[key] ?? (0, 0, 0)
            existing.input += r.inputTokens
            existing.output += r.outputTokens
            existing.cost += r.estimatedCostCents
            grouped[key] = existing
        }

        return grouped.map { key, val in
            let parts = key.split(separator: "|")
            let providerName = LLMProvider(rawValue: String(parts[0]))?.label ?? String(parts[0])
            let modelName = parts.count > 1 ? String(parts[1]) : "default"
            return (provider: providerName, model: modelName, inputTokens: val.input, outputTokens: val.output, cost: Double(val.cost) / 100.0)
        }.sorted { $0.inputTokens + $0.outputTokens > $1.inputTokens + $1.outputTokens }
    }

    // MARK: - Pause / Resume

    /// Pauses a task so the scheduler won't pick it up. Stores the previous progress
    /// so we can resume to the right state.
    func pauseTask(_ taskID: UUID) {
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        guard let task = (try? modelContext.fetch(taskDescriptor))?.first else { return }

        // Don't pause if already done or paused
        guard task.progress != .done && task.progress != .paused else { return }

        // Store the previous progress in agentNotes so we can resume
        task.agentNotes = "paused_from:\(task.progressRaw)" + (task.agentNotes.isEmpty ? "" : "\n\(task.agentNotes)")
        task.progress = .paused
        try? modelContext.save()

        // Refresh selected task if it's the one we paused
        if selectedTaskID == taskID {
            selectedTask = task
        }
        refresh()
    }

    /// Resumes a paused task back to its previous progress state.
    func resumeTask(_ taskID: UUID) {
        let taskDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        guard let task = (try? modelContext.fetch(taskDescriptor))?.first else { return }
        guard task.progress == .paused else { return }

        // Restore previous progress from agentNotes
        if let pausedLine = task.agentNotes.components(separatedBy: "\n").first,
           pausedLine.hasPrefix("paused_from:") {
            let raw = String(pausedLine.dropFirst("paused_from:".count))
            task.progressRaw = raw
            // Remove the paused_from line from agentNotes
            let lines = task.agentNotes.components(separatedBy: "\n")
            task.agentNotes = lines.dropFirst().joined(separator: "\n")
        } else {
            // Fallback: resume to fresh
            task.progress = .fresh
        }

        try? modelContext.save()

        if selectedTaskID == taskID {
            selectedTask = task
        }
        refresh()
    }
}
