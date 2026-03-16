import XCTest
@testable import Gus

final class ThreatDecisionEngineTests: XCTestCase {

    let engine = ThreatDecisionEngine()

    // MARK: - Score-to-Category Mapping

    func testScoreThresholds() {
        XCTAssertEqual(engine.categoryForScore(0), .safe)
        XCTAssertEqual(engine.categoryForScore(15), .safe)
        XCTAssertEqual(engine.categoryForScore(16), .bulk)
        XCTAssertEqual(engine.categoryForScore(30), .bulk)
        XCTAssertEqual(engine.categoryForScore(31), .spam)
        XCTAssertEqual(engine.categoryForScore(50), .spam)
        XCTAssertEqual(engine.categoryForScore(51), .suspicious)
        XCTAssertEqual(engine.categoryForScore(69), .suspicious)
        XCTAssertEqual(engine.categoryForScore(70), .phishing)
        XCTAssertEqual(engine.categoryForScore(84), .phishing)
        XCTAssertEqual(engine.categoryForScore(85), .highRisk)
        XCTAssertEqual(engine.categoryForScore(100), .highRisk)
    }

    // MARK: - Action Mapping

    func testActionMapping() {
        XCTAssertEqual(engine.actionForCategory(.safe), .inbox)
        XCTAssertEqual(engine.actionForCategory(.bulk), .inboxLow)
        XCTAssertEqual(engine.actionForCategory(.spam), .junk)
        XCTAssertEqual(engine.actionForCategory(.suspicious), .warn)
        XCTAssertEqual(engine.actionForCategory(.phishing), .quarantine)
        XCTAssertEqual(engine.actionForCategory(.highRisk), .quarantineHard)
    }

    // MARK: - AI Score Adjustment

    func testAIModifier_highMalicious() {
        let ai = ThreatAIResult(intent: .credentialHarvest, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.85,
                                confidenceBulk: 0.0, confidencePersonal: 0.0, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), 20)
    }

    func testAIModifier_mediumMalicious() {
        let ai = ThreatAIResult(intent: .unknown, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.5,
                                confidenceBulk: 0.0, confidencePersonal: 0.0, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), 10)
    }

    func testAIModifier_highPersonal() {
        let ai = ThreatAIResult(intent: .personal, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.0,
                                confidenceBulk: 0.0, confidencePersonal: 0.9, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), -10)
    }

    func testAIModifier_maliciousTakesPrecedence() {
        let ai = ThreatAIResult(intent: .bec, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.7,
                                confidenceBulk: 0.0, confidencePersonal: 0.9, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), 15)
    }

    // MARK: - Hard Floor Enforcement

    func testHardFloorSurvivesAI() {
        let ruleResult = RuleEngineResult(baseScore: 90, hardFloor: 85,
                                          ruleHits: ["R160"], reasons: ["Executable attachment"],
                                          firedRules: [])
        let ai = ThreatAIResult(intent: .personal, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.0,
                                confidenceBulk: 0.0, confidencePersonal: 0.95, explanation: "Looks safe")
        let decision = engine.decide(ruleResult: ruleResult, aiResult: ai, contact: nil)
        XCTAssertGreaterThanOrEqual(decision.riskScore, 85)
        XCTAssertEqual(decision.category, .highRisk)
    }

    // MARK: - Full Decision

    func testCleanEmailDecision() {
        let ruleResult = RuleEngineResult(baseScore: 5, hardFloor: 0,
                                          ruleHits: ["R103"], reasons: ["Auth passed"],
                                          firedRules: [])
        let ai = ThreatAIResult(intent: .personal, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.0,
                                confidenceBulk: 0.0, confidencePersonal: 0.9, explanation: "Normal email")
        let decision = engine.decide(ruleResult: ruleResult, aiResult: ai, contact: nil)
        XCTAssertEqual(decision.category, .safe)
        XCTAssertEqual(decision.recommendedAction, .inbox)
    }

    func testPhishingEmailDecision() {
        let ruleResult = RuleEngineResult(baseScore: 72, hardFloor: 75,
                                          ruleHits: ["R142", "R181"], reasons: ["Login link", "Credential request"],
                                          firedRules: [])
        let decision = engine.decide(ruleResult: ruleResult, aiResult: nil, contact: nil)
        XCTAssertGreaterThanOrEqual(decision.riskScore, 75)
        XCTAssertEqual(decision.category, .phishing)
    }

    func testReasonsLimitedTo5() {
        let ruleResult = RuleEngineResult(baseScore: 60, hardFloor: 0,
                                          ruleHits: Array(repeating: "R100", count: 10),
                                          reasons: (1...10).map { "Reason \($0)" },
                                          firedRules: [])
        let decision = engine.decide(ruleResult: ruleResult, aiResult: nil, contact: nil)
        XCTAssertLessThanOrEqual(decision.reasons.count, 5)
    }
}
