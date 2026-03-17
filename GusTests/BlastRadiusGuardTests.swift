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
}
