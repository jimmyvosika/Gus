import Foundation

/// Represents a server action that failed and needs retry.
struct PendingEmailAction: Codable, Sendable, Identifiable {
    let id: UUID
    let providerMessageID: String
    let accountID: UUID
    let action: PendingActionType
    let parameters: [String: String]
    let createdAt: Date
    var retryCount: Int = 0

    init(providerMessageID: String, accountID: UUID, action: PendingActionType, parameters: [String: String] = [:]) {
        self.id = UUID()
        self.providerMessageID = providerMessageID
        self.accountID = accountID
        self.action = action
        self.parameters = parameters
        self.createdAt = Date()
    }
}

enum PendingActionType: String, Codable, Sendable {
    case markRead
    case markUnread
    case star
    case unstar
    case delete
    case archive
    case move
}
