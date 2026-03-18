import Foundation

struct VoteScores: Codable, Sendable {
    var correctness: Int    // 1-10
    var feasibility: Int
    var innovation: Int
    var clarity: Int

    var average: Double {
        Double(correctness + feasibility + innovation + clarity) / 4.0
    }
}

struct CouncilVote: Codable, Identifiable, Sendable {
    let id: UUID
    let sessionID: UUID
    let voterPersonalityID: String
    let proposalPersonalityID: String
    let scores: VoteScores
    let rationale: String
    let timestamp: Date
}
