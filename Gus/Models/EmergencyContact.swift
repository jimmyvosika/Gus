import Foundation
import SwiftData

@Model
final class EmergencyContact {
    var id: UUID = UUID()
    var name: String = ""
    var phone: String = ""
    var email: String = ""
    var isEnabled: Bool = true
    var createdAt: Date = Date()

    init(name: String, phone: String, email: String = "") {
        self.id = UUID()
        self.name = name
        self.phone = phone
        self.email = email
        self.createdAt = Date()
    }
}
