import Foundation
import SwiftData

@Observable
final class AgentChatViewModel {
    private let modelContext: ModelContext
    var selectedTaskID: UUID?
    var selectedArtifactPath: String?
    var replyText: String = ""
    var aiTasks: [ProjectTask] = []
    var messages: [TaskMessage] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        refresh()
    }

    func refresh() {
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.ownerRaw == "ai" },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        aiTasks = (try? modelContext.fetch(descriptor)) ?? []
    }

    func loadMessages(for taskID: UUID) {
        selectedTaskID = taskID
        let descriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        messages = (try? modelContext.fetch(descriptor)) ?? []

        for msg in messages where !msg.isRead {
            msg.isRead = true
        }
        try? modelContext.save()
    }

    func sendReply() {
        guard let taskID = selectedTaskID, !replyText.isEmpty else { return }
        let msg = TaskMessage(taskID: taskID, content: replyText, sender: .human, messageType: .text)
        modelContext.insert(msg)

        for m in messages where m.awaitingReply {
            m.awaitingReply = false
        }

        try? modelContext.save()
        replyText = ""
        loadMessages(for: taskID)
    }
}
