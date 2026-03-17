import Foundation
import SwiftData

@Model
final class AuditEvent {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var kindRaw: String = ""
    var taskID: UUID? = nil
    var personalityID: String? = nil
    var modelID: String? = nil
    var parentTaskID: UUID? = nil
    var payloadData: Data? = nil

    init(kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?, parentTaskID: UUID? = nil) {
        self.id = UUID()
        self.timestamp = Date()
        self.kindRaw = kind.discriminator
        self.taskID = taskID
        self.personalityID = personalityID
        self.modelID = modelID
        self.parentTaskID = parentTaskID
        self.payloadData = try? JSONEncoder().encode(kind)
    }
}
