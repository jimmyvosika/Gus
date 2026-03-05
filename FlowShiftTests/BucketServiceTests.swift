import XCTest
@testable import FlowShift

final class BucketServiceTests: XCTestCase {

    // MARK: - Weekday detection
    func testWeekdayFromDate() {
        let cal = Calendar.current
        // 2026-03-05 is Thursday
        let thursday = cal.date(from: DateComponents(year: 2026, month: 3, day: 5))!
        XCTAssertEqual(BucketService.weekday(for: thursday), .thursday)

        // 2026-03-07 is Saturday
        let saturday = cal.date(from: DateComponents(year: 2026, month: 3, day: 7))!
        XCTAssertEqual(BucketService.weekday(for: saturday), .saturday)
    }

    // MARK: - Bucket detection (Sat-Sun weekend)
    func testDaytimeBucket() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .saturdaySunday)
        XCTAssertEqual(bucket, .daytime)
    }

    func testEveningBucket() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 19))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .saturdaySunday)
        XCTAssertEqual(bucket, .evening)
    }

    func testWeekendBucketSaturdaySunday() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 14))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .saturdaySunday)
        XCTAssertEqual(bucket, .weekend)
    }

    // MARK: - Bucket detection (Fri evening weekend)
    func testFridayEveningIsWeekend() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 6, hour: 18))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .fridayEveningToSunday)
        XCTAssertEqual(bucket, .weekend)
    }

    func testFridayDaytimeIsNotWeekend() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 6, hour: 14))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .fridayEveningToSunday)
        XCTAssertEqual(bucket, .daytime)
    }

    func testSundayEveningIsStillWeekend() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 21))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .fridayEveningToSunday)
        XCTAssertEqual(bucket, .weekend)
    }

    // MARK: - Eligibility check
    func testProjectEligibleInCurrentBucket() {
        let bucketMask = TimeBucket.daytime.rawValue | TimeBucket.evening.rawValue
        let dayMask = Weekday.weekdays
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let eligible = BucketService.isEligible(
            dayMask: dayMask, bucketMask: bucketMask,
            at: date, weekendDefinition: .saturdaySunday
        )
        XCTAssertTrue(eligible)
    }

    func testProjectNotEligibleWrongDay() {
        let dayMask = Weekday.weekdays
        let bucketMask = TimeBucket.allMask
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 10))!
        let eligible = BucketService.isEligible(
            dayMask: dayMask, bucketMask: bucketMask,
            at: date, weekendDefinition: .saturdaySunday
        )
        XCTAssertFalse(eligible)
    }

    func testProjectNotEligibleWrongBucket() {
        let dayMask = Weekday.allDays
        let bucketMask = TimeBucket.weekend.rawValue
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let eligible = BucketService.isEligible(
            dayMask: dayMask, bucketMask: bucketMask,
            at: date, weekendDefinition: .saturdaySunday
        )
        XCTAssertFalse(eligible)
    }

    // MARK: - Bucket preference multiplier
    func testPreferredBucketMultiplier() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let mult = BucketService.bucketPreferenceMultiplier(
            bucketMask: TimeBucket.allMask,
            preferBucketMask: TimeBucket.daytime.rawValue,
            at: date, weekendDefinition: .saturdaySunday
        )
        XCTAssertEqual(mult, 1.25)
    }

    func testAllowedButNotPreferredMultiplier() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let mult = BucketService.bucketPreferenceMultiplier(
            bucketMask: TimeBucket.allMask,
            preferBucketMask: TimeBucket.evening.rawValue,
            at: date, weekendDefinition: .saturdaySunday
        )
        XCTAssertEqual(mult, 0.90)
    }

    func testNotAllowedMultiplier() {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let mult = BucketService.bucketPreferenceMultiplier(
            bucketMask: TimeBucket.evening.rawValue,
            preferBucketMask: 0,
            at: date, weekendDefinition: .saturdaySunday
        )
        XCTAssertEqual(mult, 0.0)
    }
}
