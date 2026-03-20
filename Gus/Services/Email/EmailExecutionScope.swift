import Foundation

struct EmailExecutionScope: Sendable {
    let accountIDs: Set<UUID>
    let selectedProviderMessageID: String?
    let visibleProviderMessageIDs: Set<String>
    let folderName: String
}

enum EmailExecutionActorType: String, Sendable {
    case user
    case aiSkill
    case aiModel
    case automationEngine
}

enum EmailExecutionRouteType: String, Sendable {
    case skill
    case model
    case rule
    case manual
}
