import Foundation

enum BucketService {

    // MARK: - Bucket time boundaries
    static let daytimeStart = 9  // 09:00
    static let daytimeEnd = 17   // 17:00

    /// Determine which Weekday the given date falls on
    static func weekday(for date: Date, calendar: Calendar = .current) -> Weekday? {
        let calWeekday = calendar.component(.weekday, from: date)
        return Weekday.from(calendarWeekday: calWeekday)
    }

    /// Determine the current time bucket
    static func currentBucket(
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday,
        calendar: Calendar = .current
    ) -> TimeBucket {
        let hour = calendar.component(.hour, from: date)
        guard let day = weekday(for: date, calendar: calendar) else { return .daytime }

        // Check if this is a weekend bucket
        let isWeekendDay: Bool
        switch weekendDefinition {
        case .saturdaySunday:
            isWeekendDay = (day == .saturday || day == .sunday)
        case .fridayEveningToSunday:
            if day == .saturday || day == .sunday {
                isWeekendDay = true
            } else if day == .friday && hour >= daytimeEnd {
                isWeekendDay = true
            } else {
                isWeekendDay = false
            }
        }

        if isWeekendDay {
            return .weekend
        }

        // Weekday bucket by time
        if hour >= daytimeStart && hour < daytimeEnd {
            return .daytime
        } else {
            return .evening
        }
    }

    /// Check if a project is eligible right now given its day and bucket masks
    static func isEligible(
        dayMask: Int,
        bucketMask: Int,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday,
        calendar: Calendar = .current
    ) -> Bool {
        guard let day = weekday(for: date, calendar: calendar) else { return false }
        let bucket = currentBucket(at: date, weekendDefinition: weekendDefinition, calendar: calendar)

        let dayAllowed = day.isIn(mask: dayMask)
        let bucketAllowed = bucket.isIn(mask: bucketMask)

        return dayAllowed && bucketAllowed
    }

    /// Compute bucket preference multiplier for scoring
    static func bucketPreferenceMultiplier(
        bucketMask: Int,
        preferBucketMask: Int,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday,
        calendar: Calendar = .current
    ) -> Double {
        let bucket = currentBucket(at: date, weekendDefinition: weekendDefinition, calendar: calendar)

        if !bucket.isIn(mask: bucketMask) {
            return 0.0 // Not allowed
        }
        if bucket.isIn(mask: preferBucketMask) {
            return 1.25 // Preferred
        }
        return 0.90 // Allowed but not preferred
    }

    /// Count total allowed days in a full week for a given day mask
    static func totalAllowedDaysInWeek(dayMask: Int) -> Int {
        Weekday.allCases.filter { $0.isIn(mask: dayMask) }.count
    }

    /// Count remaining allowed days from a date through end of week
    static func allowedDaysLeft(
        dayMask: Int,
        from date: Date,
        weekStartDay: Int = 2,
        calendar: Calendar = .current
    ) -> Int {
        var cal = calendar
        cal.firstWeekday = weekStartDay
        let endOfWeek = date.endOfWeek(using: cal)

        var count = 0
        var current = date
        while current <= endOfWeek {
            if let day = weekday(for: current, calendar: cal), day.isIn(mask: dayMask) {
                count += 1
            }
            current = cal.date(byAdding: .day, value: 1, to: current) ?? endOfWeek.addingTimeInterval(1)
        }
        return count
    }
}
