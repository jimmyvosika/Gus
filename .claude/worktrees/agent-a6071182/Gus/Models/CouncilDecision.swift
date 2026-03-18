import Foundation

struct CouncilDecision: Codable, Identifiable, Sendable {
    let id: UUID
    let sessionID: UUID
    let taskID: UUID
    let question: String
    let winningProposal: String
    let runnerUp: String?
    let finalScore: Double
    let agreementScore: Double
    let wasAutoResolved: Bool
    var humanOverride: String?
    var reviewedAt: Date?
    let timestamp: Date

    var needsReview: Bool { reviewedAt == nil }
}
