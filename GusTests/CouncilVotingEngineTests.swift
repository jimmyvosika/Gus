import XCTest
@testable import Gus

final class CouncilVotingEngineTests: XCTestCase {
    let engine = CouncilVotingEngine()

    func testCleanWin() {
        let votes = [
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "ux-designer",
                        proposalPersonalityID: "systems-architect",
                        scores: VoteScores(correctness: 8, feasibility: 9, innovation: 7, clarity: 8),
                        rationale: "Good", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "security-engineer",
                        proposalPersonalityID: "systems-architect",
                        scores: VoteScores(correctness: 9, feasibility: 8, innovation: 7, clarity: 9),
                        rationale: "Good", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "ux-designer",
                        proposalPersonalityID: "ux-designer",
                        scores: VoteScores(correctness: 5, feasibility: 6, innovation: 8, clarity: 6),
                        rationale: "OK", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "security-engineer",
                        proposalPersonalityID: "ux-designer",
                        scores: VoteScores(correctness: 5, feasibility: 5, innovation: 7, clarity: 5),
                        rationale: "OK", timestamp: Date()),
        ]
        let weights: [String: Double] = ["ux-designer": 0.7, "security-engineer": 0.8]
        let result = engine.tally(votes: votes, weights: weights)

        XCTAssertEqual(result.winner, "systems-architect")
        XCTAssertEqual(result.resolution, .cleanWin)
        XCTAssertGreaterThan(result.winnerScore, 7.0)
    }

    func testMergeNeeded() {
        let votes = [
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "judge",
                        proposalPersonalityID: "a",
                        scores: VoteScores(correctness: 7, feasibility: 7, innovation: 7, clarity: 7),
                        rationale: "", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "judge",
                        proposalPersonalityID: "b",
                        scores: VoteScores(correctness: 7, feasibility: 7, innovation: 6, clarity: 7),
                        rationale: "", timestamp: Date()),
        ]
        let weights: [String: Double] = ["judge": 0.8]
        let result = engine.tally(votes: votes, weights: weights)
        XCTAssertEqual(result.resolution, .mergeNeeded)
    }

    func testWeakCouncil() {
        let votes = [
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "judge",
                        proposalPersonalityID: "a",
                        scores: VoteScores(correctness: 3, feasibility: 4, innovation: 3, clarity: 4),
                        rationale: "", timestamp: Date()),
        ]
        let weights: [String: Double] = ["judge": 0.5]
        let result = engine.tally(votes: votes, weights: weights)
        XCTAssertEqual(result.resolution, .weakCouncil)
    }

    func testAgreementScore() {
        // High agreement: all scores similar
        let scores: [Double] = [7.5, 7.8, 7.2]
        let agreement = engine.agreementScore(proposalScores: scores)
        XCTAssertGreaterThan(agreement, 0.8)
    }

    func testLowAgreement() {
        let scores: [Double] = [9.0, 3.0, 5.0]
        let agreement = engine.agreementScore(proposalScores: scores)
        XCTAssertLessThan(agreement, 0.6)
    }
}
