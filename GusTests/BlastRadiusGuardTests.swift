import XCTest
@testable import Gus

final class BlastRadiusGuardTests: XCTestCase {

    func testMatchTargetRawValues() {
        XCTAssertEqual(BlastRadiusMatchTarget.command.rawValue, "command")
        XCTAssertEqual(BlastRadiusMatchTarget.filePath.rawValue, "filePath")
        XCTAssertEqual(BlastRadiusMatchTarget.argument.rawValue, "argument")
    }

    func testPatternDecodingFromJSON() throws {
        let json = """
        {"pattern": "rm\\\\s+-rf", "matchTarget": "command", "score": 4, "reason": "Recursive delete"}
        """.data(using: .utf8)!
        let pattern = try JSONDecoder().decode(BlastRadiusPattern.self, from: json)
        XCTAssertEqual(pattern.pattern, "rm\\s+-rf")
        XCTAssertEqual(pattern.matchTarget, .command)
        XCTAssertEqual(pattern.score, 4)
        XCTAssertEqual(pattern.reason, "Recursive delete")
    }

    func testLoadDefaultPatterns() {
        let guard_ = BlastRadiusGuard()
        XCTAssertGreaterThan(guard_.patterns.count, 0)
        let hasRmRf = guard_.patterns.contains { $0.pattern.contains("rm") && $0.score >= 4 }
        XCTAssertTrue(hasRmRf)
    }

    // MARK: - Layer 1 Static Evaluation

    func testEvaluateCommandRmRfScores4() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "rm -rf ./build", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 4)
        XCTAssertTrue(result.reason.contains("Recursive delete"))
    }

    func testEvaluateCommandRmRfRootScores5() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "rm -rf /tmp/important", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 5)
    }

    func testEvaluateFilePathEnvScores4() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "cat", filePaths: ["/home/user/.env"], arguments: [])
        XCTAssertEqual(result.score, 4)
    }

    func testEvaluateGitPushScores3() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "git push origin feature-branch", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 3)
    }

    func testEvaluateForcePushMainScores5() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "git push --force origin main", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 5)
    }

    func testEvaluateSafeCommandScores0() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "ls -la", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 0)
    }

    func testEvaluateMultipleMatchesReturnsHighest() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "git push --force origin main", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 5)
    }

    func testEvaluateCaseInsensitive() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "RM -RF /tmp", filePaths: [], arguments: [])
        XCTAssertGreaterThanOrEqual(result.score, 4)
    }

    // MARK: - Layer 2 Response Parsing

    func testParseLayer2ResponseValidJSON() {
        let guard_ = BlastRadiusGuard()
        let json = """
        {"score": 2, "reason": "node_modules is recreatable"}
        """
        let result = guard_.parseLayer2Response(json, fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 2)
        XCTAssertEqual(result.reason, "node_modules is recreatable")
        XCTAssertTrue(result.isLayer2Override)
    }

    func testParseLayer2ResponseInvalidJSONFallsBack() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.parseLayer2Response("not json at all", fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 4)
        XCTAssertEqual(result.reason, "Recursive delete")
        XCTAssertFalse(result.isLayer2Override)
    }

    func testParseLayer2ResponseRegexFallback() {
        let guard_ = BlastRadiusGuard()
        let messy = """
        I think the score should be {"score": 3, "reason": "moderate risk"} based on analysis
        """
        let result = guard_.parseLayer2Response(messy, fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 3)
        XCTAssertTrue(result.isLayer2Override)
    }

    func testParseLayer2ResponseScoreOutOfRangeClamps() {
        let guard_ = BlastRadiusGuard()
        let json = """
        {"score": 8, "reason": "very dangerous"}
        """
        let result = guard_.parseLayer2Response(json, fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 5)
    }

    // MARK: - CircuitBreaker highRisk

    func testCircuitBreakerHighRiskTripsOnSingleFailure() {
        let cb = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10)
        XCTAssertFalse(cb.isTripped)

        cb.recordFailure(highRisk: true)
        XCTAssertTrue(cb.isTripped)
    }

    func testCircuitBreakerNormalFailureDoesNotTripImmediately() {
        let cb = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10)
        cb.recordFailure()
        XCTAssertFalse(cb.isTripped) // 1 of 10 is not > 50%
    }

    func testCircuitBreakerHighRiskDefaultIsFalse() {
        let cb = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10)
        cb.recordFailure() // highRisk defaults to false
        XCTAssertFalse(cb.isTripped)
    }
}
