import XCTest
@testable import Gus

final class TimelineEventTypeTests: XCTestCase {
    func testAllCasesHaveRawValues() {
        for eventType in TimelineEventType.allCases {
            let raw = eventType.rawValue
            XCTAssertEqual(TimelineEventType(rawValue: raw), eventType, "Round-trip failed for \(raw)")
        }
    }

    func testLegacyMapping() {
        XCTAssertEqual(TimelineEventType.fromLegacy(.text), .text)
        XCTAssertEqual(TimelineEventType.fromLegacy(.summary), .summary)
        XCTAssertEqual(TimelineEventType.fromLegacy(.question), .question)
        XCTAssertEqual(TimelineEventType.fromLegacy(.status), .status)
        XCTAssertEqual(TimelineEventType.fromLegacy(.artifact), .artifact)
        XCTAssertEqual(TimelineEventType.fromLegacy(.error), .error)
        XCTAssertEqual(TimelineEventType.fromLegacy(.plan), .plan)
        XCTAssertEqual(TimelineEventType.fromLegacy(.verification), .verification)
    }

    func testIsCollapsibleByDefault() {
        XCTAssertTrue(TimelineEventType.councilStart.isCollapsibleByDefault)
        XCTAssertTrue(TimelineEventType.councilProposal.isCollapsibleByDefault)
        XCTAssertTrue(TimelineEventType.councilCritique.isCollapsibleByDefault)
        XCTAssertTrue(TimelineEventType.councilVote.isCollapsibleByDefault)
        XCTAssertFalse(TimelineEventType.councilDecision.isCollapsibleByDefault)
        XCTAssertFalse(TimelineEventType.stepStart.isCollapsibleByDefault)
        XCTAssertFalse(TimelineEventType.userMessage.isCollapsibleByDefault)
    }
}
