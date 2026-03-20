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

extension PendingEmailAction {
    /// Convert to pipeline mutation request for replay through shared execution path.
    func toMutationRequest() -> EmailMutationRequest? {
        let action: EmailMutationRequest.Action
        switch self.action {
        case .markRead:
            action = .markRead(true)
        case .markUnread:
            action = .markRead(false)
        case .star:
            action = .setFlag(true)
        case .unstar:
            action = .setFlag(false)
        case .delete:
            action = .delete
        case .archive:
            action = .archive
        case .move:
            guard let folderID = parameters["destinationFolderID"] else { return nil }
            action = .move(.folderID(folderID))
        }
        return EmailMutationRequest(
            accountID: accountID,
            providerMessageIDs: [providerMessageID],
            action: action,
            initiator: .automationEngine,
            routeType: .rule,
            sourceTag: "pending_action_replay_\(self.action.rawValue)",
            automationRunID: nil,
            automationStepID: nil
        )
    }
}
