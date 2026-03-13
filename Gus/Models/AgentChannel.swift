import Foundation
import SwiftData

@Model
final class AgentChannel {
    var id: UUID = UUID()
    var projectID: UUID = UUID()
    var sessionID: UUID = UUID()
    var name: String = ""
    var segmentCount: Int = 0
    var messageCount: Int = 0
    var createdAt: Date = Date()

    init(projectID: UUID, sessionID: UUID, name: String) {
        self.id = UUID()
        self.projectID = projectID
        self.sessionID = sessionID
        self.name = name
        self.segmentCount = 0
        self.messageCount = 0
        self.createdAt = Date()
    }
}
