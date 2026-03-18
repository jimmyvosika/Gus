import Foundation

enum VoteResolution: String, Codable, Sendable {
    case cleanWin = "clean_win"
    case mergeNeeded = "merge_needed"
    case weakCouncil = "weak_council"
}

struct TallyResult: Sendable {
    let winner: String
    let winnerScore: Double
    let runnerUp: String?
    let runnerUpScore: Double?
    let resolution: VoteResolution
    let agreementScore: Double
    let allScores: [(personalityID: String, score: Double)]
}

final class CouncilVotingEngine: Sendable {

    func tally(votes: [CouncilVote], weights: [String: Double]) -> TallyResult {
        // Group votes by proposal
        var proposalScores: [String: [(score: Double, weight: Double)]] = [:]
        for vote in votes {
            let w = weights[vote.voterPersonalityID] ?? 0.5
            let s = vote.scores.average
            proposalScores[vote.proposalPersonalityID, default: []].append((s, w))
        }

        // Calculate weighted average per proposal
        var finalScores: [(id: String, score: Double)] = []
        for (propID, entries) in proposalScores {
            let totalWeight = entries.reduce(0.0) { $0 + $1.weight }
            guard totalWeight > 0 else { continue }
            let weightedSum = entries.reduce(0.0) { $0 + $1.score * $1.weight }
            finalScores.append((propID, weightedSum / totalWeight))
        }
        finalScores.sort { $0.score > $1.score }

        guard let first = finalScores.first else {
            return TallyResult(winner: "", winnerScore: 0, runnerUp: nil, runnerUpScore: nil,
                               resolution: .weakCouncil, agreementScore: 0,
                               allScores: [])
        }

        let second = finalScores.count > 1 ? finalScores[1] : nil
        let agreement = agreementScore(proposalScores: finalScores.map(\.score))

        let resolution: VoteResolution
        if first.score < 5.0 {
            resolution = .weakCouncil
        } else if let s = second, first.score - s.score <= 1.0 {
            resolution = .mergeNeeded
        } else {
            resolution = .cleanWin
        }

        return TallyResult(
            winner: first.id, winnerScore: first.score,
            runnerUp: second?.id, runnerUpScore: second?.score,
            resolution: resolution, agreementScore: agreement,
            allScores: finalScores.map { ($0.id, $0.score) }
        )
    }

    func agreementScore(proposalScores: [Double]) -> Double {
        guard proposalScores.count > 1 else { return 1.0 }
        let mean = proposalScores.reduce(0, +) / Double(proposalScores.count)
        guard mean > 0 else { return 0 }
        let variance = proposalScores.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(proposalScores.count)
        let stddev = sqrt(variance)
        return max(0, min(1, 1.0 - (stddev / mean)))
    }
}
