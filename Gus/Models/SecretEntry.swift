import Foundation
import SwiftData

@Model
final class SecretEntry {
    var id: UUID = UUID()
    var key: String = ""
    var projectID: UUID?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    // Actual secret value stored in KeychainHelper keyed by "secret-{id}"

    init(key: String, projectID: UUID? = nil) {
        self.id = UUID()
        self.key = key
        self.projectID = projectID
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
