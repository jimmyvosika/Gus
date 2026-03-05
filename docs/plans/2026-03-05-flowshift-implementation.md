# FlowShift Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Build FlowShift, a macOS menu bar app for weekly project commitment tracking with live focus timer.

**Architecture:** Pure SwiftData + MVVM. Services (`@Observable`) handle business logic (Planner scoring, Runner state machine, Week rollover, Bucket detection). SwiftUI views bind to ViewModels. MenuBarExtra is the primary UI surface; main window has 4 tabs; floating widget shows countdown.

**Tech Stack:** Swift, SwiftUI, SwiftData, XCTest, macOS 15+, XcodeGen for project generation.

---

## Task 1: Project Scaffolding

**Files:**
- Create: `project.yml`
- Create: `FlowShift/FlowShiftApp.swift` (minimal placeholder)
- Create: `FlowShift/Info.plist`
- Create: `FlowShiftTests/FlowShiftTests.swift` (placeholder)

**Step 1: Install XcodeGen if needed**

Run: `brew list xcodegen 2>/dev/null || brew install xcodegen`
Expected: xcodegen available

**Step 2: Create directory structure**

```bash
mkdir -p FlowShift/{Models,Services,ViewModels,Views/{MenuBar,MainWindow,Widget},Utilities,Resources}
mkdir -p FlowShiftTests
```

**Step 3: Create project.yml**

```yaml
name: FlowShift
options:
  bundleIdPrefix: com.flowshift
  deploymentTarget:
    macOS: "15.0"
  xcodeVersion: "16.0"
  generateEmptyDirectories: true
settings:
  base:
    SWIFT_VERSION: "6.0"
    MACOSX_DEPLOYMENT_TARGET: "15.0"
targets:
  FlowShift:
    type: application
    platform: macOS
    sources:
      - FlowShift
    settings:
      base:
        INFOPLIST_FILE: FlowShift/Info.plist
        PRODUCT_BUNDLE_IDENTIFIER: com.flowshift.app
        CODE_SIGN_STYLE: Automatic
        PRODUCT_NAME: FlowShift
        COMBINE_HIDPI_IMAGES: YES
        LD_RUNPATH_SEARCH_PATHS: "$(inherited) @executable_path/../Frameworks"
    info:
      path: FlowShift/Info.plist
      properties:
        LSUIElement: true
        CFBundleName: FlowShift
        CFBundleDisplayName: FlowShift
        CFBundleShortVersionString: "1.0.0"
        CFBundleVersion: "1"
        LSMinimumSystemVersion: "15.0"
  FlowShiftTests:
    type: bundle.unit-test
    platform: macOS
    sources:
      - FlowShiftTests
    dependencies:
      - target: FlowShift
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.flowshift.tests
        TEST_HOST: "$(BUILT_PRODUCTS_DIR)/FlowShift.app/Contents/MacOS/FlowShift"
        BUNDLE_LOADER: "$(TEST_HOST)"
```

**Step 4: Create Info.plist**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>LSUIElement</key>
    <true/>
    <key>CFBundleName</key>
    <string>FlowShift</string>
    <key>CFBundleDisplayName</key>
    <string>FlowShift</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
</dict>
</plist>
```

**Step 5: Create minimal FlowShiftApp.swift**

```swift
import SwiftUI
import SwiftData

