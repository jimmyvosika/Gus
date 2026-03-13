import XCTest
@testable import Gus

final class PersonalityDiscoveryTests: XCTestCase {
    var tempDir: URL!
    var registry: PersonalityRegistry!

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        registry = PersonalityRegistry(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - shouldTrigger

    func testShouldTriggerOnWeakCouncil() {
        let decision = CouncilDecision(
            id: UUID(), sessionID: UUID(), taskID: UUID(),
            question: "Plan diabetic athlete meals",
            winningProposal: "generic-answer",
            runnerUp: nil, finalScore: 3.5, agreementScore: 0.4,
            wasAutoResolved: false, timestamp: Date()
        )
        XCTAssertTrue(PersonalityDiscovery.shouldTrigger(decision: decision))
    }

    func testShouldNotTriggerOnStrongDecision() {
        let decision = CouncilDecision(
            id: UUID(), sessionID: UUID(), taskID: UUID(),
            question: "Build REST API",
            winningProposal: "good-answer",
            runnerUp: nil, finalScore: 8.2, agreementScore: 0.9,
            wasAutoResolved: true, timestamp: Date()
        )
        XCTAssertFalse(PersonalityDiscovery.shouldTrigger(decision: decision))
    }

    func testShouldTriggerAtExactThreshold() {
        let decision = CouncilDecision(
            id: UUID(), sessionID: UUID(), taskID: UUID(),
            question: "Edge case at 5.0",
            winningProposal: "answer",
            runnerUp: nil, finalScore: 5.0, agreementScore: 0.5,
            wasAutoResolved: false, timestamp: Date()
        )
        // 5.0 is NOT less than 5.0, so should not trigger
        XCTAssertFalse(PersonalityDiscovery.shouldTrigger(decision: decision))
    }

    // MARK: - shouldTriggerFromOverrides

    func testShouldTriggerFromOverridesWithEnoughRecent() {
        let now = Date()
        let decisions = (0..<4).map { i in
            CouncilDecision(
                id: UUID(), sessionID: UUID(), taskID: UUID(),
                question: "nutrition plan for athlete",
                winningProposal: "answer-\(i)",
                runnerUp: nil, finalScore: 4.0, agreementScore: 0.5,
                wasAutoResolved: false,
                humanOverride: "user correction \(i)",
                timestamp: now.addingTimeInterval(Double(-i) * 86400)
            )
        }
        XCTAssertTrue(PersonalityDiscovery.shouldTriggerFromOverrides(
            decisions: decisions, domain: "nutrition"
        ))
    }

    func testShouldNotTriggerFromOverridesWhenTooFew() {
        let now = Date()
        let decisions = (0..<2).map { i in
            CouncilDecision(
                id: UUID(), sessionID: UUID(), taskID: UUID(),
                question: "nutrition plan",
                winningProposal: "answer-\(i)",
                runnerUp: nil, finalScore: 4.0, agreementScore: 0.5,
                wasAutoResolved: false,
                humanOverride: "correction \(i)",
                timestamp: now
            )
        }
        XCTAssertFalse(PersonalityDiscovery.shouldTriggerFromOverrides(
            decisions: decisions, domain: "nutrition"
        ))
    }

    func testShouldNotTriggerFromOverridesWhenOld() {
        // 3 overrides but all older than 7 days
        let oldDate = Calendar.current.date(byAdding: .day, value: -10, to: Date())!
        let decisions = (0..<4).map { i in
            CouncilDecision(
                id: UUID(), sessionID: UUID(), taskID: UUID(),
                question: "nutrition plan",
                winningProposal: "answer-\(i)",
                runnerUp: nil, finalScore: 4.0, agreementScore: 0.5,
                wasAutoResolved: false,
                humanOverride: "correction \(i)",
                timestamp: oldDate
            )
        }
        XCTAssertFalse(PersonalityDiscovery.shouldTriggerFromOverrides(
            decisions: decisions, domain: "nutrition"
        ))
    }

    func testShouldNotTriggerFromOverridesWhenWrongDomain() {
        let now = Date()
        let decisions = (0..<4).map { i in
            CouncilDecision(
                id: UUID(), sessionID: UUID(), taskID: UUID(),
                question: "fitness training plan",
                winningProposal: "answer-\(i)",
                runnerUp: nil, finalScore: 4.0, agreementScore: 0.5,
                wasAutoResolved: false,
                humanOverride: "correction \(i)",
                timestamp: now
            )
        }
        XCTAssertFalse(PersonalityDiscovery.shouldTriggerFromOverrides(
            decisions: decisions, domain: "nutrition"
        ))
    }

    func testShouldNotTriggerFromOverridesWithoutHumanOverride() {
        let now = Date()
        let decisions = (0..<4).map { i in
            CouncilDecision(
                id: UUID(), sessionID: UUID(), taskID: UUID(),
                question: "nutrition plan",
                winningProposal: "answer-\(i)",
                runnerUp: nil, finalScore: 4.0, agreementScore: 0.5,
                wasAutoResolved: false,
                timestamp: now
            )
        }
        XCTAssertFalse(PersonalityDiscovery.shouldTriggerFromOverrides(
            decisions: decisions, domain: "nutrition"
        ))
    }

    // MARK: - Gap Description

    func testGapDescriptionGeneration() {
        let gap = PersonalityDiscovery.generateGapDescription(
            taskDescription: "Plan diabetic athlete meals",
            existingCategories: Set(PersonalityCategory.allCases)
        )
        XCTAssertFalse(gap.isEmpty)
        XCTAssertTrue(gap.contains("Plan diabetic athlete meals"))
        XCTAssertTrue(gap.contains("Engineering"))
    }

    // MARK: - Candidate Parsing

    func testParseCandidateFromValidJSON() {
        let json = """
        Here is the specialist:
        {"id": "sports-nutritionist", "name": "Sports Nutritionist", "mission": "Optimize athletic nutrition", "thinking_style": "Evidence-based dietary analysis", "priorities": ["performance", "recovery", "safety"], "category": "research"}
        """
        let candidate = PersonalityDiscovery.parseCandidate(from: json)
        XCTAssertNotNil(candidate)
        XCTAssertEqual(candidate?.id, "sports-nutritionist")
        XCTAssertEqual(candidate?.name, "Sports Nutritionist")
        XCTAssertEqual(candidate?.category, .research)
        XCTAssertFalse(candidate?.isBuiltIn ?? true)
    }

    func testParseCandidateFromInvalidJSON() {
        let invalid = "This is not JSON at all"
        let candidate = PersonalityDiscovery.parseCandidate(from: invalid)
        XCTAssertNil(candidate)
    }

    func testParseCandidateDefaultsToResearchCategory() {
        let json = """
        {"id": "test", "name": "Test", "mission": "Test", "thinking_style": "Test", "priorities": ["a"], "category": "unknown_category"}
        """
        let candidate = PersonalityDiscovery.parseCandidate(from: json)
        XCTAssertNotNil(candidate)
        XCTAssertEqual(candidate?.category, .research)
    }
}
