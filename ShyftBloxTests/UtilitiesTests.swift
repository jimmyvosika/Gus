import XCTest
import SwiftUI
@testable import ShyftBlox

final class UtilitiesTests: XCTestCase {

    // MARK: - Color from hex
    func testColorFromHex() {
        let color = Color(hex: "#2D7FF9")
        XCTAssertNotNil(color)
    }

    func testColorFromHexWithoutHash() {
        let color = Color(hex: "2D7FF9")
        XCTAssertNotNil(color)
    }

    // MARK: - Time formatting
    func testFormatCountdownMinutesAndSeconds() {
        XCTAssertEqual(TimeFormatting.countdown(seconds: 3661), "61:01")
        XCTAssertEqual(TimeFormatting.countdown(seconds: 300), "5:00")
        XCTAssertEqual(TimeFormatting.countdown(seconds: 59), "0:59")
        XCTAssertEqual(TimeFormatting.countdown(seconds: 0), "0:00")
    }

    func testFormatDurationHoursMinutes() {
        XCTAssertEqual(TimeFormatting.duration(minutes: 90), "1h 30m")
        XCTAssertEqual(TimeFormatting.duration(minutes: 60), "1h 0m")
        XCTAssertEqual(TimeFormatting.duration(minutes: 45), "45m")
        XCTAssertEqual(TimeFormatting.duration(minutes: 0), "0m")
    }

    func testFormatGoalProgress() {
        XCTAssertEqual(TimeFormatting.goalProgress(doneMinutes: 180, goalMinutes: 420), "3h 0m / 7h 0m")
    }

    // MARK: - Round to granularity
    func testRoundToGranularity() {
        XCTAssertEqual(TimeFormatting.roundToGranularity(minutes: 23, granularity: 5), 25)
        XCTAssertEqual(TimeFormatting.roundToGranularity(minutes: 20, granularity: 5), 20)
        XCTAssertEqual(TimeFormatting.roundToGranularity(minutes: 7, granularity: 15), 15)
    }

    // MARK: - Date extensions
    func testStartOfWeekMonday() {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5))!
        let startOfWeek = date.startOfWeek(using: cal)
        let components = cal.dateComponents([.year, .month, .day], from: startOfWeek)
        XCTAssertEqual(components.day, 2) // Monday March 2
    }

    // MARK: - Color distance
    func testRandomDistantHexReturnsValidHex() {
        let hex = Color.randomDistantHex(excluding: [])
        XCTAssertTrue(hex.hasPrefix("#"))
        XCTAssertEqual(hex.count, 7)
    }

    func testRandomDistantHexAvoidsExistingColors() {
        let existing = ["#FF0000", "#00FF00", "#0000FF"]
        let hex = Color.randomDistantHex(excluding: existing)
        XCTAssertTrue(hex.hasPrefix("#"))
        XCTAssertFalse(existing.contains(hex))
    }

    // MARK: - Project emoji
    func testRandomUnusedEmoji() {
        let used = ["💼", "📊"]
        let emoji = ProjectEmoji.randomUnused(excluding: used)
        XCTAssertFalse(used.contains(emoji))
        XCTAssertTrue(ProjectEmoji.all.contains(emoji))
    }

    func testRandomUnusedEmojiWhenAllUsed() {
        let emoji = ProjectEmoji.randomUnused(excluding: ProjectEmoji.all)
        XCTAssertFalse(emoji.isEmpty) // still returns something
    }

    func testEndOfWeek() {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5))!
        let endOfWeek = date.endOfWeek(using: cal)
        let components = cal.dateComponents([.year, .month, .day], from: endOfWeek)
        XCTAssertEqual(components.day, 8) // Sunday March 8, 23:59:59
    }
}
