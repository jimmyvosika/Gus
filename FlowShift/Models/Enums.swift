import Foundation

// MARK: - Time Bucket

enum TimeBucket: Int, CaseIterable, Codable, Sendable {
    case daytime = 1
    case evening = 2
    case weekend = 4

    var label: String {
        switch self {
        case .daytime: "Daytime"
        case .evening: "Evening"
        case .weekend: "Weekend"
        }
    }

    func isIn(mask: Int) -> Bool {
        (mask & rawValue) != 0
    }

    /// All buckets combined mask
    static let allMask = 7 // 1|2|4
}

// MARK: - Weekday

enum Weekday: Int, CaseIterable, Codable, Sendable {
    case monday    = 1
    case tuesday   = 2
    case wednesday = 4
    case thursday  = 8
    case friday    = 16
    case saturday  = 32
    case sunday    = 64

    var label: String {
        switch self {
        case .monday:    "Mon"
        case .tuesday:   "Tue"
        case .wednesday: "Wed"
        case .thursday:  "Thu"
        case .friday:    "Fri"
        case .saturday:  "Sat"
        case .sunday:    "Sun"
        }
    }

    func isIn(mask: Int) -> Bool {
        (mask & rawValue) != 0
    }

    /// Mon-Fri mask
    static let weekdays = 1 | 2 | 4 | 8 | 16 // 31

    /// Sat-Sun mask
    static let weekendDays = 32 | 64 // 96

    /// All days mask
    static let allDays = 127

    /// Convert Foundation Calendar weekday (1=Sun..7=Sat) to Weekday
    static func from(calendarWeekday: Int) -> Weekday? {
        switch calendarWeekday {
        case 1: .sunday
        case 2: .monday
        case 3: .tuesday
        case 4: .wednesday
        case 5: .thursday
        case 6: .friday
        case 7: .saturday
        default: nil
        }
    }
}

// MARK: - Runner State

enum RunnerState: Equatable, Sendable {
    case idle
    case running(projectID: UUID, startedAt: Date, remainingSeconds: Int)
    case paused(projectID: UUID, remainingSeconds: Int)

    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    var currentProjectID: UUID? {
        switch self {
        case .idle: nil
        case .running(let id, _, _): id
        case .paused(let id, _): id
        }
    }

    var remainingSeconds: Int? {
        switch self {
        case .idle: nil
        case .running(_, _, let s): s
        case .paused(_, let s): s
        }
    }
}

// MARK: - Enforcement Mode

enum EnforcementMode: String, Codable, CaseIterable, Sendable {
    case hard
    case soft

    var label: String {
        switch self {
        case .hard: "Hard (strict buckets)"
        case .soft: "Soft (prefer buckets)"
        }
    }
}

// MARK: - Carryover Mode

enum CarryoverMode: String, Codable, CaseIterable, Sendable {
    case none
    case limited
    case full

    var description: String {
        switch self {
        case .none: "None"
        case .limited: "Limited"
        case .full: "Full"
        }
    }
}

// MARK: - Queue Item Status

enum QueueItemStatus: String, Codable, CaseIterable, Sendable {
    case queued
    case active
    case done
    case skipped
}

// MARK: - Weekend Definition

enum WeekendDefinition: Int, Codable, CaseIterable, Sendable {
    case saturdaySunday = 0
    case fridayEveningToSunday = 1

    var label: String {
        switch self {
        case .saturdaySunday: "Sat–Sun"
        case .fridayEveningToSunday: "Fri evening–Sun"
        }
    }
}

// MARK: - Task Filter

enum TaskFilter: String, CaseIterable, Sendable {
    case active
    case snoozed
    case waitingOn
    case completed
    case all

    var label: String {
        switch self {
        case .active: "Active"
        case .snoozed: "Snoozed"
        case .waitingOn: "Waiting"
        case .completed: "Completed"
        case .all: "All"
        }
    }
}

// MARK: - Default Project Colors

enum ProjectColor {
    static let blue    = "#2D7FF9" // ShopJimmy
    static let green   = "#29C07F" // TrueFood
    static let magenta = "#E44BD8" // BrightPink
    static let amber   = "#F6B73C" // Cleaning
    static let violet  = "#8B6CFF" // Rammy

    static let defaults = [blue, green, magenta, amber, violet]
}
