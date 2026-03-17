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
    var payloadData: Data? = nil

    init(kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?) {
        self.id = UUID()
        self.timestamp = Date()
        self.kindRaw = kind.discriminator
        self.taskID = taskID
        self.personalityID = personalityID
        self.modelID = modelID
        self.payloadData = try? JSONEncoder().encode(kind)
    }
}