@main
struct FlowShiftApp: App {
    var body: some Scene {
        MenuBarExtra("FlowShift", systemImage: "circle.fill") {
            Text("FlowShift is running")
            Divider()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
```

**Step 6: Create placeholder test**

```swift
import XCTest
@testable import FlowShift

final class FlowShiftTests: XCTestCase {
    func testPlaceholder() {
        XCTAssertTrue(true, "Project compiles and tests run")
    }
}
```

**Step 7: Generate Xcode project and verify build**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodegen generate
xcodebuild -project FlowShift.xcodeproj -scheme FlowShift -destination 'platform=macOS' build
```
Expected: BUILD SUCCEEDED

**Step 8: Run tests**

```bash
xcodebuild -project FlowShift.xcodeproj -scheme FlowShiftTests -destination 'platform=macOS' test
```
Expected: Test Suite passed

**Step 9: Initialize git and commit**

```bash
git init
echo ".DS_Store\nbuild/\n*.xcodeproj/xcuserdata/\n*.xcodeproj/project.xcworkspace/xcuserdata/\nDerivedData/" > .gitignore
git add -A
git commit -m "feat: scaffold FlowShift Xcode project with MenuBarExtra"
```

---

## Task 2: Enums & Constants

**Files:**
- Create: `FlowShift/Models/Enums.swift`
- Create: `FlowShiftTests/EnumsTests.swift`

**Step 1: Write enum tests**

```swift
import XCTest
@testable import FlowShift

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
```

**Step 2: Run tests to verify they fail**

Run: `xcodebuild -project FlowShift.xcodeproj -scheme FlowShiftTests -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: FAIL — types not defined

**Step 3: Implement Enums.swift**

```swift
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

// MARK: - Default Project Colors

enum ProjectColor {
    static let blue    = "#2D7FF9" // ShopJimmy
    static let green   = "#29C07F" // TrueFood
    static let magenta = "#E44BD8" // BrightPink
    static let amber   = "#F6B73C" // Cleaning
    static let violet  = "#8B6CFF" // Rammy

    static let defaults = [blue, green, magenta, amber, violet]
}
```

**Step 4: Run tests to verify they pass**

Run: `xcodebuild -project FlowShift.xcodeproj -scheme FlowShiftTests -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: Test Suite passed

**Step 5: Commit**

```bash
git add FlowShift/Models/Enums.swift FlowShiftTests/EnumsTests.swift
git commit -m "feat: add all enum types, bitmasks, and constants"
```

---

## Task 3: SwiftData Models

**Files:**
- Create: `FlowShift/Models/Project.swift`
- Create: `FlowShift/Models/ProjectRules.swift`
- Create: `FlowShift/Models/Week.swift`
- Create: `FlowShift/Models/WeeklyOverride.swift`
- Create: `FlowShift/Models/Session.swift`
- Create: `FlowShift/Models/PlanQueueItem.swift`
- Create: `FlowShiftTests/ModelsTests.swift`

**Step 1: Write model tests**

```swift
import XCTest
import SwiftData
@testable import FlowShift

final class ModelsTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
            configurations: config
        )
        context = ModelContext(container)
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    func testCreateProject() {
        let project = Project(
            name: "TestProject",
            colorHex: "#FF0000",
            weeklyGoalMinutes: 420
        )
        context.insert(project)
        try! context.save()

        let descriptor = FetchDescriptor<Project>()
        let projects = try! context.fetch(descriptor)
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(projects.first?.name, "TestProject")
        XCTAssertEqual(projects.first?.weeklyGoalMinutes, 420)
        XCTAssertTrue(projects.first?.isActive ?? false)
        XCTAssertTrue(projects.first?.allowOverGoal ?? false)
    }

    func testProjectDefaultBlockSizes() {
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        XCTAssertEqual(project.minBlockMinutes, 30)
        XCTAssertEqual(project.preferredBlockMinutes, 60)
        XCTAssertEqual(project.maxBlockMinutes, 120)
        XCTAssertEqual(project.priorityBoost, 1.0)
    }

    func testProjectRulesRelationship() {
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        let rules = ProjectRules(
            dayMask: Weekday.weekdays,
            bucketMask: TimeBucket.daytime.rawValue,
            project: project
        )
        context.insert(project)
        context.insert(rules)
        try! context.save()

        let descriptor = FetchDescriptor<Project>()
        let fetched = try! context.fetch(descriptor)
        XCTAssertNotNil(fetched.first?.rules)
        XCTAssertEqual(fetched.first?.rules?.dayMask, Weekday.weekdays)
    }

    func testCreateSession() {
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        context.insert(project)

        let session = Session(
            project: project,
            startTimestamp: Date(),
            endTimestamp: Date().addingTimeInterval(3600),
            activeSeconds: 3400,
            pausedSeconds: 200
        )
        context.insert(session)
        try! context.save()

        XCTAssertEqual(project.sessions?.count, 1)
        XCTAssertEqual(session.activeSeconds, 3400)
        XCTAssertEqual(session.pausedSeconds, 200)
    }

    func testWeekAndOverride() {
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start)!
        let week = Week(startDate: start, endDate: end)
        context.insert(week)

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        context.insert(project)

        let override = WeeklyOverride(
            week: week,
            project: project,
            carryoverMinutes: 30
        )
        context.insert(override)
        try! context.save()

        XCTAssertEqual(week.overrides?.count, 1)
        XCTAssertEqual(override.carryoverMinutes, 30)
        XCTAssertNil(override.adjustedGoalMinutes)
    }
}
```

**Step 2: Run tests to verify they fail**

Run: `xcodebuild -project FlowShift.xcodeproj -scheme FlowShiftTests -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: FAIL — model types not defined

**Step 3: Implement Project.swift**

```swift
import Foundation
import SwiftData

@Model
final class Project {
    var id: UUID
    var name: String
    var colorHex: String
    var isActive: Bool
    var weeklyGoalMinutes: Int
    var allowOverGoal: Bool
    var minBlockMinutes: Int
    var preferredBlockMinutes: Int
    var maxBlockMinutes: Int
    var priorityBoost: Double
    var createdAt: Date
    var updatedAt: Date

    @Relationship(inverse: \ProjectRules.project)
    var rules: ProjectRules?

    @Relationship(deleteRule: .cascade, inverse: \Session.project)
    var sessions: [Session]?

    init(
        name: String,
        colorHex: String,
        weeklyGoalMinutes: Int,
        isActive: Bool = true,
        allowOverGoal: Bool = true,
        minBlockMinutes: Int = 30,
        preferredBlockMinutes: Int = 60,
        maxBlockMinutes: Int = 120,
        priorityBoost: Double = 1.0
    ) {
        self.id = UUID()
        self.name = name
        self.colorHex = colorHex
        self.weeklyGoalMinutes = weeklyGoalMinutes
        self.isActive = isActive
        self.allowOverGoal = allowOverGoal
        self.minBlockMinutes = minBlockMinutes
        self.preferredBlockMinutes = preferredBlockMinutes
        self.maxBlockMinutes = maxBlockMinutes
        self.priorityBoost = priorityBoost
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
```

**Step 4: Implement ProjectRules.swift**

```swift
import Foundation
import SwiftData

@Model
final class ProjectRules {
    var dayMask: Int
    var bucketMask: Int
    var preferBucketMask: Int
    var weekendPreferenceWeight: Double
    var enforcementModeRaw: String

    var project: Project?

    var enforcementMode: EnforcementMode {
        get { EnforcementMode(rawValue: enforcementModeRaw) ?? .hard }
        set { enforcementModeRaw = newValue.rawValue }
    }

    init(
        dayMask: Int,
        bucketMask: Int,
        project: Project,
        preferBucketMask: Int = 0,
        weekendPreferenceWeight: Double = 1.0,
        enforcementMode: EnforcementMode = .hard
    ) {
        self.dayMask = dayMask
        self.bucketMask = bucketMask
        self.preferBucketMask = preferBucketMask
        self.weekendPreferenceWeight = weekendPreferenceWeight
        self.enforcementModeRaw = enforcementMode.rawValue
        self.project = project
    }
}
```

**Step 5: Implement Session.swift**

```swift
import Foundation
import SwiftData

@Model
final class Session {
    var project: Project?
    var startTimestamp: Date
    var endTimestamp: Date
    var activeSeconds: Int
    var pausedSeconds: Int
    var note: String?
    var createdAt: Date

    init(
        project: Project,
        startTimestamp: Date,
        endTimestamp: Date,
        activeSeconds: Int,
        pausedSeconds: Int = 0,
        note: String? = nil
    ) {
        self.project = project
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.activeSeconds = activeSeconds
        self.pausedSeconds = pausedSeconds
        self.note = note
        self.createdAt = Date()
    }
}
```

**Step 6: Implement Week.swift**

```swift
import Foundation
import SwiftData

@Model
final class Week {
    var startDate: Date
    var endDate: Date
    var isCleared: Bool
    var clearedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \WeeklyOverride.week)
    var overrides: [WeeklyOverride]?

    init(startDate: Date, endDate: Date) {
        self.startDate = startDate
        self.endDate = endDate
        self.isCleared = false
        self.clearedAt = nil
    }
}
```

**Step 7: Implement WeeklyOverride.swift**

```swift
import Foundation
import SwiftData

@Model
final class WeeklyOverride {
    var week: Week?
    var project: Project?
    var carryoverMinutes: Int
    var adjustedGoalMinutes: Int?

    init(
        week: Week,
        project: Project,
        carryoverMinutes: Int = 0,
        adjustedGoalMinutes: Int? = nil
    ) {
        self.week = week
        self.project = project
        self.carryoverMinutes = carryoverMinutes
        self.adjustedGoalMinutes = adjustedGoalMinutes
    }
}
```

**Step 8: Implement PlanQueueItem.swift**

```swift
import Foundation
import SwiftData

@Model
final class PlanQueueItem {
    var week: Week?
    var project: Project?
    var suggestedMinutes: Int
    var bucket: Int
    var statusRaw: String
    var createdAt: Date

    var status: QueueItemStatus {
        get { QueueItemStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }

    init(
        week: Week,
        project: Project,
        suggestedMinutes: Int,
        bucket: Int,
        status: QueueItemStatus = .queued
    ) {
        self.week = week
        self.project = project
        self.suggestedMinutes = suggestedMinutes
        self.bucket = bucket
        self.statusRaw = status.rawValue
        self.createdAt = Date()
    }
}
```

**Step 9: Run tests to verify they pass**

Run: `xcodebuild -project FlowShift.xcodeproj -scheme FlowShiftTests -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: Test Suite passed

**Step 10: Commit**

```bash
git add FlowShift/Models/ FlowShiftTests/ModelsTests.swift
git commit -m "feat: add all SwiftData models with relationships"
```

---

## Task 4: Utility Extensions

**Files:**
- Create: `FlowShift/Utilities/ColorExtensions.swift`
- Create: `FlowShift/Utilities/TimeFormatting.swift`
- Create: `FlowShift/Utilities/DateExtensions.swift`
- Create: `FlowShiftTests/UtilitiesTests.swift`

**Step 1: Write utility tests**

```swift
import XCTest
import SwiftUI
@testable import FlowShift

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

    // MARK: - Date extensions
    func testStartOfWeekMonday() {
        // 2026-03-05 is a Thursday
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5))!
        let startOfWeek = date.startOfWeek(using: cal)
        let components = cal.dateComponents([.year, .month, .day], from: startOfWeek)
        XCTAssertEqual(components.day, 2) // Monday March 2
    }

    func testEndOfWeek() {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5))!
        let endOfWeek = date.endOfWeek(using: cal)
        let components = cal.dateComponents([.year, .month, .day], from: endOfWeek)
        XCTAssertEqual(components.day, 9) // Sunday March 8, 23:59:59
    }

    // MARK: - Round to granularity
    func testRoundToGranularity() {
        XCTAssertEqual(TimeFormatting.roundToGranularity(minutes: 23, granularity: 5), 25)
        XCTAssertEqual(TimeFormatting.roundToGranularity(minutes: 20, granularity: 5), 20)
        XCTAssertEqual(TimeFormatting.roundToGranularity(minutes: 7, granularity: 15), 15)
    }
}
```

**Step 2: Run tests to verify they fail**

Run: `xcodebuild test ...`
Expected: FAIL

**Step 3: Implement ColorExtensions.swift**

```swift
import SwiftUI

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let scanner = Scanner(string: hex)
        var rgbValue: UInt64 = 0
        scanner.scanHexInt64(&rgbValue)

        let r = Double((rgbValue & 0xFF0000) >> 16) / 255.0
        let g = Double((rgbValue & 0x00FF00) >> 8) / 255.0
        let b = Double(rgbValue & 0x0000FF) / 255.0

        self.init(red: r, green: g, blue: b)
    }
}
```

**Step 4: Implement TimeFormatting.swift**

```swift
import Foundation

enum TimeFormatting {
    /// Format seconds as "m:ss" countdown
    static func countdown(seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return "\(mins):\(String(format: "%02d", secs))"
    }

    /// Format minutes as "Xh Ym" or "Ym" if under 1 hour
    static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let mins = minutes % 60
        if hours > 0 {
            return "\(hours)h \(mins)m"
        }
        return "\(mins)m"
    }

    /// Format "done / goal" progress
    static func goalProgress(doneMinutes: Int, goalMinutes: Int) -> String {
        "\(duration(minutes: doneMinutes)) / \(duration(minutes: goalMinutes))"
    }

    /// Round minutes up to nearest granularity
    static func roundToGranularity(minutes: Int, granularity: Int) -> Int {
        guard granularity > 0 else { return minutes }
        return ((minutes + granularity - 1) / granularity) * granularity
    }
}
```

**Step 5: Implement DateExtensions.swift**

```swift
import Foundation

extension Date {
    /// Start of the week containing this date
    func startOfWeek(using calendar: Calendar = .current) -> Date {
        var cal = calendar
        let components = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: self)
        return cal.date(from: components) ?? self
    }

    /// End of the week (Sunday 23:59:59) containing this date
    func endOfWeek(using calendar: Calendar = .current) -> Date {
        let start = startOfWeek(using: calendar)
        var components = DateComponents()
        components.day = 7
        components.second = -1
        return calendar.date(byAdding: components, to: start) ?? self
    }
}
```

**Step 6: Run tests to verify they pass**

Expected: Test Suite passed

**Step 7: Commit**

```bash
git add FlowShift/Utilities/ FlowShiftTests/UtilitiesTests.swift
git commit -m "feat: add utility extensions for color, time formatting, dates"
```

---

## Task 5: BucketService

**Files:**
- Create: `FlowShift/Services/BucketService.swift`
- Create: `FlowShiftTests/BucketServiceTests.swift`

**Step 1: Write BucketService tests**

```swift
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
        // Thursday 10:00 AM
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .saturdaySunday)
        XCTAssertEqual(bucket, .daytime)
    }

    func testEveningBucket() {
        let cal = Calendar.current
        // Thursday 19:00
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 19))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .saturdaySunday)
        XCTAssertEqual(bucket, .evening)
    }

    func testWeekendBucketSaturdaySunday() {
        let cal = Calendar.current
        // Saturday 14:00
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 14))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .saturdaySunday)
        XCTAssertEqual(bucket, .weekend)
    }

    // MARK: - Bucket detection (Fri evening weekend)
    func testFridayEveningIsWeekend() {
        let cal = Calendar.current
        // Friday 18:00 with extended weekend definition
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 6, hour: 18))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .fridayEveningToSunday)
        XCTAssertEqual(bucket, .weekend)
    }

    func testFridayDaytimeIsNotWeekend() {
        let cal = Calendar.current
        // Friday 14:00 — still daytime even with extended weekend
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 6, hour: 14))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .fridayEveningToSunday)
        XCTAssertEqual(bucket, .daytime)
    }

    func testSundayEveningIsStillWeekend() {
        let cal = Calendar.current
        // Sunday 21:00
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 21))!
        let bucket = BucketService.currentBucket(at: date, weekendDefinition: .fridayEveningToSunday)
        XCTAssertEqual(bucket, .weekend)
    }

    // MARK: - Eligibility check
    func testProjectEligibleInCurrentBucket() {
        let bucketMask = TimeBucket.daytime.rawValue | TimeBucket.evening.rawValue // 3
        let dayMask = Weekday.weekdays // Mon-Fri
        let cal = Calendar.current
        // Thursday 10:00
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let eligible = BucketService.isEligible(
            dayMask: dayMask,
            bucketMask: bucketMask,
            at: date,
            weekendDefinition: .saturdaySunday
        )
        XCTAssertTrue(eligible)
    }

    func testProjectNotEligibleWrongDay() {
        let dayMask = Weekday.weekdays // Mon-Fri only
        let bucketMask = TimeBucket.allMask
        let cal = Calendar.current
        // Saturday 10:00
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 10))!
        let eligible = BucketService.isEligible(
            dayMask: dayMask,
            bucketMask: bucketMask,
            at: date,
            weekendDefinition: .saturdaySunday
        )
        XCTAssertFalse(eligible)
    }

    func testProjectNotEligibleWrongBucket() {
        let dayMask = Weekday.allDays
        let bucketMask = TimeBucket.weekend.rawValue // weekend only
        let cal = Calendar.current
        // Thursday 10:00 (daytime)
        let date = cal.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 10))!
        let eligible = BucketService.isEligible(
            dayMask: dayMask,
            bucketMask: bucketMask,
            at: date,
            weekendDefinition: .saturdaySunday
        )
        XCTAssertFalse(eligible)
    }
}
```

**Step 2: Run tests to verify they fail**

Expected: FAIL

**Step 3: Implement BucketService.swift**

```swift
import Foundation

enum BucketService {

    // MARK: - Bucket time boundaries
    static let daytimeStart = 9  // 09:00
    static let daytimeEnd = 17   // 17:00
    static let eveningEnd = 23   // 23:30 (simplified to 23 for hour check)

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
```

**Step 4: Run tests to verify they pass**

Expected: Test Suite passed

**Step 5: Commit**

```bash
git add FlowShift/Services/BucketService.swift FlowShiftTests/BucketServiceTests.swift
git commit -m "feat: add BucketService with bucket detection and eligibility"
```

---

## Task 6: WeekService

**Files:**
- Create: `FlowShift/Services/WeekService.swift`
- Create: `FlowShiftTests/WeekServiceTests.swift`

**Step 1: Write WeekService tests**

```swift
import XCTest
import SwiftData
@testable import FlowShift

final class WeekServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
            configurations: config
        )
        context = ModelContext(container)
    }

    func testGetOrCreateWeekCreatesNew() {
        let service = WeekService(modelContext: context)
        let week = service.getOrCreateCurrentWeek()
        XCTAssertNotNil(week)
        XCTAssertFalse(week.isCleared)
    }

    func testGetOrCreateWeekReturnsSameWeek() {
        let service = WeekService(modelContext: context)
        let week1 = service.getOrCreateCurrentWeek()
        let week2 = service.getOrCreateCurrentWeek()
        XCTAssertEqual(week1.startDate, week2.startDate)
    }

    func testComputeShortfall() {
        let service = WeekService(modelContext: context)

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)

        let week = service.getOrCreateCurrentWeek()

        // Log 300 minutes of work (5 hours)
        let session = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(18000),
            activeSeconds: 18000 // 300 min
        )
        context.insert(session)
        try! context.save()

        let shortfall = service.computeShortfall(for: project, in: week)
        XCTAssertEqual(shortfall, 120) // 420 - 300 = 120 minutes
    }

    func testComputeMinutesLogged() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add two sessions
        let s1 = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(3600),
            activeSeconds: 3600
        )
        let s2 = Session(
            project: project,
            startTimestamp: week.startDate.addingTimeInterval(7200),
            endTimestamp: week.startDate.addingTimeInterval(10800),
            activeSeconds: 3600
        )
        context.insert(s1)
        context.insert(s2)
        try! context.save()

        let logged = service.minutesLogged(for: project, in: week)
        XCTAssertEqual(logged, 120) // 7200 seconds = 120 minutes
    }

    func testClearWeek() {
        let service = WeekService(modelContext: context)
        let week = service.getOrCreateCurrentWeek()

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)

        let override = WeeklyOverride(week: week, project: project, carryoverMinutes: 60)
        context.insert(override)
        try! context.save()

        service.clearWeek(week)

        XCTAssertTrue(week.isCleared)
        XCTAssertNotNil(week.clearedAt)
        XCTAssertEqual(override.carryoverMinutes, 0)
    }
}
```

**Step 2: Run tests to verify they fail**

Expected: FAIL

**Step 3: Implement WeekService.swift**

```swift
import Foundation
import SwiftData

@Observable
final class WeekService {
    private let modelContext: ModelContext
    var weekStartDay: Int // Calendar weekday: 1=Sun, 2=Mon, etc.

    init(modelContext: ModelContext, weekStartDay: Int = 2) {
        self.modelContext = modelContext
        self.weekStartDay = weekStartDay
    }

    /// Get or create the Week record for the current calendar week
    func getOrCreateCurrentWeek(at date: Date = Date()) -> Week {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay

        let weekStart = date.startOfWeek(using: cal)
        let weekEnd = date.endOfWeek(using: cal)

        // Try to find existing week
        let descriptor = FetchDescriptor<Week>(
            predicate: #Predicate { $0.startDate == weekStart }
        )
        if let existing = try? modelContext.fetch(descriptor).first {
            return existing
        }

        // Create new week
        let week = Week(startDate: weekStart, endDate: weekEnd)
        modelContext.insert(week)
        try? modelContext.save()
        return week
    }

    /// Total minutes logged for a project in a given week
    func minutesLogged(for project: Project, in week: Week) -> Int {
        let start = week.startDate
        let end = week.endDate
        let projectID = project.id

        let descriptor = FetchDescriptor<Session>(
            predicate: #Predicate<Session> {
                $0.project?.id == projectID &&
                $0.startTimestamp >= start &&
                $0.startTimestamp <= end
            }
        )

        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        let totalSeconds = sessions.reduce(0) { $0 + $1.activeSeconds }
        return totalSeconds / 60
    }

    /// Effective goal for a project in a week (base + carryover + adjusted)
    func effectiveGoal(for project: Project, in week: Week) -> Int {
        let base = project.weeklyGoalMinutes
        let overrides = week.overrides ?? []
        let override = overrides.first { $0.project?.id == project.id }

        let carryover = override?.carryoverMinutes ?? 0
        let adjusted = override?.adjustedGoalMinutes ?? 0

        return base + carryover + adjusted
    }

    /// Remaining minutes for a project in a week
    func remainingMinutes(for project: Project, in week: Week) -> Int {
        let goal = effectiveGoal(for: project, in: week)
        let done = minutesLogged(for: project, in: week)
        return max(0, goal - done)
    }

    /// Compute shortfall at end of week
    func computeShortfall(for project: Project, in week: Week) -> Int {
        let goal = effectiveGoal(for: project, in: week)
        let done = minutesLogged(for: project, in: week)
        return max(0, goal - done)
    }

    /// Perform week rollover: compute carryover and create new week
    func rolloverWeek(
        from oldWeek: Week,
        projects: [Project],
        carryoverMode: CarryoverMode,
        carryoverLimitMinutes: Int = 120
    ) -> Week {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay
        let newStart = cal.date(byAdding: .day, value: 1, to: oldWeek.endDate) ?? Date()
        let newWeek = Week(
            startDate: newStart.startOfWeek(using: cal),
            endDate: newStart.endOfWeek(using: cal)
        )
        modelContext.insert(newWeek)

        for project in projects where project.isActive {
            let shortfall = computeShortfall(for: project, in: oldWeek)
            let carryover: Int
            switch carryoverMode {
            case .none: carryover = 0
            case .full: carryover = shortfall
            case .limited: carryover = min(shortfall, carryoverLimitMinutes)
            }

            if carryover > 0 {
                let override = WeeklyOverride(
                    week: newWeek,
                    project: project,
                    carryoverMinutes: carryover
                )
                modelContext.insert(override)
            }
        }

        try? modelContext.save()
        return newWeek
    }

    /// Clear carryover for a week
    func clearWeek(_ week: Week) {
        week.isCleared = true
        week.clearedAt = Date()
        for override in (week.overrides ?? []) {
            override.carryoverMinutes = 0
            override.adjustedGoalMinutes = nil
        }
        try? modelContext.save()
    }
}
```

**Step 4: Run tests to verify they pass**

Expected: Test Suite passed

**Step 5: Commit**

```bash
git add FlowShift/Services/WeekService.swift FlowShiftTests/WeekServiceTests.swift
git commit -m "feat: add WeekService with rollover, carryover, and clear logic"
```

---

## Task 7: RunnerService

**Files:**
- Create: `FlowShift/Services/RunnerService.swift`
- Create: `FlowShiftTests/RunnerServiceTests.swift`

**Step 1: Write RunnerService tests**

```swift
import XCTest
import SwiftData
@testable import FlowShift

final class RunnerServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var project: Project!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
            configurations: config
        )
        context = ModelContext(container)
        project = Project(name: "Test", colorHex: "#FF0000", weeklyGoalMinutes: 420)
        context.insert(project)
        try! context.save()
    }

    func testInitialStateIsIdle() {
        let runner = RunnerService(modelContext: context)
        XCTAssertTrue(runner.state.isIdle)
    }

    func testStartBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)

        XCTAssertTrue(runner.state.isRunning)
        XCTAssertEqual(runner.state.currentProjectID, project.id)
        XCTAssertEqual(runner.state.remainingSeconds, 3600)
    }

    func testPauseBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.pause()

        XCTAssertTrue(runner.state.isPaused)
        XCTAssertEqual(runner.state.currentProjectID, project.id)
        // remainingSeconds should be close to 3600 (just started)
        XCTAssertGreaterThan(runner.state.remainingSeconds ?? 0, 3500)
    }

    func testResumeBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.pause()
        runner.resume()

        XCTAssertTrue(runner.state.isRunning)
    }

    func testExtendBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        let initialRemaining = runner.state.remainingSeconds ?? 0
        runner.extend(minutes: 10)

        let newRemaining = runner.state.remainingSeconds ?? 0
        XCTAssertEqual(newRemaining, initialRemaining + 600)
    }

    func testExtendWhilePaused() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.pause()
        let pausedRemaining = runner.state.remainingSeconds ?? 0
        runner.extend(minutes: 15)

        XCTAssertTrue(runner.state.isPaused)
        XCTAssertEqual(runner.state.remainingSeconds, pausedRemaining + 900)
    }

    func testFinishCreatesSession() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)

        // Simulate some time passing
        Thread.sleep(forTimeInterval: 0.1)

        runner.finish()

        XCTAssertTrue(runner.state.isIdle)

        let descriptor = FetchDescriptor<Session>()
        let sessions = try! context.fetch(descriptor)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.project?.id, project.id)
        XCTAssertGreaterThan(sessions.first?.activeSeconds ?? 0, 0)
    }

    func testFinishWithPauseTracksTime() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        Thread.sleep(forTimeInterval: 0.1)
        runner.pause()
        Thread.sleep(forTimeInterval: 0.1)
        runner.resume()
        Thread.sleep(forTimeInterval: 0.1)
        runner.finish()

        let descriptor = FetchDescriptor<Session>()
        let sessions = try! context.fetch(descriptor)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertGreaterThan(sessions.first?.pausedSeconds ?? 0, 0)
    }

    func testCannotPauseWhenIdle() {
        let runner = RunnerService(modelContext: context)
        runner.pause() // Should be no-op
        XCTAssertTrue(runner.state.isIdle)
    }

    func testCannotStartWhenRunning() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        let project2 = Project(name: "Other", colorHex: "#00F", weeklyGoalMinutes: 100)
        context.insert(project2)
        runner.start(project: project2, durationMinutes: 30) // Should be no-op
        XCTAssertEqual(runner.state.currentProjectID, project.id) // Still original
    }
}
```

**Step 2: Run tests to verify they fail**

Expected: FAIL

**Step 3: Implement RunnerService.swift**

```swift
import Foundation
import SwiftData
import Combine

@Observable
final class RunnerService {
    private(set) var state: RunnerState = .idle
    private let modelContext: ModelContext

    // Tracking for session logging
    private var blockStartedAt: Date?
    private var totalPausedSeconds: Int = 0
    private var pauseStartedAt: Date?
    private var currentProject: Project?

    // Timer
    private var timer: AnyCancellable?
    private var targetEnd: Date?

    // Alerts
    private(set) var fiveMinuteWarningFired = false
    private(set) var blockCompleted = false

    // Quick note for current block
    var currentNote: String = ""

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Actions

    func start(project: Project, durationMinutes: Int) {
        guard state.isIdle else { return }

        let remaining = durationMinutes * 60
        blockStartedAt = Date()
        totalPausedSeconds = 0
        pauseStartedAt = nil
        currentProject = project
        fiveMinuteWarningFired = false
        blockCompleted = false
        currentNote = ""

        targetEnd = Date().addingTimeInterval(TimeInterval(remaining))
        state = .running(
            projectID: project.id,
            startedAt: Date(),
            remainingSeconds: remaining
        )
        startTimer()
    }

    func pause() {
        guard case .running(let projectID, _, let remaining) = state else { return }
        stopTimer()
        pauseStartedAt = Date()

        // Compute actual remaining from target end
        let actualRemaining = max(0, Int(targetEnd?.timeIntervalSinceNow ?? Double(remaining)))
        state = .paused(projectID: projectID, remainingSeconds: actualRemaining)
    }

    func resume() {
        guard case .paused(let projectID, let remaining) = state else { return }

        // Track paused duration
        if let pauseStart = pauseStartedAt {
            totalPausedSeconds += Int(Date().timeIntervalSince(pauseStart))
            pauseStartedAt = nil
        }

        targetEnd = Date().addingTimeInterval(TimeInterval(remaining))
        state = .running(
            projectID: projectID,
            startedAt: blockStartedAt ?? Date(),
            remainingSeconds: remaining
        )
        startTimer()
    }

    func extend(minutes: Int) {
        let additionalSeconds = minutes * 60

        switch state {
        case .running(let projectID, let startedAt, _):
            targetEnd = targetEnd?.addingTimeInterval(TimeInterval(additionalSeconds))
            let newRemaining = max(0, Int(targetEnd?.timeIntervalSinceNow ?? 0))
            blockCompleted = false
            state = .running(projectID: projectID, startedAt: startedAt, remainingSeconds: newRemaining)

        case .paused(let projectID, let remaining):
            let newRemaining = remaining + additionalSeconds
            blockCompleted = false
            state = .paused(projectID: projectID, remainingSeconds: newRemaining)

        case .idle:
            break
        }
    }

    func finish() {
        guard let project = currentProject, let startedAt = blockStartedAt else {
            state = .idle
            return
        }

        // Account for any ongoing pause
        if let pauseStart = pauseStartedAt {
            totalPausedSeconds += Int(Date().timeIntervalSince(pauseStart))
            pauseStartedAt = nil
        }

        stopTimer()

        let endTime = Date()
        let totalElapsed = Int(endTime.timeIntervalSince(startedAt))
        let activeSeconds = max(0, totalElapsed - totalPausedSeconds)

        let session = Session(
            project: project,
            startTimestamp: startedAt,
            endTimestamp: endTime,
            activeSeconds: activeSeconds,
            pausedSeconds: totalPausedSeconds,
            note: currentNote.isEmpty ? nil : currentNote
        )
        modelContext.insert(session)
        try? modelContext.save()

        // Reset
        currentProject = nil
        blockStartedAt = nil
        totalPausedSeconds = 0
        targetEnd = nil
        fiveMinuteWarningFired = false
        blockCompleted = false
        currentNote = ""
        state = .idle
    }

    /// Finish current and start new project
    func switchTo(project: Project, durationMinutes: Int) {
        if !state.isIdle {
            finish()
        }
        start(project: project, durationMinutes: durationMinutes)
    }

    // MARK: - Timer

    private func startTimer() {
        timer = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        guard case .running(let projectID, let startedAt, _) = state,
              let end = targetEnd else { return }

        let remaining = max(0, Int(end.timeIntervalSinceNow))

        // 5-minute warning
        if remaining <= 300 && remaining > 0 && !fiveMinuteWarningFired {
            fiveMinuteWarningFired = true
            // Notification will be triggered by ViewModel observing this
        }

        // Block completed
        if remaining <= 0 && !blockCompleted {
            blockCompleted = true
            stopTimer()
        }

        state = .running(projectID: projectID, startedAt: startedAt, remainingSeconds: remaining)
    }
}
```

**Step 4: Run tests to verify they pass**

Expected: Test Suite passed

**Step 5: Commit**

```bash
git add FlowShift/Services/RunnerService.swift FlowShiftTests/RunnerServiceTests.swift
git commit -m "feat: add RunnerService with state machine, timer, and session logging"
```

---

## Task 8: PlannerService

**Files:**
- Create: `FlowShift/Services/PlannerService.swift`
- Create: `FlowShiftTests/PlannerServiceTests.swift`

**Step 1: Write PlannerService tests**

```swift
import XCTest
import SwiftData
@testable import FlowShift

final class PlannerServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var weekService: WeekService!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
            configurations: config
        )
        context = ModelContext(container)
        weekService = WeekService(modelContext: context)
    }

    private func makeProject(
        name: String,
        goalMinutes: Int,
        dayMask: Int = Weekday.allDays,
        bucketMask: Int = TimeBucket.allMask,
        preferBucketMask: Int = 0
    ) -> Project {
        let project = Project(name: name, colorHex: "#000", weeklyGoalMinutes: goalMinutes)
        context.insert(project)
        let rules = ProjectRules(
            dayMask: dayMask,
            bucketMask: bucketMask,
            project: project,
            preferBucketMask: preferBucketMask
        )
        context.insert(rules)
        try! context.save()
        return project
    }

    func testScoreHigherForMoreUrgentProject() {
        let urgent = makeProject(name: "Urgent", goalMinutes: 420) // 7h, no work done
        let relaxed = makeProject(name: "Relaxed", goalMinutes: 60)  // 1h, no work done

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let week = weekService.getOrCreateCurrentWeek()

        let urgentScore = planner.computeScore(for: urgent, in: week)
        let relaxedScore = planner.computeScore(for: relaxed, in: week)

        XCTAssertGreaterThan(urgentScore, relaxedScore)
    }

    func testCompletedProjectIneligible() {
        let project = makeProject(name: "Done", goalMinutes: 60)
        project.allowOverGoal = false

        // Log full goal
        let week = weekService.getOrCreateCurrentWeek()
        let session = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(3600),
            activeSeconds: 3600
        )
        context.insert(session)
        try! context.save()

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let suggestion = planner.computeSuggestion(for: project, in: week)
        XCTAssertNil(suggestion)
    }

    func testQueueGeneration() {
        let _ = makeProject(name: "A", goalMinutes: 420)
        let _ = makeProject(name: "B", goalMinutes: 300)
        let _ = makeProject(name: "C", goalMinutes: 180)

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let queue = planner.generateQueue(maxItems: 5)
        XCTAssertGreaterThan(queue.count, 0)
        XCTAssertLessThanOrEqual(queue.count, 5)
    }

    func testBlockDurationSelection() {
        let project = makeProject(name: "Test", goalMinutes: 420)
        project.preferredBlockMinutes = 60
        project.minBlockMinutes = 30
        project.maxBlockMinutes = 120

        let duration = PlannerService.selectBlockDuration(
            preferred: project.preferredBlockMinutes,
            min: project.minBlockMinutes,
            max: project.maxBlockMinutes,
            remaining: 420
        )
        XCTAssertEqual(duration, 60) // preferred fits
    }

    func testBlockDurationWhenRemainingSmall() {
        let duration = PlannerService.selectBlockDuration(
            preferred: 60,
            min: 30,
            max: 120,
            remaining: 45
        )
        XCTAssertEqual(duration, 45) // remaining > min, use remaining
    }

    func testBlockDurationWhenRemainingTiny() {
        let duration = PlannerService.selectBlockDuration(
            preferred: 60,
            min: 30,
            max: 120,
            remaining: 20
        )
        XCTAssertEqual(duration, 30) // remaining < min, use min
    }

    func testNextSuggestion() {
        let _ = makeProject(name: "TopPriority", goalMinutes: 600)

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let next = planner.nextSuggestion()
        XCTAssertNotNil(next)
        XCTAssertEqual(next?.projectName, "TopPriority")
    }
}
```

**Step 2: Run tests to verify they fail**

Expected: FAIL

**Step 3: Implement PlannerService.swift**

```swift
import Foundation
import SwiftData

/// A single suggestion in the queue
struct BlockSuggestion: Identifiable {
    let id = UUID()
    let projectID: UUID
    let projectName: String
    let projectColorHex: String
    let durationMinutes: Int
    let score: Double
}

@Observable
final class PlannerService {
    private let modelContext: ModelContext
    private let weekService: WeekService

    var currentQueue: [BlockSuggestion] = []
    var nextBlock: BlockSuggestion?

    init(modelContext: ModelContext, weekService: WeekService) {
        self.modelContext = modelContext
        self.weekService = weekService
    }

    // MARK: - Scoring

    func computeScore(
        for project: Project,
        in week: Week,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> Double {
        guard let rules = project.rules else { return 0 }

        // Bucket eligibility
        let bucketMult = BucketService.bucketPreferenceMultiplier(
            bucketMask: rules.bucketMask,
            preferBucketMask: rules.preferBucketMask,
            at: date,
            weekendDefinition: weekendDefinition
        )
        if bucketMult == 0 { return 0 }

        // Day eligibility
        if let day = BucketService.weekday(for: date),
           !day.isIn(mask: rules.dayMask) {
            return 0
        }

        let remaining = Double(weekService.remainingMinutes(for: project, in: week))
        let allowedDays = Double(max(1, BucketService.allowedDaysLeft(dayMask: rules.dayMask, from: date)))

        // Urgency
        let urgency = remaining / allowedDays

        // Staleness
        let staleness = computeStaleness(for: project)

        // Base score
        var score = (urgency * 1.0) + (staleness * 30.0) + (remaining > 0 ? 10.0 : 0.0)
        score *= project.priorityBoost
        score *= bucketMult

        // Penalize completed projects heavily
        if remaining <= 0 {
            if !project.allowOverGoal {
                return 0
            }
            score *= 0.1
        }

        return score
    }

    private func computeStaleness(for project: Project) -> Double {
        let sessions = project.sessions ?? []
        guard let lastSession = sessions.max(by: { $0.endTimestamp < $1.endTimestamp }) else {
            return 1.0 // Never worked on = max staleness
        }
        let hoursSince = min(72, Date().timeIntervalSince(lastSession.endTimestamp) / 3600)
        return min(1.0, hoursSince / 24.0)
    }

    /// Compute a suggestion for a single project (nil if ineligible)
    func computeSuggestion(
        for project: Project,
        in week: Week,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> BlockSuggestion? {
        let score = computeScore(for: project, in: week, at: date, weekendDefinition: weekendDefinition)
        guard score > 0 else { return nil }

        let remaining = weekService.remainingMinutes(for: project, in: week)
        let duration = Self.selectBlockDuration(
            preferred: project.preferredBlockMinutes,
            min: project.minBlockMinutes,
            max: project.maxBlockMinutes,
            remaining: remaining
        )

        return BlockSuggestion(
            projectID: project.id,
            projectName: project.name,
            projectColorHex: project.colorHex,
            durationMinutes: duration,
            score: score
        )
    }

    // MARK: - Block Duration

    static func selectBlockDuration(
        preferred: Int,
        min minBlock: Int,
        max maxBlock: Int,
        remaining: Int,
        granularity: Int = 5
    ) -> Int {
        var duration = preferred
        duration = Swift.max(minBlock, Swift.min(maxBlock, duration))

        if remaining < preferred && remaining > 0 {
            duration = Swift.max(minBlock, TimeFormatting.roundToGranularity(minutes: remaining, granularity: granularity))
        }

        return duration
    }

    // MARK: - Queue Generation

    func generateQueue(
        maxItems: Int = 5,
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> [BlockSuggestion] {
        let week = weekService.getOrCreateCurrentWeek(at: date)
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive }
        )
        let projects = (try? modelContext.fetch(descriptor)) ?? []

        // Track simulated remaining per project
        var simulatedRemaining: [UUID: Int] = [:]
        for p in projects {
            simulatedRemaining[p.id] = weekService.remainingMinutes(for: p, in: week)
        }

        var queue: [BlockSuggestion] = []

        for _ in 0..<maxItems {
            // Score all projects with current simulated remaining
            var best: (project: Project, suggestion: BlockSuggestion)?

            for project in projects {
                guard let remaining = simulatedRemaining[project.id], remaining > 0 || project.allowOverGoal else {
                    continue
                }

                if let suggestion = computeSuggestion(for: project, in: week, at: date, weekendDefinition: weekendDefinition) {
                    if best == nil || suggestion.score > best!.suggestion.score {
                        best = (project, suggestion)
                    }
                }
            }

            guard let chosen = best else { break }

            queue.append(chosen.suggestion)

            // Subtract duration from simulated remaining
            let newRemaining = (simulatedRemaining[chosen.project.id] ?? 0) - chosen.suggestion.durationMinutes
            simulatedRemaining[chosen.project.id] = max(0, newRemaining)
        }

        return queue
    }

    /// Get the next suggested block
    func nextSuggestion(
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) -> BlockSuggestion? {
        let queue = generateQueue(maxItems: 1, at: date, weekendDefinition: weekendDefinition)
        return queue.first
    }

    /// Refresh the queue and next block
    func refresh(
        at date: Date = Date(),
        weekendDefinition: WeekendDefinition = .fridayEveningToSunday
    ) {
        currentQueue = generateQueue(maxItems: 7, at: date, weekendDefinition: weekendDefinition)
        nextBlock = currentQueue.first
    }
}
```

**Step 4: Run tests to verify they pass**

Expected: Test Suite passed

**Step 5: Commit**

```bash
git add FlowShift/Services/PlannerService.swift FlowShiftTests/PlannerServiceTests.swift
git commit -m "feat: add PlannerService with scoring algorithm and queue generation"
```

---

## Task 9: App Entry + Menu Bar UI

**Files:**
- Modify: `FlowShift/FlowShiftApp.swift`
- Create: `FlowShift/ViewModels/MenuBarViewModel.swift`
- Create: `FlowShift/Views/MenuBar/MenuBarView.swift`

**Step 1: Implement MenuBarViewModel.swift**

```swift
import Foundation
import SwiftData
import UserNotifications

@Observable
final class MenuBarViewModel {
    let runner: RunnerService
    let planner: PlannerService
    let weekService: WeekService
    private let modelContext: ModelContext

    var showingNoteField = false

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.weekService = WeekService(modelContext: modelContext)
        self.runner = RunnerService(modelContext: modelContext)
        self.planner = PlannerService(modelContext: modelContext, weekService: weekService)
    }

    // MARK: - Computed properties

    var menuBarTitle: String {
        switch runner.state {
        case .idle:
            return "FlowShift"
        case .running(_, _, let remaining):
            let name = currentProjectName ?? "Working"
            return "\(name) | \(TimeFormatting.countdown(seconds: remaining))"
        case .paused(_, let remaining):
            let name = currentProjectName ?? "Paused"
            return "\(name) | \(TimeFormatting.countdown(seconds: remaining))"
        }
    }

    var menuBarIcon: String {
        switch runner.state {
        case .idle: "circle"
        case .running: "circle.fill"
        case .paused: "pause.circle.fill"
        }
    }

    var currentProjectName: String? {
        guard let id = runner.state.currentProjectID else { return nil }
        return fetchProject(id: id)?.name
    }

    var currentProjectColor: String? {
        guard let id = runner.state.currentProjectID else { return nil }
        return fetchProject(id: id)?.colorHex
    }

    var allProjects: [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Actions

    func startBlock(project: Project, durationMinutes: Int? = nil) {
        let duration = durationMinutes ?? project.preferredBlockMinutes
        runner.start(project: project, durationMinutes: duration)
        planner.refresh()
    }

    func startNextSuggestion() {
        guard let suggestion = planner.nextBlock,
              let project = fetchProject(id: suggestion.projectID) else { return }
        runner.start(project: project, durationMinutes: suggestion.durationMinutes)
        planner.refresh()
    }

    func pauseResume() {
        if runner.state.isRunning {
            runner.pause()
        } else if runner.state.isPaused {
            runner.resume()
        }
    }

    func extend(minutes: Int) {
        runner.extend(minutes: minutes)
    }

    func finishBlock() {
        runner.finish()
        planner.refresh()
    }

    func switchProject(_ project: Project) {
        let duration = project.preferredBlockMinutes
        runner.switchTo(project: project, durationMinutes: duration)
        planner.refresh()
    }

    func refreshSuggestions() {
        planner.refresh()
    }

    // MARK: - Notifications

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func sendFiveMinuteWarning() {
        let content = UNMutableNotificationContent()
        content.title = "FlowShift"
        content.body = "5 minutes remaining on \(currentProjectName ?? "current block")"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "fiveMinWarning",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Helpers

    private func fetchProject(id: UUID) -> Project? {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }
}
```

**Step 2: Implement MenuBarView.swift**

```swift
import SwiftUI
import SwiftData

struct MenuBarView: View {
    @Bindable var viewModel: MenuBarViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Current block header
            if !viewModel.runner.state.isIdle {
                currentBlockSection
                Divider()
            }

            // Controls
            if viewModel.runner.state.isRunning || viewModel.runner.state.isPaused {
                controlsSection
                Divider()
            }

            // Next suggestion
            if let next = viewModel.planner.nextBlock, viewModel.runner.state.isIdle {
                nextSuggestionSection(next)
                Divider()
            }

            // Switch project
            projectSwitchSection
            Divider()

            // Footer
            footerSection
        }
        .frame(width: 280)
        .padding(.vertical, 4)
    }

    // MARK: - Sections

    private var currentBlockSection: some View {
        HStack {
            Circle()
                .fill(Color(hex: viewModel.currentProjectColor ?? "#888"))
                .frame(width: 10, height: 10)
            Text(viewModel.currentProjectName ?? "Working")
                .font(.headline)
            Spacer()
            Text(TimeFormatting.countdown(seconds: viewModel.runner.state.remainingSeconds ?? 0))
                .font(.system(.title2, design: .monospaced))
                .foregroundStyle(viewModel.runner.blockCompleted ? .red : .primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: viewModel.pauseResume) {
                Label(
                    viewModel.runner.state.isRunning ? "Pause" : "Resume",
                    systemImage: viewModel.runner.state.isRunning ? "pause" : "play"
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            HStack(spacing: 8) {
                Button("+10m") { viewModel.extend(minutes: 10) }
                Button("+15m") { viewModel.extend(minutes: 15) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Button(action: viewModel.finishBlock) {
                Label("Finish & Log", systemImage: "checkmark.circle")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Button(action: { viewModel.showingNoteField.toggle() }) {
                Label("Quick Note...", systemImage: "note.text")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            if viewModel.showingNoteField {
                TextField("Note", text: Bindable(viewModel.runner).currentNote)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
        }
    }

    private func nextSuggestionSection(_ suggestion: BlockSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Suggested next:")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)

            Button(action: viewModel.startNextSuggestion) {
                HStack {
                    Circle()
                        .fill(Color(hex: suggestion.projectColorHex))
                        .frame(width: 8, height: 8)
                    Text(suggestion.projectName)
                    Text("(\(TimeFormatting.duration(minutes: suggestion.durationMinutes)))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .padding(.vertical, 4)
    }

    private var projectSwitchSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(viewModel.runner.state.isIdle ? "Start:" : "Switch to:")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)

            ForEach(viewModel.allProjects, id: \.id) { project in
                Button(action: {
                    if viewModel.runner.state.isIdle {
                        viewModel.startBlock(project: project)
                    } else {
                        viewModel.switchProject(project)
                    }
                }) {
                    HStack {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 8, height: 8)
                        Text(project.name)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
            }
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button("Open FlowShift") {
                NSApp.activate(ignoringOtherApps: true)
                if let window = NSApp.windows.first(where: { $0.title == "FlowShift" }) {
                    window.makeKeyAndOrderFront(nil)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }
}
```

**Step 3: Update FlowShiftApp.swift**

```swift
import SwiftUI
import SwiftData

@main
struct FlowShiftApp: App {
    let container: ModelContainer

    @State private var menuBarViewModel: MenuBarViewModel?

    init() {
        do {
            container = try ModelContainer(
                for: Project.self, ProjectRules.self, Week.self,
                     WeeklyOverride.self, Session.self, PlanQueueItem.self
            )
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        MenuBarExtra {
            if let vm = menuBarViewModel {
                MenuBarView(viewModel: vm)
            } else {
                Text("Loading...")
                    .onAppear {
                        let context = container.mainContext
                        menuBarViewModel = MenuBarViewModel(modelContext: context)
                        menuBarViewModel?.requestNotificationPermission()
                        menuBarViewModel?.refreshSuggestions()
                    }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: menuBarViewModel?.menuBarIcon ?? "circle")
                Text(menuBarViewModel?.menuBarTitle ?? "FlowShift")
            }
        }
        .menuBarExtraStyle(.window)

        Window("FlowShift", id: "main") {
            Text("Main window coming in Task 10")
                .frame(width: 600, height: 400)
        }
    }
}
```

**Step 4: Build to verify compilation**

```bash
xcodebuild -project FlowShift.xcodeproj -scheme FlowShift -destination 'platform=macOS' build
```
Expected: BUILD SUCCEEDED

**Step 5: Commit**

```bash
git add FlowShift/FlowShiftApp.swift FlowShift/ViewModels/MenuBarViewModel.swift FlowShift/Views/MenuBar/MenuBarView.swift
git commit -m "feat: add menu bar UI with dropdown, timer display, and project switching"
```

---

## Task 10: Main Window Views

**Files:**
- Create: `FlowShift/Views/MainWindow/MainWindowView.swift`
- Create: `FlowShift/Views/MainWindow/TodayView.swift`
- Create: `FlowShift/Views/MainWindow/WeekView.swift`
- Create: `FlowShift/Views/MainWindow/ProjectsView.swift`
- Create: `FlowShift/Views/MainWindow/ProjectEditorView.swift`
- Create: `FlowShift/Views/MainWindow/HistoryView.swift`
- Create: `FlowShift/ViewModels/TodayViewModel.swift`
- Create: `FlowShift/ViewModels/WeekViewModel.swift`
- Create: `FlowShift/ViewModels/ProjectsViewModel.swift`
- Create: `FlowShift/ViewModels/HistoryViewModel.swift`
- Modify: `FlowShift/FlowShiftApp.swift` — replace placeholder Window body

This task creates all 4 tabs and their view models. Each view model takes a `ModelContext` and the shared services. The views use the design color scheme from the spec.

**Step 1: Implement TodayViewModel.swift**

```swift
import Foundation
import SwiftData

@Observable
final class TodayViewModel {
    let planner: PlannerService
    let runner: RunnerService
    private let modelContext: ModelContext

    init(modelContext: ModelContext, planner: PlannerService, runner: RunnerService) {
        self.modelContext = modelContext
        self.planner = planner
        self.runner = runner
    }

    var queue: [BlockSuggestion] { planner.currentQueue }

    func startBlock(_ suggestion: BlockSuggestion) {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == suggestion.projectID }
        )
        guard let project = try? modelContext.fetch(descriptor).first else { return }
        runner.start(project: project, durationMinutes: suggestion.durationMinutes)
        planner.refresh()
    }

    func refresh() {
        planner.refresh()
    }
}
```

**Step 2: Implement WeekViewModel.swift**

```swift
import Foundation
import SwiftData

struct ProjectProgress: Identifiable {
    let id: UUID
    let name: String
    let colorHex: String
    let doneMinutes: Int
    let goalMinutes: Int

    var fraction: Double {
        guard goalMinutes > 0 else { return 0 }
        return Double(doneMinutes) / Double(goalMinutes)
    }

    var isOnTrack: Bool {
        // Simple: on track if done >= expected pace
        // Expected pace = goal * (elapsed days / 7)
        fraction >= 0.5 // Simplified for MVP; can refine later
    }
}

@Observable
final class WeekViewModel {
    private let modelContext: ModelContext
    private let weekService: WeekService

    var projects: [ProjectProgress] = []
    var totalDone: Int = 0
    var totalGoal: Int = 0

    init(modelContext: ModelContext, weekService: WeekService) {
        self.modelContext = modelContext
        self.weekService = weekService
    }

    func refresh() {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive },
            sortBy: [SortDescriptor(\.name)]
        )
        let allProjects = (try? modelContext.fetch(descriptor)) ?? []
        let week = weekService.getOrCreateCurrentWeek()

        projects = allProjects.map { project in
            let done = weekService.minutesLogged(for: project, in: week)
            let goal = weekService.effectiveGoal(for: project, in: week)
            return ProjectProgress(
                id: project.id,
                name: project.name,
                colorHex: project.colorHex,
                doneMinutes: done,
                goalMinutes: goal
            )
        }

        totalDone = projects.reduce(0) { $0 + $1.doneMinutes }
        totalGoal = projects.reduce(0) { $0 + $1.goalMinutes }
    }
}
```

**Step 3: Implement ProjectsViewModel.swift**

```swift
import Foundation
import SwiftData

@Observable
final class ProjectsViewModel {
    private let modelContext: ModelContext

    var projects: [Project] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func refresh() {
        let descriptor = FetchDescriptor<Project>(sortBy: [SortDescriptor(\.name)])
        projects = (try? modelContext.fetch(descriptor)) ?? []
    }

    func addProject(
        name: String,
        colorHex: String,
        weeklyGoalMinutes: Int,
        dayMask: Int,
        bucketMask: Int,
        preferBucketMask: Int = 0,
        enforcementMode: EnforcementMode = .hard,
        minBlock: Int = 30,
        preferredBlock: Int = 60,
        maxBlock: Int = 120
    ) {
        let project = Project(
            name: name,
            colorHex: colorHex,
            weeklyGoalMinutes: weeklyGoalMinutes,
            minBlockMinutes: minBlock,
            preferredBlockMinutes: preferredBlock,
            maxBlockMinutes: maxBlock
        )
        modelContext.insert(project)

        let rules = ProjectRules(
            dayMask: dayMask,
            bucketMask: bucketMask,
            project: project,
            preferBucketMask: preferBucketMask,
            enforcementMode: enforcementMode
        )
        modelContext.insert(rules)
        try? modelContext.save()
        refresh()
    }

    func deleteProject(_ project: Project) {
        modelContext.delete(project)
        try? modelContext.save()
        refresh()
    }

    func saveChanges() {
        try? modelContext.save()
    }
}
```

**Step 4: Implement HistoryViewModel.swift**

```swift
import Foundation
import SwiftData

struct SessionGroup: Identifiable {
    let id: Date // date (day)
    let label: String
    let sessions: [Session]
}

@Observable
final class HistoryViewModel {
    private let modelContext: ModelContext
    var groups: [SessionGroup] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func refresh() {
        let descriptor = FetchDescriptor<Session>(
            sortBy: [SortDescriptor(\.startTimestamp, order: .reverse)]
        )
        let allSessions = (try? modelContext.fetch(descriptor)) ?? []

        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateStyle = .medium

        let grouped = Dictionary(grouping: allSessions) { session in
            calendar.startOfDay(for: session.startTimestamp)
        }

        groups = grouped.keys.sorted(by: >).map { date in
            SessionGroup(
                id: date,
                label: formatter.string(from: date),
                sessions: grouped[date] ?? []
            )
        }
    }
}
```

**Step 5: Implement TodayView.swift**

```swift
import SwiftUI

struct TodayView: View {
    @Bindable var viewModel: TodayViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Current block
            if !viewModel.runner.state.isIdle {
                currentBlockCard
            }

            // Queue
            Text("Up Next")
                .font(.headline)

            if viewModel.queue.isEmpty {
                Text("No suggestions — all caught up or outside allowed hours.")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ForEach(viewModel.queue) { suggestion in
                    queueRow(suggestion)
                }
            }

            Spacer()
        }
        .padding()
        .onAppear { viewModel.refresh() }
    }

    private var currentBlockCard: some View {
        HStack {
            Circle()
                .fill(Color(hex: viewModel.runner.state.currentProjectID != nil ? "#2D7FF9" : "#888"))
                .frame(width: 12, height: 12)
            Text("Running")
                .font(.headline)
            Spacer()
            Text(TimeFormatting.countdown(seconds: viewModel.runner.state.remainingSeconds ?? 0))
                .font(.system(.title, design: .monospaced))
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private func queueRow(_ suggestion: BlockSuggestion) -> some View {
        HStack {
            Circle()
                .fill(Color(hex: suggestion.projectColorHex))
                .frame(width: 10, height: 10)
            Text(suggestion.projectName)
            Text(TimeFormatting.duration(minutes: suggestion.durationMinutes))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Start") {
                viewModel.startBlock(suggestion)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}
```

**Step 6: Implement WeekView.swift**

```swift
import SwiftUI

struct WeekView: View {
    @Bindable var viewModel: WeekViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("This Week")
                .font(.headline)

            ForEach(viewModel.projects) { project in
                progressRow(project)
            }

            Divider()

            HStack {
                Text("Total")
                    .font(.headline)
                Spacer()
                Text(TimeFormatting.goalProgress(
                    doneMinutes: viewModel.totalDone,
                    goalMinutes: viewModel.totalGoal
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding()
        .onAppear { viewModel.refresh() }
    }

    private func progressRow(_ project: ProjectProgress) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle()
                    .fill(Color(hex: project.colorHex))
                    .frame(width: 10, height: 10)
                Text(project.name)
                    .font(.subheadline)
                Spacer()
                Text(TimeFormatting.goalProgress(
                    doneMinutes: project.doneMinutes,
                    goalMinutes: project.goalMinutes
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(hex: project.colorHex).opacity(0.2))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(hex: project.colorHex))
                        .frame(width: geo.size.width * min(1.0, project.fraction))
                }
            }
            .frame(height: 8)
        }
    }
}
```

**Step 7: Implement ProjectsView.swift and ProjectEditorView.swift**

```swift
// ProjectsView.swift
import SwiftUI

struct ProjectsView: View {
    @Bindable var viewModel: ProjectsViewModel
    @State private var showingEditor = false
    @State private var editingProject: Project?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Projects")
                    .font(.headline)
                Spacer()
                Button("Add Project") { showingEditor = true }
                    .buttonStyle(.bordered)
            }

            List {
                ForEach(viewModel.projects, id: \.id) { project in
                    HStack {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading) {
                            Text(project.name)
                                .font(.body)
                            Text("\(TimeFormatting.duration(minutes: project.weeklyGoalMinutes))/week")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !project.isActive {
                            Text("Inactive")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("Edit") { editingProject = project }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding()
        .onAppear { viewModel.refresh() }
        .sheet(isPresented: $showingEditor) {
            ProjectEditorView(viewModel: viewModel, project: nil)
        }
        .sheet(item: $editingProject) { project in
            ProjectEditorView(viewModel: viewModel, project: project)
        }
    }
}

// ProjectEditorView.swift
import SwiftUI

struct ProjectEditorView: View {
    @Bindable var viewModel: ProjectsViewModel
    let project: Project?
    @Environment(\.dismiss) var dismiss

    @State private var name: String = ""
    @State private var colorHex: String = ProjectColor.blue
    @State private var goalHours: Int = 1
    @State private var goalMinutes: Int = 0
    @State private var dayMask: Int = Weekday.allDays
    @State private var bucketMask: Int = TimeBucket.allMask
    @State private var preferBucketMask: Int = 0
    @State private var enforcementMode: EnforcementMode = .hard
    @State private var minBlock: Int = 30
    @State private var preferredBlock: Int = 60
    @State private var maxBlock: Int = 120
    @State private var allowOverGoal: Bool = true
    @State private var isActive: Bool = true

    var body: some View {
        Form {
            Section("Project") {
                TextField("Name", text: $name)
                TextField("Color (hex)", text: $colorHex)
                HStack {
                    Circle().fill(Color(hex: colorHex)).frame(width: 20, height: 20)
                    Text("Preview")
                }
            }

            Section("Weekly Goal") {
                Stepper("Hours: \(goalHours)", value: $goalHours, in: 0...80)
                Stepper("Minutes: \(goalMinutes)", value: $goalMinutes, in: 0...55, step: 5)
                Toggle("Allow over goal", isOn: $allowOverGoal)
            }

            Section("Schedule") {
                dayToggles
                bucketToggles
                preferBucketToggles
                Picker("Enforcement", selection: $enforcementMode) {
                    ForEach(EnforcementMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

            Section("Block Size (minutes)") {
                Stepper("Min: \(minBlock)", value: $minBlock, in: 5...120, step: 5)
                Stepper("Preferred: \(preferredBlock)", value: $preferredBlock, in: 5...240, step: 5)
                Stepper("Max: \(maxBlock)", value: $maxBlock, in: 15...480, step: 15)
            }

            Section {
                Toggle("Active", isOn: $isActive)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button(project == nil ? "Create" : "Save") {
                    save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.isEmpty)
            }
        }
        .padding()
        .frame(width: 400, height: 600)
        .onAppear { loadProject() }
    }

    private var dayToggles: some View {
        HStack {
            ForEach(Weekday.allCases, id: \.rawValue) { day in
                Toggle(day.label, isOn: Binding(
                    get: { day.isIn(mask: dayMask) },
                    set: { on in
                        if on { dayMask |= day.rawValue }
                        else { dayMask &= ~day.rawValue }
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
            }
        }
    }

    private var bucketToggles: some View {
        HStack {
            ForEach(TimeBucket.allCases, id: \.rawValue) { bucket in
                Toggle(bucket.label, isOn: Binding(
                    get: { bucket.isIn(mask: bucketMask) },
                    set: { on in
                        if on { bucketMask |= bucket.rawValue }
                        else { bucketMask &= ~bucket.rawValue }
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
            }
        }
    }

    private var preferBucketToggles: some View {
        HStack {
            Text("Prefer:")
            ForEach(TimeBucket.allCases, id: \.rawValue) { bucket in
                Toggle(bucket.label, isOn: Binding(
                    get: { bucket.isIn(mask: preferBucketMask) },
                    set: { on in
                        if on { preferBucketMask |= bucket.rawValue }
                        else { preferBucketMask &= ~bucket.rawValue }
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
            }
        }
    }

    private func loadProject() {
        guard let p = project else { return }
        name = p.name
        colorHex = p.colorHex
        goalHours = p.weeklyGoalMinutes / 60
        goalMinutes = p.weeklyGoalMinutes % 60
        minBlock = p.minBlockMinutes
        preferredBlock = p.preferredBlockMinutes
        maxBlock = p.maxBlockMinutes
        allowOverGoal = p.allowOverGoal
        isActive = p.isActive
        if let rules = p.rules {
            dayMask = rules.dayMask
            bucketMask = rules.bucketMask
            preferBucketMask = rules.preferBucketMask
            enforcementMode = rules.enforcementMode
        }
    }

    private func save() {
        let totalMinutes = goalHours * 60 + goalMinutes

        if let p = project {
            p.name = name
            p.colorHex = colorHex
            p.weeklyGoalMinutes = totalMinutes
            p.minBlockMinutes = minBlock
            p.preferredBlockMinutes = preferredBlock
            p.maxBlockMinutes = maxBlock
            p.allowOverGoal = allowOverGoal
            p.isActive = isActive
            p.updatedAt = Date()
            if let rules = p.rules {
                rules.dayMask = dayMask
                rules.bucketMask = bucketMask
                rules.preferBucketMask = preferBucketMask
                rules.enforcementMode = enforcementMode
            }
            viewModel.saveChanges()
        } else {
            viewModel.addProject(
                name: name,
                colorHex: colorHex,
                weeklyGoalMinutes: totalMinutes,
                dayMask: dayMask,
                bucketMask: bucketMask,
                preferBucketMask: preferBucketMask,
                enforcementMode: enforcementMode,
                minBlock: minBlock,
                preferredBlock: preferredBlock,
                maxBlock: maxBlock
            )
        }
    }
}
```

**Step 8: Implement HistoryView.swift**

```swift
import SwiftUI

struct HistoryView: View {
    @Bindable var viewModel: HistoryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Session History")
                .font(.headline)

            if viewModel.groups.isEmpty {
                Text("No sessions logged yet.")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                List {
                    ForEach(viewModel.groups) { group in
                        Section(group.label) {
                            ForEach(group.sessions, id: \.startTimestamp) { session in
                                sessionRow(session)
                            }
                        }
                    }
                }
            }

            Spacer()
        }
        .padding()
        .onAppear { viewModel.refresh() }
    }

    private func sessionRow(_ session: Session) -> some View {
        HStack {
            Circle()
                .fill(Color(hex: session.project?.colorHex ?? "#888"))
                .frame(width: 8, height: 8)
            Text(session.project?.name ?? "Unknown")
                .font(.body)
            Spacer()
            VStack(alignment: .trailing) {
                Text(TimeFormatting.duration(minutes: session.activeSeconds / 60))
                    .font(.subheadline)
                Text(timeRange(session))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func timeRange(_ session: Session) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return "\(formatter.string(from: session.startTimestamp))–\(formatter.string(from: session.endTimestamp))"
    }
}
```

**Step 9: Implement MainWindowView.swift**

```swift
import SwiftUI
import SwiftData

struct MainWindowView: View {
    let modelContext: ModelContext
    let menuBarVM: MenuBarViewModel

    var body: some View {
        TabView {
            TodayView(viewModel: TodayViewModel(
                modelContext: modelContext,
                planner: menuBarVM.planner,
                runner: menuBarVM.runner
            ))
            .tabItem { Label("Today", systemImage: "calendar.day.timeline.left") }

            WeekView(viewModel: WeekViewModel(
                modelContext: modelContext,
                weekService: menuBarVM.weekService
            ))
            .tabItem { Label("Week", systemImage: "chart.bar") }

            ProjectsView(viewModel: ProjectsViewModel(modelContext: modelContext))
                .tabItem { Label("Projects", systemImage: "folder") }

            HistoryView(viewModel: HistoryViewModel(modelContext: modelContext))
                .tabItem { Label("History", systemImage: "clock") }
        }
        .frame(minWidth: 600, minHeight: 450)
    }
}
```

**Step 10: Update FlowShiftApp.swift Window scene**

Replace the placeholder Window body:

```swift
Window("FlowShift", id: "main") {
    if let vm = menuBarViewModel {
        MainWindowView(modelContext: container.mainContext, menuBarVM: vm)
    }
}
```

**Step 11: Build to verify**

```bash
xcodebuild -project FlowShift.xcodeproj -scheme FlowShift -destination 'platform=macOS' build
```
Expected: BUILD SUCCEEDED

**Step 12: Commit**

```bash
git add FlowShift/Views/MainWindow/ FlowShift/ViewModels/
git commit -m "feat: add main window with Today, Week, Projects, and History tabs"
```

---

## Task 11: Floating Widget

**Files:**
- Create: `FlowShift/Views/Widget/FloatingWidgetView.swift`
- Modify: `FlowShift/FlowShiftApp.swift` — add Window scene for widget

**Step 1: Implement FloatingWidgetView.swift**

```swift
import SwiftUI

struct FloatingWidgetView: View {
    let runner: RunnerService

    @State private var isPulsing = false

    var body: some View {
        VStack(spacing: 0) {
            // Project color bar
            Rectangle()
                .fill(projectColor)
                .frame(height: 4)

            VStack(spacing: 4) {
                Text(projectName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(countdownText)
                    .font(.system(size: 32, weight: .medium, design: .monospaced))
                    .foregroundStyle(runner.blockCompleted ? .red : .primary)
                    .scaleEffect(isPulsing ? 1.05 : 1.0)
                    .animation(
                        runner.fiveMinuteWarningFired && !runner.blockCompleted
                            ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                            : .default,
                        value: isPulsing
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 180, height: 72)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onChange(of: runner.fiveMinuteWarningFired) { _, newValue in
            isPulsing = newValue
        }
    }

    private var projectName: String {
        if runner.state.isIdle { return "FlowShift" }
        // Would need project lookup — simplified for widget
        return "Working"
    }

    private var countdownText: String {
        guard let remaining = runner.state.remainingSeconds else { return "--:--" }
        return TimeFormatting.countdown(seconds: remaining)
    }

    private var projectColor: Color {
        runner.state.isIdle ? .gray : .accentColor
    }
}
```

**Step 2: Add widget Window to FlowShiftApp.swift**

Add after the main Window scene:

```swift
Window("FlowShift Widget", id: "widget") {
    if let vm = menuBarViewModel {
        FloatingWidgetView(runner: vm.runner)
    }
}
.windowStyle(.plain)
.windowResizability(.contentSize)
.defaultWindowPlacement { _, context in
    // Position in top-right corner
    let display = context.defaultDisplay.visibleRect
    let position = CGPoint(
        x: display.maxX - 200,
        y: display.minY + 20
    )
    return WindowPlacement(.init(x: position.x, y: position.y))
}
.windowLevel(.floating)
```

**Step 3: Build to verify**

Expected: BUILD SUCCEEDED

**Step 4: Commit**

```bash
git add FlowShift/Views/Widget/FloatingWidgetView.swift FlowShift/FlowShiftApp.swift
git commit -m "feat: add floating widget with countdown and pulse animation"
```

---

## Task 12: Seed Data & Integration

**Files:**
- Create: `FlowShift/Services/SeedDataService.swift`
- Modify: `FlowShift/FlowShiftApp.swift` — seed on first launch

**Step 1: Implement SeedDataService.swift**

```swift
import Foundation
import SwiftData

enum SeedDataService {
    static func seedIfNeeded(context: ModelContext) {
        let descriptor = FetchDescriptor<Project>()
        let count = (try? context.fetchCount(descriptor)) ?? 0
        guard count == 0 else { return }

        let projects: [(String, String, Int, Int, Int, Int, Int)] = [
            // (name, color, goalMin, dayMask, bucketMask, preferBucket, prefBlock)
            ("ShopJimmy",  ProjectColor.blue,    420,  Weekday.weekdays,  TimeBucket.daytime.rawValue, TimeBucket.daytime.rawValue, 60),
            ("TrueFood",   ProjectColor.green,   1200, Weekday.allDays,   TimeBucket.daytime.rawValue | TimeBucket.evening.rawValue, TimeBucket.daytime.rawValue, 60),
            ("BrightPink", ProjectColor.magenta,  900, Weekday.weekdays,  TimeBucket.daytime.rawValue, TimeBucket.daytime.rawValue, 60),
            ("Cleaning",   ProjectColor.amber,    240, Weekday.allDays,   TimeBucket.allMask, TimeBucket.weekend.rawValue, 60),
            ("Rammy",      ProjectColor.violet,   180, Weekday.weekendDays, TimeBucket.weekend.rawValue, TimeBucket.weekend.rawValue, 90),
        ]

        for (name, color, goal, days, buckets, prefBuckets, prefBlock) in projects {
            let project = Project(
                name: name,
                colorHex: color,
                weeklyGoalMinutes: goal,
                preferredBlockMinutes: prefBlock
            )
            context.insert(project)

            let rules = ProjectRules(
                dayMask: days,
                bucketMask: buckets,
                project: project,
                preferBucketMask: prefBuckets
            )
            context.insert(rules)
        }

        try? context.save()
    }
}
```

**Step 2: Call seed in FlowShiftApp.swift onAppear**

In the MenuBarExtra content's `.onAppear`, add before creating the viewModel:

```swift
SeedDataService.seedIfNeeded(context: context)
```

**Step 3: Build and run to verify seed data appears**

```bash
xcodebuild -project FlowShift.xcodeproj -scheme FlowShift -destination 'platform=macOS' build
```
Expected: BUILD SUCCEEDED. When run, menu bar shows FlowShift; dropdown shows 5 seed projects.

**Step 4: Run all tests**

```bash
xcodebuild -project FlowShift.xcodeproj -scheme FlowShiftTests -destination 'platform=macOS' test
```
Expected: All tests pass.

**Step 5: Commit**

```bash
git add FlowShift/Services/SeedDataService.swift FlowShift/FlowShiftApp.swift
git commit -m "feat: add seed data for demo projects and wire up integration"
```

**Step 6: Final acceptance verification**

Manually verify (or write integration tests for):
1. Projects appear in menu bar dropdown and Projects tab
2. Starting a block shows countdown in menu bar
3. Pause freezes countdown; resume continues
4. Extend adds time
5. Finish logs session visible in History tab
6. Week tab shows progress bars
7. Today tab shows queue suggestions
8. Planner respects day/bucket constraints

**Step 7: Tag release**

```bash
git tag v0.1.0-mvp
git log --oneline
```
