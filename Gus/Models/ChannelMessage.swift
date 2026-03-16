import Foundation

enum ChannelMessageType: String, Codable, Sendable, CaseIterable {
    case argument
    case rebuttal
    case vote
    case consensus
    case humanDirective
    case observation
    case question
    case summary
}

struct ChannelMessage: Codable, Identifiable, Sendable {
    let id: UUID
    let channelID: UUID
    let senderPersonalityID: String?        // nil = human
    let senderModelID: String?
    let recipientPersonalityID: String?     // nil = broadcast
    let messageType: ChannelMessageType
    let content: String
    var metadata: [String: String]
    let timestamp: Date
    let segmentIndex: Int

    var isHumanMessage: Bool { senderPersonalityID == nil }
    var isBroadcast: Bool { recipientPersonalityID == nil }
    var isDM: Bool { recipientPersonalityID != nil }

    var senderDisplayName: String {
        senderPersonalityID ?? "You"
    }
}
