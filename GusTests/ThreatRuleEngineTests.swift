import XCTest
@testable import Gus

final class ThreatRuleEngineTests: XCTestCase {

    let engine = ThreatRuleEngine()

    // MARK: - Individual Rules

    func testR100_allAuthMissing() {
        var f = ThreatFeatures.clean
        f.allAuthMissing = true
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R100"))
        XCTAssertGreaterThanOrEqual(result.baseScore, 18)
    }

    func testR101_dmarcFail() {
        var f = ThreatFeatures.clean
        f.dmarcFail = true
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R101"))
    }

    func testR103_authPass() {
        var f = ThreatFeatures.clean
        f.authPassed = true
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R103"))
    }

    func testR142_loginLinkHardFloor() {
        var f = ThreatFeatures.clean
        f.containsLoginLink = true
        f.linkDomainUnrelatedToSender = true
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R142"))
        XCTAssertGreaterThanOrEqual(result.hardFloor, 75)
    }

    func testR160_executableHardFloor() {
        var f = ThreatFeatures.clean
        f.hasHighRiskAttachment = true
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R160"))
        XCTAssertGreaterThanOrEqual(result.hardFloor, 85)
    }

    func testR203_userMarkedSafe() {
        var f = ThreatFeatures.clean
        f.userMarkedSafe = true
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R203"))
        XCTAssertLessThan(result.baseScore, 0 + 1)  // Should be 0 since clamped, but raw would be negative
    }

    // MARK: - Additive Scoring

    func testMultipleRulesAdditive() {
        var f = ThreatFeatures.clean
        f.dmarcFail = true
        f.containsUrgentLanguage = true
        f.containsCredentialRequest = true
        let result = engine.evaluate(f)
        // R101(+20) + R180(+10) + R181(+25) = 55 minimum
        XCTAssertGreaterThanOrEqual(result.baseScore, 55)
    }

    // MARK: - Score Clamping

    func testScoreClampedTo100() {
        var f = ThreatFeatures.clean
        f.allAuthMissing = true
        f.dmarcFail = true
        f.fromReplyToMismatch = true
        f.displayNameImpersonation = true
        f.containsCredentialRequest = true
        f.containsLoginLink = true
        f.linkDomainUnrelatedToSender = true
        f.hasHighRiskAttachment = true
        let result = engine.evaluate(f)
        XCTAssertLessThanOrEqual(result.baseScore, 100)
    }

    func testScoreClampedTo0() {
        var f = ThreatFeatures.clean
        f.userMarkedSafe = true
        f.senderFrequentlySafe = true
        f.authPassed = true
        let result = engine.evaluate(f)
        XCTAssertGreaterThanOrEqual(result.baseScore, 0)
    }

    // MARK: - Hard Floor Survives Trust

    func testHardFloorSurvivesTrustSignals() {
        var f = ThreatFeatures.clean
        f.hasHighRiskAttachment = true  // R160: +35, floor 85
        f.userMarkedSafe = true         // R203: -20
        f.senderFrequentlySafe = true   // R202: -8, R124: -10
        let result = engine.evaluate(f)
        XCTAssertGreaterThanOrEqual(result.hardFloor, 85)
    }
}
