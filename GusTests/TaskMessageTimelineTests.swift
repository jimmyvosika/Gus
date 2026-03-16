import XCTest
import SwiftData
@testable import Gus

final class TaskMessageTimelineTests: XCTestCase {
    func testNewPropertiesHaveDefaults() {
        let msg = TaskMessage(taskID: UUID(), content: "test")
        XCTAssertEqual(msg.personalityID, "")
        XCTAssertEqual(msg.personalityName, "")
        XCTAssertEqual(msg.personalityEmoji, "")
        XCTAssertEqual(msg.personalityCategory, "")
        XCTAssertEqual(msg.timelineEventTypeRaw, "text")
        XCTAssertNil(msg.parentMessageID)
        XCTAssertNil(msg.councilSessionID)
        XCTAssertEqual(msg.expandedContent, "")
        XCTAssertEqual(msg.isCollapsible, false)
        XCTAssertEqual(msg.councilScore, 0.0)
        XCTAssertEqual(msg.councilRoundCount, 0)
        XCTAssertEqual(msg.artifactType, "")
        XCTAssertEqual(msg.artifactFileSize, 0)
    }

    func testResolvedTimelineEventType() {
        let msg = TaskMessage(taskID: UUID(), content: "test")

        // Default: falls back to legacy .text
        XCTAssertEqual(msg.resolvedEventType, .text)

        // Set timeline event type explicitly
        msg.timelineEventTypeRaw = TimelineEventType.councilDecision.rawValue
        XCTAssertEqual(msg.resolvedEventType, .councilDecision)

        // Legacy mapping when timeline is "text"
        msg.timelineEventTypeRaw = "text"
        msg.messageTypeRaw = TaskMessageType.question.rawValue
        XCTAssertEqual(msg.resolvedEventType, .question)
    }

    func testPersonalityCategoryMatchesEnum() {
        let msg = TaskMessage(taskID: UUID(), content: "test")
        msg.personalityCategory = PersonalityCategory.research.rawValue
        XCTAssertEqual(PersonalityCategory(rawValue: msg.personalityCategory), .research)
    }
}
