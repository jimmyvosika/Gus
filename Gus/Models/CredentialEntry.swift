import Foundation

struct CredentialEntry: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var service: String
    var account: String
    var url: String?
    var label: String?
    var notes: String?
    var createdAt: Date = Date()
    var lastUsedAt: Date?
}
