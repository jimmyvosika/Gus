import Foundation

/// Manages 30-minute slot grids for project scheduling.
/// Each grid is a 42-byte Data blob: 7 days × 48 bits (one per half-hour slot).
/// Day 0 = Monday, Day 6 = Sunday.
/// Slot 0 = 00:00–00:30, Slot 47 = 23:30–24:00.
enum ScheduleService {

    static let slotsPerDay = 48
    static let daysPerWeek = 7
    static let totalSlots = slotsPerDay * daysPerWeek  // 336
    static let bytesNeeded = (totalSlots + 7) / 8       // 42

    // MARK: - Bit Helpers

    /// Check if a specific slot bit is set in data
    static func isSet(in data: Data, day: Int, slot: Int) -> Bool {
        guard day >= 0, day < daysPerWeek, slot >= 0, slot < slotsPerDay else { return false }
        guard data.count >= bytesNeeded else { return false }
        let index = day * slotsPerDay + slot
        let byteIndex = index / 8
        let bitIndex = index % 8
        return (data[byteIndex] >> bitIndex) & 1 == 1
    }

    /// Set or clear a specific slot bit in data
    static func setBit(in data: inout Data, day: Int, slot: Int, value: Bool) {
        guard day >= 0, day < daysPerWeek, slot >= 0, slot < slotsPerDay else { return }
        ensureSize(&data)
        let index = day * slotsPerDay + slot
        let byteIndex = index / 8
        let bitIndex = index % 8
        if value {
            data[byteIndex] |= (1 << bitIndex)
        } else {
            data[byteIndex] &= ~(1 << bitIndex)
        }
    }

    /// Ensure data has the correct minimum size
    static func ensureSize(_ data: inout Data) {
        if data.count < bytesNeeded {
            data.append(contentsOf: [UInt8](repeating: 0, count: bytesNeeded - data.count))
        }
    }

    /// Create an empty (all blocked) slot grid
    static func emptyGrid() -> Data {
        Data(repeating: 0, count: bytesNeeded)
    }

    // MARK: - Eligibility

    /// Check if the current time falls in an allowed slot
    static func isEligible(allowedSlots: Data, at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        let (day, slot) = slotIndex(for: date, calendar: calendar)
        return isSet(in: allowedSlots, day: day, slot: slot)
    }

