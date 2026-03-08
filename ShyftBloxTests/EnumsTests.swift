import XCTest
@testable import ShyftBlox

final class EnumsTests: XCTestCase {

    // MARK: - TimeBucket bitmask
    func testTimeBucketBitmask() {
        XCTAssertEqual(TimeBucket.daytime.rawValue, 1)
        XCTAssertEqual(TimeBucket.evening.rawValue, 2)
        XCTAssertEqual(TimeBucket.weekend.rawValue, 4)
    }

    // MARK: - Weekday bitmask
    func testWeekdayBitmask() {
        XCTAssertEqual(Weekday.monday.rawValue, 1)
        XCTAssertEqual(Weekday.tuesday.rawValue, 2)
        XCTAssertEqual(Weekday.wednesday.rawValue, 4)
        XCTAssertEqual(Weekday.thursday.rawValue, 8)
        XCTAssertEqual(Weekday.friday.rawValue, 16)
        XCTAssertEqual(Weekday.saturday.rawValue, 32)
        XCTAssertEqual(Weekday.sunday.rawValue, 64)
    }

    func testWeekdayAllWeekdays() {
        let weekdays = Weekday.weekdays
        XCTAssertEqual(weekdays, 1 | 2 | 4 | 8 | 16) // 31
    }

    func testWeekdayAllDays() {
        let all = Weekday.allDays
        XCTAssertEqual(all, 127)
    }

    func testWeekdayWeekendOnly() {
        let weekend = Weekday.weekendDays
        XCTAssertEqual(weekend, 32 | 64) // 96
    }

    // MARK: - RunnerState
    func testRunnerStateIdle() {
        let state = RunnerState.idle
        XCTAssertTrue(state.isIdle)
        XCTAssertFalse(state.isRunning)
        XCTAssertFalse(state.isPaused)
    }

    // MARK: - CarryoverMode
    func testCarryoverModes() {
        XCTAssertEqual(CarryoverMode.none.description, "None")
        XCTAssertEqual(CarryoverMode.limited.description, "Limited")
        XCTAssertEqual(CarryoverMode.full.description, "Full")
    }

    // MARK: - Bucket mask helpers
    func testBucketMaskContains() {
        let mask = TimeBucket.daytime.rawValue | TimeBucket.evening.rawValue // 3
        XCTAssertTrue(TimeBucket.daytime.isIn(mask: mask))
        XCTAssertTrue(TimeBucket.evening.isIn(mask: mask))
        XCTAssertFalse(TimeBucket.weekend.isIn(mask: mask))
    }

    func testWeekdayMaskContains() {
        let mask = Weekday.monday.rawValue | Weekday.wednesday.rawValue | Weekday.friday.rawValue // 21
        XCTAssertTrue(Weekday.monday.isIn(mask: mask))
        XCTAssertFalse(Weekday.tuesday.isIn(mask: mask))
        XCTAssertTrue(Weekday.wednesday.isIn(mask: mask))
    }
}
