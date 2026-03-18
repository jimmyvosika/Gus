import Foundation
import SwiftData

@Model
final class EmailContact {
    var id: UUID = UUID()
    var emailAddress: String = ""
    var displayName: String = ""
    var isWhitelisted: Bool = false
    var isBlacklisted: Bool = false
    var lastContactedAt: Date? = nil
    var contactCount: Int = 0
    var createdAt: Date = Date()

    init(emailAddress: String) {
        self.id = UUID()
        self.emailAddress = emailAddress
        self.createdAt = Date()
    }
}
