import Foundation

enum TimelineEventType: String, Codable, CaseIterable, Sendable {
    // User interaction
    case userMessage
    case userReply

    // Pipeline phases
    case phaseTransition
    case stepStart
    case stepComplete
    case stepFailed

    // Council events (grouped by councilSessionID)
    case councilStart
    case councilProposal
    case councilCritique
    case councilVote
    case councilDecision

    // Artifacts & output
    case artifact
    case verification

    // System
    case question
    case status
    case error

    // Legacy compatibility
    case text
    case summary
    case plan

    // MARK: - Legacy Mapping

    static func fromLegacy(_ legacy: TaskMessageType) -> TimelineEventType {
        switch legacy {
        case .text: return .text
        case .summary: return .summary
        case .question: return .question
        case .status: return .status
        case .artifact: return .artifact
        case .error: return .error
        case .plan: return .plan
        case .verification: return .verification
        }
    }

    // MARK: - Display Helpers

    var isCollapsibleByDefault: Bool {
        switch self {
        case .councilStart, .councilProposal, .councilCritique, .councilVote:
            return true
        default:
            return false
        }
    }

    static func resolve(timelineRaw: String, legacyRaw: String) -> TimelineEventType {
        if !timelineRaw.isEmpty, timelineRaw != "text",
           let resolved = TimelineEventType(rawValue: timelineRaw) {
            return resolved
        }
        if let legacy = TaskMessageType(rawValue: legacyRaw) {
            return fromLegacy(legacy)
        }
        return .text
    }
}