    /// Get preference multiplier for scoring (mirrors BucketService behavior)
    static func preferenceMultiplier(
        allowedSlots: Data,
        preferredSlots: Data,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> Double {
        let (day, slot) = slotIndex(for: date, calendar: calendar)
        if !isSet(in: allowedSlots, day: day, slot: slot) {
            return 0.0 // Not allowed
        }
        if isSet(in: preferredSlots, day: day, slot: slot) {
            return 1.25 // Preferred
        }
        return 0.90 // Allowed but not preferred
    }

    /// Determine day (0=Mon..6=Sun) and slot (0..47) for a given Date
    static func slotIndex(for date: Date, calendar: Calendar = .current) -> (day: Int, slot: Int) {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let slot = hour * 2 + (minute >= 30 ? 1 : 0)

        // Calendar weekday: 1=Sun, 2=Mon, ..., 7=Sat
        // Our day index:    0=Mon, 1=Tue, ..., 6=Sun
        let calWeekday = calendar.component(.weekday, from: date)
        let day = (calWeekday + 5) % 7  // Sun(1)→6, Mon(2)→0, Tue(3)→1, etc.

        return (day, slot)
    }

    /// Count allowed days in a week from the slot grid (a day is "allowed" if it has any allowed slot)
    static func totalAllowedDaysInWeek(allowedSlots: Data) -> Int {
        var count = 0
        for day in 0..<daysPerWeek {
            for slot in 0..<slotsPerDay {
                if isSet(in: allowedSlots, day: day, slot: slot) {
                    count += 1
                    break
                }
            }
        }
        return count
    }

    /// Count remaining allowed days from a date through end of week
    static func allowedDaysLeft(
        allowedSlots: Data,
        from date: Date,
        calendar: Calendar = .current
    ) -> Int {
        let (startDay, _) = slotIndex(for: date, calendar: calendar)
        var count = 0
        for dayOffset in 0..<daysPerWeek {
            let day = (startDay + dayOffset) % daysPerWeek
            for slot in 0..<slotsPerDay {
                if isSet(in: allowedSlots, day: day, slot: slot) {
                    count += 1
                    break
                }
            }
        }
        return count
    }

    // MARK: - Migration from Bucket System

    /// Convert old dayMask + bucketMask + preferBucketMask to new slot-based Data
    static func convertFromBuckets(
        dayMask: Int,
        bucketMask: Int,
        preferBucketMask: Int
    ) -> (allowed: Data, preferred: Data) {
        var allowed = emptyGrid()
        var preferred = emptyGrid()

        // Map weekday enum rawValues to our day indices
        // Weekday rawValues: Mon=1, Tue=2, Wed=4, Thu=8, Fri=16, Sat=32, Sun=64
        let dayMapping: [(mask: Int, dayIndex: Int)] = [
            (1, 0),   // Monday
            (2, 1),   // Tuesday
            (4, 2),   // Wednesday
            (8, 3),   // Thursday
            (16, 4),  // Friday
            (32, 5),  // Saturday
            (64, 6),  // Sunday
        ]

        // Bucket slot ranges: Daytime = 9am-5pm (slots 18-33), Evening = 5pm-9am (slots 0-17 + 34-47), Weekend = all
        let daytimeSlots = 18..<34  // 9:00-17:00
        let eveningSlots = Array(0..<18) + Array(34..<48)  // 0:00-9:00 + 17:00-24:00
        let weekendSlots = 0..<48   // All day

        for (mask, dayIndex) in dayMapping {
            guard (dayMask & mask) != 0 else { continue }

            let isWeekend = dayIndex == 5 || dayIndex == 6  // Sat or Sun

            // Allowed slots
            if isWeekend {
                // Weekend bucket
                if (bucketMask & TimeBucket.weekend.rawValue) != 0 {
                    for slot in weekendSlots {
                        setBit(in: &allowed, day: dayIndex, slot: slot, value: true)
                    }
                }
                if (preferBucketMask & TimeBucket.weekend.rawValue) != 0 {
                    for slot in weekendSlots {
                        setBit(in: &preferred, day: dayIndex, slot: slot, value: true)
                    }
                }
            } else {
                // Daytime bucket
                if (bucketMask & TimeBucket.daytime.rawValue) != 0 {
                    for slot in daytimeSlots {
                        setBit(in: &allowed, day: dayIndex, slot: slot, value: true)
                    }
                }
                if (preferBucketMask & TimeBucket.daytime.rawValue) != 0 {
                    for slot in daytimeSlots {
                        setBit(in: &preferred, day: dayIndex, slot: slot, value: true)
                    }
                }

                // Evening bucket
                if (bucketMask & TimeBucket.evening.rawValue) != 0 {
                    for slot in eveningSlots {
                        setBit(in: &allowed, day: dayIndex, slot: slot, value: true)
                    }
                }
                if (preferBucketMask & TimeBucket.evening.rawValue) != 0 {
                    for slot in eveningSlots {
                        setBit(in: &preferred, day: dayIndex, slot: slot, value: true)
                    }
                }
            }
        }

        return (allowed, preferred)
    }

    // MARK: - Day Label Helpers

    static let dayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    static func timeLabel(for slot: Int) -> String {
        let hour = slot / 2
        let minute = slot % 2 == 0 ? "00" : "30"
        let h = hour % 12 == 0 ? 12 : hour % 12
        let ampm = hour < 12 ? "a" : "p"
        return "\(h):\(minute)\(ampm)"
    }

    static func hourLabel(for slot: Int) -> String {
        let hour = slot / 2
        if slot % 2 != 0 { return "" }
        let h = hour % 12 == 0 ? 12 : hour % 12
        let ampm = hour < 12 ? "a" : "p"
        return "\(h)\(ampm)"
    }
}
