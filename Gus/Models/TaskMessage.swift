import Foundation
import SwiftData

@Model
final class TaskMessage {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var senderRaw: String = "ai"
    var content: String = ""
    var messageTypeRaw: String = "text"
    var artifactPathsData: Data = Data()
    var isRead: Bool = false
    var stepID: UUID?
    var createdAt: Date = Date()

    // Question-specific
    var awaitingReply: Bool = false
    var replyDeadline: Date?

    // Provider tracking
    var providerRaw: String = ""
    var modelRaw: String = ""
    var stepNumber: Int = 0
    var isDev: Bool = false  // true = dev-level detail, hidden by default

    // MARK: - Computed Properties

    var sender: MessageSender {
        get { MessageSender(rawValue: senderRaw) ?? .ai }
        set { senderRaw = newValue.rawValue }
    }

    var messageType: TaskMessageType {
        get { TaskMessageType(rawValue: messageTypeRaw) ?? .text }
        set { messageTypeRaw = newValue.rawValue }
    }

    var artifactPaths: [String] {
        get { (try? JSONDecoder().decode([String].self, from: artifactPathsData)) ?? [] }
        set { artifactPathsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var provider: LLMProvider? {
        providerRaw.isEmpty ? nil : LLMProvider(rawValue: providerRaw)
    }

    // MARK: - Init

    init(taskID: UUID, content: String, sender: MessageSender = .ai, messageType: TaskMessageType = .text) {
        self.id = UUID()
        self.taskID = taskID
        self.content = content
        self.senderRaw = sender.rawValue
        self.messageTypeRaw = messageType.rawValue
        self.createdAt = Date()
    }
}
