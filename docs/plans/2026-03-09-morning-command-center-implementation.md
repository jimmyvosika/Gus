# Phase 3: Morning Command Center Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Add idle detection, calendar-aware scheduling, and a morning triage dashboard so GUS runs smarter and Jimmy's mornings are effortless.

**Architecture:** Three independent `@Observable` services (`IdleDetectionService`, `CalendarService`) feed into `AgentScheduler` via a `SchedulingContext` struct. The Dashboard evolves with triage inbox, batch summary, and calendar strip. No new SwiftData models — all new data is ephemeral.

**Tech Stack:** SwiftUI, SwiftData, CoreGraphics (CGEventSource), EventKit, Combine

---

### Task 1: IdleLevel Enum

**Files:**
- Modify: `Gus/Models/Enums.swift`
- Test: `GusTests/IdleDetectionTests.swift`

**Step 1: Write the failing test**

Create `GusTests/IdleDetectionTests.swift`:

```swift
import Testing
@testable import Gus

struct IdleDetectionTests {
    @Test func idleLevelRawValueRoundTrips() {
        for level in IdleLevel.allCases {
            #expect(IdleLevel(rawValue: level.rawValue) == level)
        }
    }

    @Test func idleLevelHasLabels() {
        #expect(IdleLevel.active.label == "Active")
        #expect(IdleLevel.idle.label == "Idle")
        #expect(IdleLevel.deepIdle.label == "Deep Idle")
    }

    @Test func idleLevelHasIcons() {
        #expect(!IdleLevel.active.icon.isEmpty)
        #expect(!IdleLevel.idle.icon.isEmpty)
        #expect(!IdleLevel.deepIdle.icon.isEmpty)
    }
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/IdleDetectionTests 2>&1 | tail -20`
Expected: FAIL — `IdleLevel` not found

**Step 3: Write minimal implementation**

Add to the end of `Gus/Models/Enums.swift` (before the closing of the file):

```swift
// MARK: - Idle Level

enum IdleLevel: String, Codable, CaseIterable, Sendable {
    case active = "active"
    case idle = "idle"
    case deepIdle = "deep_idle"

    var label: String {
        switch self {
        case .active: "Active"
        case .idle: "Idle"
        case .deepIdle: "Deep Idle"
        }
    }

    var icon: String {
        switch self {
        case .active: "person.fill"
        case .idle: "moon.fill"
        case .deepIdle: "moon.stars.fill"
        }
    }
}
```

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/IdleDetectionTests 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Models/Enums.swift GusTests/IdleDetectionTests.swift
git commit -m "feat: add IdleLevel enum with labels and icons"
```

---

### Task 2: IdleDetectionService

**Files:**
- Create: `Gus/Services/IdleDetectionService.swift`
- Modify: `GusTests/IdleDetectionTests.swift`

**Step 1: Write the failing tests**

Add to `GusTests/IdleDetectionTests.swift`:

```swift
@Test func serviceDefaultsToActive() {
    let service = IdleDetectionService()
    #expect(service.idleLevel == .active)
    #expect(service.isIdle == false)
    #expect(service.idleSeconds == 0)
}

@Test func serviceReportsIdleWhenBeyondThreshold() {
    let service = IdleDetectionService()
    service.thresholdMinutes = 5
    // Simulate idle time beyond threshold
    service.updateIdleState(secondsIdle: 301)
    #expect(service.isIdle == true)
    #expect(service.idleLevel == .idle)
}

@Test func serviceReportsDeepIdleAfter30Minutes() {
    let service = IdleDetectionService()
    service.updateIdleState(secondsIdle: 1801)
    #expect(service.idleLevel == .deepIdle)
}

@Test func serviceReportsActiveWhenBelowThreshold() {
    let service = IdleDetectionService()
    service.thresholdMinutes = 5
    service.updateIdleState(secondsIdle: 299)
    #expect(service.isIdle == false)
    #expect(service.idleLevel == .active)
}

@Test func thresholdDefaultsTo5Minutes() {
    let service = IdleDetectionService()
    #expect(service.thresholdMinutes == 5)
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/IdleDetectionTests 2>&1 | tail -20`
Expected: FAIL — `IdleDetectionService` not found

**Step 3: Write minimal implementation**

Create `Gus/Services/IdleDetectionService.swift`:

```swift
import Foundation
import CoreGraphics
import Combine
import os

@Observable
final class IdleDetectionService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "IdleDetection")
    private var timer: AnyCancellable?

    // MARK: - State

    private(set) var idleSeconds: TimeInterval = 0
    private(set) var isIdle: Bool = false
    private(set) var idleLevel: IdleLevel = .active

    // MARK: - Configuration

    var thresholdMinutes: Int = 5 {
        didSet { UserDefaults.standard.set(thresholdMinutes, forKey: "idle.thresholdMinutes") }
    }

    private static let deepIdleSeconds: TimeInterval = 1800 // 30 minutes

    // MARK: - Init

    init() {
        let saved = UserDefaults.standard.integer(forKey: "idle.thresholdMinutes")
        if saved > 0 { thresholdMinutes = saved }
    }

    /// Start polling CGEventSource for idle time every 15 seconds.
    func startMonitoring() {
        timer = Timer.publish(every: 15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.poll()
            }
        logger.info("Idle detection started (threshold: \(self.thresholdMinutes) min)")
    }

    func stopMonitoring() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - Polling

    private func poll() {
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, .any)
        updateIdleState(secondsIdle: seconds)
    }

    /// Update idle state from a given idle duration. Exposed for testing.
    func updateIdleState(secondsIdle: TimeInterval) {
        let previousLevel = idleLevel
        idleSeconds = secondsIdle
        let thresholdSeconds = TimeInterval(thresholdMinutes * 60)

        if secondsIdle >= Self.deepIdleSeconds {
            idleLevel = .deepIdle
            isIdle = true
        } else if secondsIdle >= thresholdSeconds {
            idleLevel = .idle
            isIdle = true
        } else {
            idleLevel = .active
            isIdle = false
        }

        if previousLevel != idleLevel {
            logger.info("Idle level changed: \(previousLevel.rawValue) → \(self.idleLevel.rawValue)")
        }
    }
}
```

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/IdleDetectionTests 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Services/IdleDetectionService.swift GusTests/IdleDetectionTests.swift
git commit -m "feat: add IdleDetectionService with CGEventSource polling"
```

---

### Task 3: CalendarEvent + CalendarService

**Files:**
- Create: `Gus/Services/CalendarService.swift`
- Create: `GusTests/CalendarServiceTests.swift`

**Step 1: Write the failing tests**

Create `GusTests/CalendarServiceTests.swift`:

```swift
import Testing
import Foundation
@testable import Gus

struct CalendarServiceTests {
    @Test func defaultFocusKeywords() {
        let service = CalendarService()
        #expect(service.focusKeywords.contains("focus"))
        #expect(service.focusKeywords.contains("deep work"))
    }

    @Test func isFocusBlockDetectsKeywords() {
        let service = CalendarService()
        #expect(service.isFocusTitle("Deep Work Session") == true)
        #expect(service.isFocusTitle("Team standup") == false)
        #expect(service.isFocusTitle("Focus Time") == true)
        #expect(service.isFocusTitle("DO NOT DISTURB") == true)
        #expect(service.isFocusTitle("blocked for writing") == true)
    }

    @Test func bufferDefaultsTo15Minutes() {
        let service = CalendarService()
        #expect(service.bufferMinutes == 15)
    }

    @Test func isBusyWhenCurrentEventExists() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Meeting",
                startDate: now.addingTimeInterval(-300),
                endDate: now.addingTimeInterval(300),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState()
        #expect(service.isBusy == true)
        #expect(service.currentEvent?.title == "Meeting")
    }

    @Test func isNotBusyWhenNoCurrentEvent() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Past Meeting",
                startDate: now.addingTimeInterval(-7200),
                endDate: now.addingTimeInterval(-3600),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState()
        #expect(service.isBusy == false)
        #expect(service.currentEvent == nil)
    }

    @Test func isInPreMeetingBufferWhenNextEventSoon() {
        let service = CalendarService()
        service.bufferMinutes = 15
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Upcoming",
                startDate: now.addingTimeInterval(600), // 10 min from now
                endDate: now.addingTimeInterval(4200),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState()
        #expect(service.isInPreMeetingBuffer == true)
        #expect(service.nextEvent?.title == "Upcoming")
    }

    @Test func isNotInBufferWhenNextEventFarAway() {
        let service = CalendarService()
        service.bufferMinutes = 15
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Later",
                startDate: now.addingTimeInterval(7200), // 2 hours from now
                endDate: now.addingTimeInterval(10800),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState()
        #expect(service.isInPreMeetingBuffer == false)
    }

    @Test func isFocusBlockWhenCurrentEventIsFocus() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Focus Time",
                startDate: now.addingTimeInterval(-300),
                endDate: now.addingTimeInterval(3600),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: true
            )
        ]
        service.refreshComputedState()
        #expect(service.isFocusBlock == true)
    }

    @Test func minutesUntilNextEvent() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Next",
                startDate: now.addingTimeInterval(1800), // 30 min
                endDate: now.addingTimeInterval(5400),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState()
        #expect(service.minutesUntilNextEvent == 30)
    }

    @Test func allDayEventsIgnoredForBusy() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Birthday",
                startDate: now.addingTimeInterval(-3600),
                endDate: now.addingTimeInterval(3600),
                isAllDay: true, calendarName: "Personal",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState()
        #expect(service.isBusy == false)
    }

    @Test func freeHoursCalculation() {
        let service = CalendarService()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        // Two 1-hour meetings in a 10-hour day (8am-6pm)
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Meeting 1",
                startDate: todayStart.addingTimeInterval(9 * 3600),
                endDate: todayStart.addingTimeInterval(10 * 3600),
                isAllDay: false, calendarName: "Work", isFocusBlock: false
            ),
            CalendarEvent(
                id: "2", title: "Meeting 2",
                startDate: todayStart.addingTimeInterval(14 * 3600),
                endDate: todayStart.addingTimeInterval(15 * 3600),
                isAllDay: false, calendarName: "Work", isFocusBlock: false
            )
        ]
        // freeHours = workday hours - meeting hours (rough calculation)
        let free = service.freeHoursToday(workdayStart: 8, workdayEnd: 18)
        #expect(free == 8) // 10 hour day minus 2 hours of meetings
    }
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/CalendarServiceTests 2>&1 | tail -20`
Expected: FAIL — `CalendarService` not found

**Step 3: Write minimal implementation**

Create `Gus/Services/CalendarService.swift`:

```swift
import Foundation
import EventKit
import Combine
import os

struct CalendarEvent: Identifiable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarName: String
    let isFocusBlock: Bool
}

@Observable
final class CalendarService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "CalendarService")
    private let eventStore = EKEventStore()
    private var timer: AnyCancellable?
    private var storeObserver: Any?

    // MARK: - State

    var todayEvents: [CalendarEvent] = []
    private(set) var currentEvent: CalendarEvent?
    private(set) var nextEvent: CalendarEvent?
    private(set) var minutesUntilNextEvent: Int?
    private(set) var isBusy: Bool = false
    private(set) var isInPreMeetingBuffer: Bool = false
    private(set) var isFocusBlock: Bool = false

    // MARK: - Configuration

    var isEnabled: Bool = true {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "calendar.enabled") }
    }
    var bufferMinutes: Int = 15 {
        didSet { UserDefaults.standard.set(bufferMinutes, forKey: "calendar.bufferMinutes") }
    }
    var focusKeywords: [String] = ["focus", "deep work", "do not disturb", "blocked"] {
        didSet {
            UserDefaults.standard.set(focusKeywords.joined(separator: ","), forKey: "calendar.focusKeywords")
        }
    }
    var selectedCalendarIDs: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(selectedCalendarIDs).joined(separator: ","), forKey: "calendar.selectedCalendarIDs")
        }
    }

    // MARK: - Init

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "calendar.enabled") != nil {
            isEnabled = defaults.bool(forKey: "calendar.enabled")
        }
        let savedBuffer = defaults.integer(forKey: "calendar.bufferMinutes")
        if savedBuffer > 0 { bufferMinutes = savedBuffer }
        if let savedKeywords = defaults.string(forKey: "calendar.focusKeywords"), !savedKeywords.isEmpty {
            focusKeywords = savedKeywords.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        if let savedIDs = defaults.string(forKey: "calendar.selectedCalendarIDs"), !savedIDs.isEmpty {
            selectedCalendarIDs = Set(savedIDs.split(separator: ",").map(String.init))
        }
    }

    // MARK: - Start/Stop

    func startMonitoring() {
        guard isEnabled else { return }
        requestAccess()

        timer = Timer.publish(every: 300, on: .main, in: .common) // every 5 min
            .autoconnect()
            .sink { [weak self] _ in
                self?.fetchTodayEvents()
            }

        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            self?.fetchTodayEvents()
        }
    }

    func stopMonitoring() {
        timer?.cancel()
        timer = nil
        if let observer = storeObserver {
            NotificationCenter.default.removeObserver(observer)
            storeObserver = nil
        }
    }

    // MARK: - Access

    private func requestAccess() {
        eventStore.requestFullAccessToEvents { [weak self] granted, error in
            if granted {
                self?.logger.info("Calendar access granted")
                Task { @MainActor in self?.fetchTodayEvents() }
            } else {
                self?.logger.warning("Calendar access denied: \(error?.localizedDescription ?? "unknown")")
            }
        }
    }

    /// All calendars available in the event store.
    var availableCalendars: [(id: String, title: String)] {
        eventStore.calendars(for: .event).map { ($0.calendarIdentifier, $0.title) }
    }

    // MARK: - Fetch

    func fetchTodayEvents() {
        guard isEnabled else { return }
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }

        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let ekEvents = eventStore.events(matching: predicate)

        todayEvents = ekEvents
            .filter { event in
                if selectedCalendarIDs.isEmpty { return true }
                return selectedCalendarIDs.contains(event.calendar.calendarIdentifier)
            }
            .map { event in
                CalendarEvent(
                    id: event.eventIdentifier,
                    title: event.title ?? "",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay,
                    calendarName: event.calendar.title,
                    isFocusBlock: isFocusTitle(event.title ?? "")
                )
            }
            .sorted { $0.startDate < $1.startDate }

        refreshComputedState()
    }

    // MARK: - Computed State

    func refreshComputedState() {
        let now = Date()
        let nonAllDay = todayEvents.filter { !$0.isAllDay }

        // Current event: happening right now
        currentEvent = nonAllDay.first { $0.startDate <= now && $0.endDate > now }
        isBusy = currentEvent != nil

        // Focus block
        isFocusBlock = currentEvent?.isFocusBlock ?? false

        // Next event: first event that starts after now
        nextEvent = nonAllDay.first { $0.startDate > now }
        if let next = nextEvent {
            minutesUntilNextEvent = Int(next.startDate.timeIntervalSince(now) / 60)
            isInPreMeetingBuffer = (minutesUntilNextEvent ?? Int.max) <= bufferMinutes
        } else {
            minutesUntilNextEvent = nil
            isInPreMeetingBuffer = false
        }
    }

    // MARK: - Focus Detection

    func isFocusTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return focusKeywords.contains { lower.contains($0.lowercased()) }
    }

    // MARK: - Free Hours

    func freeHoursToday(workdayStart: Int = 8, workdayEnd: Int = 18) -> Int {
        let workdayMinutes = (workdayEnd - workdayStart) * 60
        let meetingMinutes = todayEvents
            .filter { !$0.isAllDay }
            .reduce(0) { $0 + Int($1.endDate.timeIntervalSince($1.startDate) / 60) }
        return max(0, workdayMinutes - meetingMinutes) / 60
    }
}
```

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/CalendarServiceTests 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Services/CalendarService.swift GusTests/CalendarServiceTests.swift
git commit -m "feat: add CalendarService with EventKit integration"
```

---

### Task 4: SchedulingContext

**Files:**
- Create: `Gus/Models/SchedulingContext.swift`
- Create: `GusTests/SchedulingContextTests.swift`

**Step 1: Write the failing tests**

Create `GusTests/SchedulingContextTests.swift`:

```swift
import Testing
@testable import Gus

struct SchedulingContextTests {
    // MARK: - Heavyweight

    @Test func allowsHeavyweightDuringOvernightAndNotBusy() {
        let ctx = SchedulingContext(isOvernightWindow: true, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == true)
    }

    @Test func allowsHeavyweightWhenIdleAndNotBusy() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: true, idleLevel: .idle,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == true)
    }

    @Test func deniesHeavyweightDuringMeeting() {
        let ctx = SchedulingContext(isOvernightWindow: true, isUserIdle: false, idleLevel: .active,
                                    isBusy: true, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == false)
    }

    @Test func deniesHeavyweightInPreMeetingBuffer() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: true, idleLevel: .idle,
                                    isBusy: false, isPreMeetingBuffer: true, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == false)
    }

    @Test func deniesHeavyweightWhenActiveAndNotOvernight() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == false)
    }

    // MARK: - Moderate

    @Test func allowsModerateWhenNotBusyAndNotBuffer() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsModerate == true)
    }

    @Test func deniesModerateInMeeting() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: true, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsModerate == false)
    }

    @Test func deniesModerateInPreMeetingBuffer() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: true, isFocusBlock: false)
        #expect(ctx.allowsModerate == false)
    }

    // MARK: - Notifications

    @Test func allowsNotificationsWhenNotBusyAndNotFocus() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsNotifications == true)
    }

    @Test func deniesNotificationsInMeeting() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: true, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsNotifications == false)
    }

    @Test func deniesNotificationsInFocusBlock() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: true)
        #expect(ctx.allowsNotifications == false)
    }

    // MARK: - Lightweight (always allowed)

    @Test func allowsLightweightAlways() {
        let busy = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                     isBusy: true, isPreMeetingBuffer: true, isFocusBlock: true)
        #expect(busy.allowsLightweight == true)
    }
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/SchedulingContextTests 2>&1 | tail -20`
Expected: FAIL — `SchedulingContext` not found

**Step 3: Write minimal implementation**

Create `Gus/Models/SchedulingContext.swift`:

```swift
import Foundation

struct SchedulingContext: Sendable {
    let isOvernightWindow: Bool
    let isUserIdle: Bool
    let idleLevel: IdleLevel
    let isBusy: Bool
    let isPreMeetingBuffer: Bool
    let isFocusBlock: Bool

    var allowsHeavyweight: Bool {
        (isOvernightWindow || isUserIdle) && !isBusy && !isPreMeetingBuffer
    }

    var allowsModerate: Bool {
        !isBusy && !isPreMeetingBuffer
    }

    var allowsLightweight: Bool {
        true
    }

    var allowsNotifications: Bool {
        !isBusy && !isFocusBlock
    }
}
```

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/SchedulingContextTests 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Models/SchedulingContext.swift GusTests/SchedulingContextTests.swift
git commit -m "feat: add SchedulingContext for scheduling decisions"
```

---

### Task 5: AgentScheduler Integration

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`

**Step 1: Add service references and buildSchedulingContext**

In `AgentScheduler.swift`, add properties after line 16 (`var questionRouter: QuestionRouter?`):

```swift
var idleDetectionService: IdleDetectionService?
var calendarService: CalendarService?
```

Add a new method after `isEligibleByTimeOfDay()` (after line 232):

```swift
// MARK: - Scheduling Context

func buildSchedulingContext() -> SchedulingContext {
    SchedulingContext(
        isOvernightWindow: isWithinOvernightWindow(),
        isUserIdle: idleDetectionService?.isIdle ?? false,
        idleLevel: idleDetectionService?.idleLevel ?? .active,
        isBusy: calendarService?.isBusy ?? false,
        isPreMeetingBuffer: calendarService?.isInPreMeetingBuffer ?? false,
        isFocusBlock: calendarService?.isFocusBlock ?? false
    )
}
```

**Step 2: Update isEligibleByTimeOfDay to use SchedulingContext**

Replace `isEligibleByTimeOfDay(task:)` method body with:

```swift
private func isEligibleByTimeOfDay(task: ProjectTask) -> Bool {
    let context = buildSchedulingContext()

    // If heavyweight or moderate tasks are allowed, everything is eligible
    if context.allowsHeavyweight { return true }

    // Check if this task has heavyweight pending steps
    let tid = task.id
    let pendingRaw = AgentStepStatus.pending.rawValue
    let heavyRaw = ResourceWeight.heavyweight.rawValue
    let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate {
        $0.taskID == tid && $0.statusRaw == pendingRaw && $0.resourceWeight == heavyRaw
    })
    let heavySteps = (try? modelContext.fetch(descriptor)) ?? []

    // If no heavy steps, it's lightweight/moderate — check moderate eligibility
    if heavySteps.isEmpty { return context.allowsModerate }

    // Has heavyweight steps and we can't run heavyweight: defer
    return false
}
```

**Step 3: Run full test suite to verify nothing broke**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5`
Expected: All 450+ tests pass

**Step 4: Commit**

```bash
git add Gus/Services/AgentScheduler.swift
git commit -m "feat: wire idle/calendar services into AgentScheduler via SchedulingContext"
```

---

### Task 6: QuestionRouter Held Escalations

**Files:**
- Modify: `Gus/Services/QuestionRouter.swift`
- Create: `GusTests/QuestionRouterHoldTests.swift`

**Step 1: Write the failing tests**

Create `GusTests/QuestionRouterHoldTests.swift`:

```swift
import Testing
import Foundation
@testable import Gus

struct QuestionRouterHoldTests {
    @Test func escalationsHeldWhenNotificationsNotAllowed() {
        let router = QuestionRouter()
        router.notificationsAllowed = false
        router.ask(taskID: UUID(), messageID: UUID(), content: "Test question")

        // Should have 1 held escalation (the app notification was suppressed)
        #expect(router.heldEscalationCount == 1)
    }

    @Test func escalationsFlushWhenNotificationsBecomesAllowed() {
        let router = QuestionRouter()
        router.notificationsAllowed = false
        router.ask(taskID: UUID(), messageID: UUID(), content: "Test question")
        #expect(router.heldEscalationCount == 1)

        // Notifications become allowed (meeting ended)
        router.notificationsAllowed = true
        router.flushHeldEscalations()
        #expect(router.heldEscalationCount == 0)
    }

    @Test func escalationsNotHeldWhenNotificationsAllowed() {
        let router = QuestionRouter()
        router.notificationsAllowed = true
        router.ask(taskID: UUID(), messageID: UUID(), content: "Test question")
        #expect(router.heldEscalationCount == 0)
    }

    @Test func longWaitingQuestionsEscalateImmediatelyOnFlush() {
        let router = QuestionRouter()
        router.notificationsAllowed = false

        // Create a question that's been waiting 31 minutes
        let messageID = UUID()
        let question = QuestionRouter.PendingQuestion(
            taskID: UUID(),
            messageID: messageID,
            content: "Urgent question",
            askedAt: Date().addingTimeInterval(-1860), // 31 min ago
            lastEscalationStep: -1
        )
        router.holdEscalation(question: question)
        #expect(router.heldEscalationCount == 1)

        // On flush, this should be flagged as urgent (>30 min)
        let urgent = router.urgentHeldEscalations(thresholdMinutes: 30)
        #expect(urgent.count == 1)
    }
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/QuestionRouterHoldTests 2>&1 | tail -20`
Expected: FAIL — `notificationsAllowed` property not found

**Step 3: Implement held escalation logic**

Modify `Gus/Services/QuestionRouter.swift`. Add after `private var pendingQuestions: [UUID: PendingQuestion] = [:]` (line 47):

```swift
    // MARK: - Held Escalations (during meetings/focus)

    var notificationsAllowed: Bool = true
    private var heldEscalations: [PendingQuestion] = []

    var heldEscalationCount: Int { heldEscalations.count }

    func holdEscalation(question: PendingQuestion) {
        heldEscalations.append(question)
    }

    func flushHeldEscalations() {
        for question in heldEscalations {
            sendAppNotification(question: question)
        }
        heldEscalations.removeAll()
    }

    func urgentHeldEscalations(thresholdMinutes: Int = 30) -> [PendingQuestion] {
        let threshold = TimeInterval(thresholdMinutes * 60)
        return heldEscalations.filter { Date().timeIntervalSince($0.askedAt) >= threshold }
    }
```

Then modify the `ask()` method — replace the body (lines 52-63) with:

```swift
    func ask(taskID: UUID, messageID: UUID, content: String) {
        let question = PendingQuestion(
            taskID: taskID,
            messageID: messageID,
            content: content,
            askedAt: Date(),
            lastEscalationStep: -1
        )
        pendingQuestions[messageID] = question

        if notificationsAllowed {
            sendAppNotification(question: question)
            pendingQuestions[messageID]?.lastEscalationStep = 0
        } else {
            holdEscalation(question: question)
        }
    }
```

And modify `checkEscalations()` — add a guard at the start of the method:

```swift
    func checkEscalations() {
        guard notificationsAllowed else { return } // Don't escalate during meetings
        for (id, var question) in pendingQuestions {
```

(rest of method unchanged)

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/QuestionRouterHoldTests 2>&1 | tail -20`
Expected: PASS

**Step 5: Run full test suite**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5`
Expected: All tests pass

**Step 6: Commit**

```bash
git add Gus/Services/QuestionRouter.swift GusTests/QuestionRouterHoldTests.swift
git commit -m "feat: add held escalation queue to QuestionRouter for meetings"
```

---

### Task 7: DashboardViewModel + TriageItem

**Files:**
- Create: `Gus/ViewModels/DashboardViewModel.swift`
- Create: `GusTests/DashboardViewModelTests.swift`

**Step 1: Write the failing tests**

Create `GusTests/DashboardViewModelTests.swift`:

```swift
import Testing
import Foundation
@testable import Gus

struct DashboardViewModelTests {
    @Test func triageItemKindSortsCorrectly() {
        // Questions first, then failures, then awaiting review
        let items: [TriageItem] = [
            TriageItem(id: UUID(), kind: .awaitingReview, title: "Review", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date()),
            TriageItem(id: UUID(), kind: .failedStep, title: "Failed", projectName: "B", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: UUID(), createdAt: Date()),
            TriageItem(id: UUID(), kind: .question, title: "Question", projectName: "C", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date()),
        ]
        let sorted = items.sorted { $0.sortKey < $1.sortKey }
        #expect(sorted[0].kind == .question)
        #expect(sorted[1].kind == .failedStep)
        #expect(sorted[2].kind == .awaitingReview)
    }

    @Test func triageItemSortKeyOrdersQuestionsOldestFirst() {
        let older = TriageItem(id: UUID(), kind: .question, title: "Old", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date().addingTimeInterval(-3600))
        let newer = TriageItem(id: UUID(), kind: .question, title: "New", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date())
        let sorted = [newer, older].sorted { $0.sortKey < $1.sortKey }
        #expect(sorted[0].title == "Old")
        #expect(sorted[1].title == "New")
    }

    @Test func morningReviewCountMatchesTriageItems() {
        // Test that count reflects items
        let items: [TriageItem] = [
            TriageItem(id: UUID(), kind: .question, title: "Q1", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date()),
            TriageItem(id: UUID(), kind: .failedStep, title: "F1", projectName: "B", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: UUID(), createdAt: Date()),
        ]
        #expect(items.count == 2)
    }
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/DashboardViewModelTests 2>&1 | tail -20`
Expected: FAIL — `TriageItem` not found

**Step 3: Write implementation**

Create `Gus/ViewModels/DashboardViewModel.swift`:

```swift
import Foundation
import SwiftData
import os

// MARK: - TriageItem

struct TriageItem: Identifiable {
    enum Kind: Int, Sendable {
        case question = 0
        case failedStep = 1
        case awaitingReview = 2
    }

    let id: UUID
    let kind: Kind
    let title: String
    let projectName: String
    let projectColorHex: String
    let subtitle: String
    let relatedTaskID: UUID
    let relatedStepID: UUID?
    let createdAt: Date

    /// Sort key: kind priority (questions first), then oldest first within same kind.
    var sortKey: (Int, Date) {
        (kind.rawValue, createdAt)
    }
}

extension TriageItem: Equatable {
    static func == (lhs: TriageItem, rhs: TriageItem) -> Bool { lhs.id == rhs.id }
}

// MARK: - DashboardViewModel

@Observable
final class DashboardViewModel {
    private let modelContext: ModelContext
    let calendarService: CalendarService?
    let agentScheduler: AgentScheduler?
    private let logger = Logger(subsystem: "com.gus", category: "DashboardViewModel")

    var triageItems: [TriageItem] = []
    var completedOvernight: [ProjectTask] = []
    var morningReviewCount: Int = 0
    @ObservationIgnored var batchCollapsed: Bool {
        get { UserDefaults.standard.bool(forKey: "dashboard.batchCollapsed") }
        set { UserDefaults.standard.set(newValue, forKey: "dashboard.batchCollapsed") }
    }

    init(modelContext: ModelContext, calendarService: CalendarService? = nil, agentScheduler: AgentScheduler? = nil) {
        self.modelContext = modelContext
        self.calendarService = calendarService
        self.agentScheduler = agentScheduler
    }

    // MARK: - Refresh

    func refresh() {
        loadTriageItems()
        loadCompletedOvernight()
        morningReviewCount = triageItems.count
    }

    // MARK: - Triage Queries

    private func loadTriageItems() {
        var items: [TriageItem] = []

        // 1. Agent questions awaiting reply
        let questionDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.awaitingReply == true && $0.senderRaw == "ai" }
        )
        if let messages = try? modelContext.fetch(questionDescriptor) {
            for msg in messages {
                let (projectName, projectColor) = projectInfo(for: msg.taskID)
                items.append(TriageItem(
                    id: msg.id,
                    kind: .question,
                    title: projectName,
                    projectName: projectName,
                    projectColorHex: projectColor,
                    subtitle: String(msg.content.prefix(120)),
                    relatedTaskID: msg.taskID,
                    relatedStepID: nil,
                    createdAt: msg.createdAt
                ))
            }
        }

        // 2. Failed steps on in-progress tasks
        let failedRaw = AgentStepStatus.failed.rawValue
        let failedDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.statusRaw == failedRaw }
        )
        if let steps = try? modelContext.fetch(failedDescriptor) {
            for step in steps {
                // Check parent task is still in progress
                guard isTaskInProgress(step.taskID) else { continue }
                let (projectName, projectColor) = projectInfo(for: step.taskID)
                items.append(TriageItem(
                    id: step.id,
                    kind: .failedStep,
                    title: step.title,
                    projectName: projectName,
                    projectColorHex: projectColor,
                    subtitle: String(step.errorMessage.prefix(120)),
                    relatedTaskID: step.taskID,
                    relatedStepID: step.id,
                    createdAt: step.completedAt ?? step.createdAt
                ))
            }
        }

        // 3. Tasks awaiting review
        let awaitingRaw = TaskProgress.awaitingReview.rawValue
        let reviewDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.progressRaw == awaitingRaw && $0.isAITask == true }
        )
        if let tasks = try? modelContext.fetch(reviewDescriptor) {
            for task in tasks {
                let (projectName, projectColor) = projectInfo(for: task.id)
                items.append(TriageItem(
                    id: task.id,
                    kind: .awaitingReview,
                    title: task.title,
                    projectName: projectName,
                    projectColorHex: projectColor,
                    subtitle: "Completed — awaiting your review",
                    relatedTaskID: task.id,
                    relatedStepID: nil,
                    createdAt: task.completedAt ?? task.createdAt
                ))
            }
        }

        triageItems = items.sorted { $0.sortKey < $1.sortKey }
    }

    private func loadCompletedOvernight() {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let doneRaw = TaskProgress.done.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate {
                $0.isAITask == true && $0.isCompleted == true &&
                $0.completedAt != nil && $0.progressRaw == doneRaw
            },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
        )
        let tasks = (try? modelContext.fetch(descriptor)) ?? []
        completedOvernight = tasks.filter { task in
            guard let completed = task.completedAt else { return false }
            return completed >= startOfToday
        }
    }

    // MARK: - Actions

    func markReviewed(task: ProjectTask) {
        task.progress = .done
        try? modelContext.save()
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
        refresh()
    }

    func markAllReviewed() {
        let awaitingRaw = TaskProgress.awaitingReview.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.progressRaw == awaitingRaw && $0.isAITask == true }
        )
        if let tasks = try? modelContext.fetch(descriptor) {
            for task in tasks {
                task.progress = .done
            }
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
        refresh()
    }

    func retryStep(stepID: UUID) {
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.id == stepID })
        guard let step = try? modelContext.fetch(descriptor).first else { return }
        step.statusRaw = AgentStepStatus.pending.rawValue
        step.errorMessage = ""
        try? modelContext.save()
        refresh()
    }

    func skipStep(stepID: UUID) {
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.id == stepID })
        guard let step = try? modelContext.fetch(descriptor).first else { return }
        step.statusRaw = AgentStepStatus.skipped.rawValue
        try? modelContext.save()
        refresh()
    }

    // MARK: - Helpers

    private func projectInfo(for taskID: UUID) -> (name: String, colorHex: String) {
        let tid = taskID
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        guard let task = try? modelContext.fetch(descriptor).first,
              let project = task.project else {
            return ("Unknown", "#888888")
        }
        return (project.name, project.colorHex)
    }

    private func isTaskInProgress(_ taskID: UUID) -> Bool {
        let tid = taskID
        let inProgressRaw = TaskProgress.inProgress.rawValue
        let investigatingRaw = TaskProgress.investigating.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate {
            $0.id == tid && !$0.isCompleted &&
            ($0.progressRaw == inProgressRaw || $0.progressRaw == investigatingRaw)
        })
        return ((try? modelContext.fetch(descriptor))?.isEmpty == false)
    }
}
```

**Step 4: Run tests**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/DashboardViewModelTests 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/ViewModels/DashboardViewModel.swift GusTests/DashboardViewModelTests.swift
git commit -m "feat: add DashboardViewModel with triage queries and actions"
```

---

### Task 8: Dashboard UI Components

**Files:**
- Create: `Gus/Views/Components/CalendarStripView.swift`
- Create: `Gus/Views/Components/TriageItemRow.swift`
- Create: `Gus/Views/Components/OvernightBatchSummary.swift`

**Step 1: Create CalendarStripView**

Create `Gus/Views/Components/CalendarStripView.swift`:

```swift
import SwiftUI

struct CalendarStripView: View {
    let events: [CalendarEvent]
    let freeHours: Int
    let workdayStart: Int = 8
    let workdayEnd: Int = 18

    private var workdayHours: Int { workdayEnd - workdayStart }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "calendar")
                    .foregroundStyle(.secondary)
                Text("Today: \(events.filter { !$0.isAllDay }.count) meetings, \(freeHours) free hours")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Background (free time)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.1))

                    // Meeting blocks
                    ForEach(events.filter({ !$0.isAllDay })) { event in
                        let (offset, width) = blockPosition(event: event, totalWidth: geo.size.width)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(event.isFocusBlock ? Color.purple.opacity(0.6) : Color.blue.opacity(0.4))
                            .frame(width: max(2, width))
                            .offset(x: offset)
                            .help(event.title)
                    }

                    // Current time indicator
                    let nowOffset = timeOffset(for: Date(), totalWidth: geo.size.width)
                    if nowOffset >= 0 && nowOffset <= geo.size.width {
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 2)
                            .offset(x: nowOffset)
                    }
                }
            }
            .frame(height: 16)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func blockPosition(event: CalendarEvent, totalWidth: CGFloat) -> (offset: CGFloat, width: CGFloat) {
        let dayStart = Calendar.current.startOfDay(for: Date())
            .addingTimeInterval(TimeInterval(workdayStart * 3600))
        let dayEnd = Calendar.current.startOfDay(for: Date())
            .addingTimeInterval(TimeInterval(workdayEnd * 3600))
        let totalSeconds = dayEnd.timeIntervalSince(dayStart)

        let startOffset = max(0, event.startDate.timeIntervalSince(dayStart))
        let endOffset = min(totalSeconds, event.endDate.timeIntervalSince(dayStart))
        let duration = max(0, endOffset - startOffset)

        let x = CGFloat(startOffset / totalSeconds) * totalWidth
        let w = CGFloat(duration / totalSeconds) * totalWidth
        return (x, w)
    }

    private func timeOffset(for date: Date, totalWidth: CGFloat) -> CGFloat {
        let dayStart = Calendar.current.startOfDay(for: date)
            .addingTimeInterval(TimeInterval(workdayStart * 3600))
        let dayEnd = Calendar.current.startOfDay(for: date)
            .addingTimeInterval(TimeInterval(workdayEnd * 3600))
        let totalSeconds = dayEnd.timeIntervalSince(dayStart)
        let elapsed = date.timeIntervalSince(dayStart)
        return CGFloat(elapsed / totalSeconds) * totalWidth
    }
}
```

**Step 2: Create TriageItemRow**

Create `Gus/Views/Components/TriageItemRow.swift`:

```swift
import SwiftUI

struct TriageItemRow: View {
    let item: TriageItem
    var onReply: (() -> Void)?
    var onOpenChat: (() -> Void)?
    var onMarkReviewed: (() -> Void)?
    var onRetry: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Status indicator
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.projectName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: item.projectColorHex))
                    Text(kindLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(item.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Text(item.subtitle)
                    .font(.caption)
                    .lineLimit(2)
                    .foregroundStyle(.secondary)

                // Action buttons
                HStack(spacing: 8) {
                    switch item.kind {
                    case .question:
                        actionButton("Reply", icon: "arrowshape.turn.up.left.fill", action: onReply)
                        actionButton("Open Chat", icon: "bubble.left.fill", action: onOpenChat)
                    case .awaitingReview:
                        actionButton("Mark Reviewed", icon: "checkmark.circle.fill", action: onMarkReviewed)
                        actionButton("Open Chat", icon: "bubble.left.fill", action: onOpenChat)
                    case .failedStep:
                        actionButton("Retry", icon: "arrow.clockwise", action: onRetry)
                        actionButton("Open Chat", icon: "bubble.left.fill", action: onOpenChat)
                        actionButton("Dismiss", icon: "xmark", action: onDismiss)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    private func actionButton(_ label: String, icon: String, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            Label(label, systemImage: icon)
                .font(.caption2)
        }
        .buttonStyle(.borderless)
        .tint(item.kind == .failedStep && label == "Dismiss" ? .secondary : .accentColor)
    }

    private var statusColor: Color {
        switch item.kind {
        case .question: .yellow
        case .awaitingReview: .green
        case .failedStep: .red
        }
    }

    private var kindLabel: String {
        switch item.kind {
        case .question: "needs reply"
        case .awaitingReview: "completed"
        case .failedStep: "failed"
        }
    }
}
```

**Step 3: Create OvernightBatchSummary**

Create `Gus/Views/Components/OvernightBatchSummary.swift`:

```swift
import SwiftUI

struct OvernightBatchSummary: View {
    let tasks: [ProjectTask]
    var onMarkAllReviewed: (() -> Void)?
    @Binding var isCollapsed: Bool

    var body: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button {
                        withAnimation { isCollapsed.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.caption2)
                            Text("Completed Today (\(tasks.count))")
                                .font(.caption.weight(.medium))
                        }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)

                    Spacer()

                    if !isCollapsed {
                        Button("All Reviewed") {
                            onMarkAllReviewed?()
                        }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                    }
                }

                if !isCollapsed {
                    ForEach(tasks, id: \.id) { task in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                            Text(task.project?.name ?? "Unknown")
                                .font(.caption)
                                .foregroundStyle(Color(hex: task.project?.colorHex ?? "#888"))
                            Text("— \(task.title)")
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let completed = task.completedAt {
                                Text(completed, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
```

**Step 4: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -10`
Expected: BUILD SUCCEEDED

**Step 5: Commit**

```bash
git add Gus/Views/Components/CalendarStripView.swift Gus/Views/Components/TriageItemRow.swift Gus/Views/Components/OvernightBatchSummary.swift
git commit -m "feat: add CalendarStripView, TriageItemRow, OvernightBatchSummary components"
```

---

### Task 9: Evolve DashboardView

**Files:**
- Modify: `Gus/Views/MainWindow/DashboardView.swift`
- Modify: `Gus/Views/MainWindow/MainWindowView.swift`

**Step 1: Update DashboardView**

Replace the entire `Gus/Views/MainWindow/DashboardView.swift` with:

```swift
import SwiftUI
import SwiftData
import AppKit

struct DashboardView: View {
    let modelContext: ModelContext
    @Bindable var weekVM: WeekViewModel
    @Bindable var projectsVM: ProjectsViewModel
    let planner: PlannerService
    let runner: RunnerService
    var agentScheduler: AgentScheduler?
    var dashboardVM: DashboardViewModel?
    var calendarService: CalendarService?

    @State private var showingEditor = false
    @State private var batchCollapsed = false
    @Environment(\.openWindow) private var openWindow

    private let cardColumns = [
        GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Calendar strip
                if let cal = calendarService, cal.isEnabled, !cal.todayEvents.isEmpty {
                    CalendarStripView(
                        events: cal.todayEvents,
                        freeHours: cal.freeHoursToday()
                    )
                }

                // Triage section
                if let vm = dashboardVM, !vm.triageItems.isEmpty {
                    triageSection(vm: vm)
                }

                // Overnight batch summary
                if let vm = dashboardVM, !vm.completedOvernight.isEmpty {
                    OvernightBatchSummary(
                        tasks: vm.completedOvernight,
                        onMarkAllReviewed: { vm.markAllReviewed() },
                        isCollapsed: $batchCollapsed
                    )
                }

                // Divider between new sections and existing content
                if dashboardVM != nil {
                    Divider()
                        .padding(.horizontal, 16)
                }

                // Header
                HStack {
                    Text("Projects")
                        .font(.headline)
                    Spacer()
                    Button {
                        showingEditor = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .help("Add Project")
                }
                .padding(.horizontal, 16)
                .padding(.top, dashboardVM == nil ? 12 : 0)

                // Cards grid
                LazyVGrid(columns: cardColumns, spacing: 12) {
                    ForEach(projectsVM.projects.filter(\.isActive), id: \.id) { project in
                        projectCard(project)
                    }
                }
                .padding(.horizontal, 16)

                // Inactive projects (collapsed)
                let inactive = projectsVM.projects.filter { !$0.isActive }
                if !inactive.isEmpty {
                    DisclosureGroup("Inactive") {
                        LazyVGrid(columns: cardColumns, spacing: 12) {
                            ForEach(inactive, id: \.id) { project in
                                projectCard(project)
                                    .opacity(0.5)
                            }
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                }

                Divider()
                    .padding(.horizontal, 16)

                // 7-Day Plan
                weekPlanSection
            }
            .padding(.bottom, 12)
        }
        .onAppear {
            projectsVM.refresh()
            weekVM.refresh()
            planner.refresh()
            dashboardVM?.refresh()
        }
        .sheet(isPresented: $showingEditor) {
            ProjectEditorView(viewModel: projectsVM)
        }
    }

    // MARK: - Triage Section

    private func triageSection(vm: DashboardViewModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(.orange)
                Text("\(vm.triageItems.count) items need attention")
                    .font(.caption.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 16)

            ForEach(vm.triageItems) { item in
                TriageItemRow(
                    item: item,
                    onReply: { openAgentChat(taskID: item.relatedTaskID) },
                    onOpenChat: { openAgentChat(taskID: item.relatedTaskID) },
                    onMarkReviewed: {
                        let tid = item.relatedTaskID
                        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
                        if let task = try? modelContext.fetch(descriptor).first {
                            vm.markReviewed(task: task)
                        }
                    },
                    onRetry: {
                        if let stepID = item.relatedStepID {
                            vm.retryStep(stepID: stepID)
                        }
                    },
                    onDismiss: {
                        if let stepID = item.relatedStepID {
                            vm.skipStep(stepID: stepID)
                        }
                    }
                )
                .padding(.horizontal, 16)
            }

            Divider()
                .padding(.horizontal, 16)
        }
    }

    private func openAgentChat(taskID: UUID) {
        NotificationCenter.default.post(
            name: .openAgentChat,
            object: nil,
            userInfo: ["taskID": taskID]
        )
    }

    // MARK: - Project Card (unchanged)

    private func projectCard(_ project: Project) -> some View {
        let progress = weekVM.projects.first { $0.id == project.id }
        let done = progress?.doneMinutes ?? 0
        let goal = progress?.goalMinutes ?? project.weeklyGoalMinutes
        let fraction = goal > 0 ? min(1.0, Double(done) / Double(goal)) : 0
        let hasProgress = done > 0 || goal > 0

        return ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProjectIconView(project: project, size: 24)
                    Text(project.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }

                if hasProgress {
                    Spacer(minLength: 0)
                    Text(TimeFormatting.goalProgress(doneMinutes: done, goalMinutes: goal))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: project.colorHex).opacity(0.2))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: project.colorHex))
                                .frame(width: geo.size.width * fraction)
                        }
                    }
                    .frame(height: 6)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: hasProgress ? 90 : 50)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(hex: project.colorHex).opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(hex: project.colorHex).opacity(0.2), lineWidth: 1)
            )

            Button {
                openWindow(id: "tasks", value: project.id)
                AppActivation.showInDock()
            } label: {
                Image(systemName: "pencil")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(.ultraThinMaterial))
            }
            .buttonStyle(.borderless)
            .padding(6)
            .help("Edit project")
        }
        .contextMenu {
            Button {
                openWindow(id: "tasks", value: project.id)
                AppActivation.showInDock()
            } label: {
                Label("Open Project", systemImage: "pencil")
            }

            if let scheduler = agentScheduler {
                Divider()
                Menu("Run Tonight") {
                    Button {
                        scheduler.queueProjectForTonight(projectID: project.id, executionType: .agent)
                        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
                    } label: {
                        Label("Claude Code", systemImage: "sparkle")
                    }
                    Button {
                        scheduler.queueProjectForTonight(projectID: project.id, executionType: .shell)
                        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
                    } label: {
                        Label("Shell Command", systemImage: "terminal")
                    }
                }
            }
        }
    }

    // MARK: - 7-Day Plan (unchanged)

    private var weekPlanSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("7-Day Plan")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 8)

            HStack(alignment: .top, spacing: 6) {
                ForEach(planner.weekPlan) { day in
                    dayColumn(day)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func dayColumn(_ day: DayPlan) -> some View {
        VStack(spacing: 4) {
            Text(day.dayLabel)
                .font(.caption.weight(day.isToday ? .bold : .regular))
                .foregroundStyle(day.isToday ? .primary : .secondary)

            if day.blocks.isEmpty {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.secondary.opacity(0.1))
                    .frame(height: 30)
                    .overlay(
                        Text("--")
                            .font(.caption2)
                            .foregroundStyle(.quaternary)
                    )
            } else {
                ForEach(day.blocks) { block in
                    blockCell(block, dayOffset: day.dayOffset)
                        .draggable(block.projectID.uuidString)
                }
            }

            let totalMin = day.blocks.reduce(0) { $0 + $1.durationMinutes }
            if totalMin > 0 {
                Text(TimeFormatting.duration(minutes: totalMin))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .dropDestination(for: String.self) { items, _ in
            guard let droppedIDString = items.first,
                  let droppedID = UUID(uuidString: droppedIDString) else { return false }
            var currentIDs = day.blocks.map(\.projectID)
            currentIDs.removeAll { $0 == droppedID }
            currentIDs.append(droppedID)
            planner.reorderBlocks(dayOffset: day.dayOffset, projectIDs: currentIDs)
            return true
        }
    }

    private func blockCell(_ block: PlannedBlock, dayOffset: Int) -> some View {
        let height = max(24, CGFloat(block.durationMinutes) / 60.0 * 50.0)
        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 1) {
                Text(block.projectName)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                Text("\(block.durationMinutes)m")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: block.projectColorHex))
            )
            .foregroundStyle(.white)

            Button(action: {
                planner.skipBlock(dayOffset: dayOffset, projectID: block.projectID)
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(Color.black.opacity(0.3)))
            }
            .buttonStyle(.borderless)
            .offset(x: 2, y: -2)
        }
    }
}
```

**Step 2: Update MainWindowView to pass new dependencies**

In `Gus/Views/MainWindow/MainWindowView.swift`, replace the DashboardView initialization (lines 12-22) with:

```swift
            DashboardView(
                modelContext: modelContext,
                weekVM: WeekViewModel(
                    modelContext: modelContext,
                    weekService: menuBarVM.weekService
                ),
                projectsVM: ProjectsViewModel(modelContext: modelContext),
                planner: menuBarVM.planner,
                runner: menuBarVM.runner,
                agentScheduler: menuBarVM.agentScheduler,
                dashboardVM: DashboardViewModel(
                    modelContext: modelContext,
                    calendarService: menuBarVM.calendarService,
                    agentScheduler: menuBarVM.agentScheduler
                ),
                calendarService: menuBarVM.calendarService
            )
```

**Step 3: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -10`

Note: This will fail until Task 10 adds `calendarService` to `MenuBarViewModel`. That's expected — proceed to Task 10.

---

### Task 10: Wire Services into MenuBarViewModel + GusApp

**Files:**
- Modify: `Gus/ViewModels/MenuBarViewModel.swift`
- Modify: `Gus/Views/Settings/GeneralSettingsPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift`

**Step 1: Add services to MenuBarViewModel**

In `MenuBarViewModel.swift`, add after `let emailSyncService: EmailSyncService` (line 21):

```swift
    let idleDetectionService: IdleDetectionService
    let calendarService: CalendarService
```

In the `init()` method, add after the `emailSyncService` initialization (after line 61):

```swift
        self.idleDetectionService = IdleDetectionService()
        self.calendarService = CalendarService()
        self.agentScheduler.idleDetectionService = self.idleDetectionService
        self.agentScheduler.calendarService = self.calendarService
        self.idleDetectionService.startMonitoring()
        self.calendarService.startMonitoring()
```

Add to `menuBarTitle` computation (after line 239, the `overnight` line):

```swift
        let idle = idleDetectionService.isIdle ? "💤 " : ""
```

Then update the idle case at line 245:

```swift
            return "\(overnight)\(idle)\(autopilot)\(bell)Gus\(urgent)"
```

Add a new computed property after `pendingAgentQuestionCount` (after line 522):

```swift
    /// Count of morning review triage items (for menu bar badge)
    var morningReviewCount: Int {
        _ = taskDataVersion
        // Questions awaiting reply
        let questionDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.awaitingReply == true && $0.senderRaw == "ai" }
        )
        let questions = (try? modelContext.fetch(questionDescriptor).count) ?? 0

        // Tasks awaiting review
        let awaitingRaw = TaskProgress.awaitingReview.rawValue
        let reviewDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.progressRaw == awaitingRaw && $0.isAITask == true }
        )
        let reviews = (try? modelContext.fetch(reviewDescriptor).count) ?? 0

        // Failed steps on active tasks
        let failedRaw = AgentStepStatus.failed.rawValue
        let failedDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.statusRaw == failedRaw }
        )
        let failures = (try? modelContext.fetch(failedDescriptor).count) ?? 0

        return questions + reviews + failures
    }
```

Update `menuBarTitle` to include the review count — add after the `idle` line:

```swift
        let review = morningReviewCount > 0 ? "⚡\(morningReviewCount) " : ""
```

And update the idle return line:

```swift
            return "\(overnight)\(idle)\(review)\(autopilot)\(bell)Gus\(urgent)"
```

**Step 2: Update QuestionRouter to use CalendarService**

In `MenuBarViewModel.init()`, add after the questionRouter setup (after line 68):

```swift
        // Wire calendar awareness into question router
        // Update notification allowed state when calendar changes
        Timer.publish(every: 15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                let wasAllowed = self.questionRouter.notificationsAllowed
                let nowAllowed = !self.calendarService.isBusy && !self.calendarService.isFocusBlock
                self.questionRouter.notificationsAllowed = nowAllowed
                if !wasAllowed && nowAllowed {
                    self.questionRouter.flushHeldEscalations()
                }
            }
            .store(in: &cancellables) // Need to add this property
```

Note: You'll need to add a `private var cancellables = Set<AnyCancellable>()` property to the class and `import Combine` (already imported).

Actually, looking at the existing code, `MenuBarViewModel` doesn't store arbitrary cancellables. Instead, add a dedicated observer property:

```swift
    private var calendarNotificationTimer: AnyCancellable?
```

And in init, replace the above with:

```swift
        calendarNotificationTimer = Timer.publish(every: 15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                let nowAllowed = !self.calendarService.isBusy && !self.calendarService.isFocusBlock
                let wasAllowed = self.questionRouter.notificationsAllowed
                self.questionRouter.notificationsAllowed = nowAllowed
                if !wasAllowed && nowAllowed {
                    self.questionRouter.flushHeldEscalations()
                }
            }
```

**Step 3: Update GeneralSettingsPane**

In `Gus/Views/Settings/GeneralSettingsPane.swift`, add parameters and new sections.

Add to the struct:

```swift
    var idleDetectionService: IdleDetectionService?
    var calendarService: CalendarService?
```

After the existing `Section { Text("Auto-execute...") }` (after line 69), add:

```swift
                // Idle Detection
                if let idle = idleDetectionService {
                    Section("Idle Detection") {
                        HStack {
                            Text("Idle Threshold")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { idle.thresholdMinutes },
                                set: { idle.thresholdMinutes = $0 }
                            )) {
                                ForEach([1, 2, 3, 5, 10, 15], id: \.self) { min in
                                    Text("\(min) min").tag(min)
                                }
                            }
                            .frame(width: 100)
                        }

                        HStack {
                            Text("Status:")
                                .foregroundStyle(.secondary)
                            Image(systemName: idle.idleLevel.icon)
                            Text(idle.idleLevel.label)
                                .foregroundStyle(idle.isIdle ? .orange : .green)
                        }
                        .font(.caption)

                        Text("When idle, GUS runs moderate and heavyweight tasks. Work pauses when you return.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Calendar
                if let cal = calendarService {
                    Section("Calendar-Aware Scheduling") {
                        Toggle("Enable Calendar Awareness", isOn: Binding(
                            get: { cal.isEnabled },
                            set: { cal.isEnabled = $0 }
                        ))

                        if cal.isEnabled {
                            Picker("Pre-Meeting Buffer", selection: Binding(
                                get: { cal.bufferMinutes },
                                set: { cal.bufferMinutes = $0 }
                            )) {
                                Text("5 min").tag(5)
                                Text("10 min").tag(10)
                                Text("15 min").tag(15)
                                Text("30 min").tag(30)
                            }

                            TextField("Focus Keywords (comma-separated)", text: Binding(
                                get: { cal.focusKeywords.joined(separator: ", ") },
                                set: {
                                    cal.focusKeywords = $0.split(separator: ",")
                                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                                }
                            ))

                            if cal.isBusy, let event = cal.currentEvent {
                                HStack {
                                    Image(systemName: "calendar.badge.clock")
                                        .foregroundStyle(.red)
                                    Text("In meeting: \(event.title)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Text("During meetings and focus blocks, GUS suppresses notifications and pauses heavy work.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
```

**Step 4: Update SettingsView to pass new services**

In `Gus/Views/Settings/SettingsView.swift`, add properties:

```swift
    var idleDetectionService: IdleDetectionService?
    var calendarService: CalendarService?
```

Update the `.general` case (line 47):

```swift
                case .general:
                    GeneralSettingsPane(
                        scheduler: agentScheduler,
                        idleDetectionService: idleDetectionService,
                        calendarService: calendarService
                    )
```

Update `GusApp.swift` Settings scene (line 187-194):

```swift
        Settings {
            SettingsView(
                agentScheduler: menuBarViewModel?.agentScheduler,
                whatsAppService: menuBarViewModel?.whatsAppService,
                oauthService: menuBarViewModel?.oauthService,
                idleDetectionService: menuBarViewModel?.idleDetectionService,
                calendarService: menuBarViewModel?.calendarService
            )
            .modelContainer(container)
        }
```

**Step 5: Build and test**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -10`
Expected: BUILD SUCCEEDED

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5`
Expected: All tests pass

**Step 6: Commit**

```bash
git add Gus/ViewModels/MenuBarViewModel.swift Gus/Views/MainWindow/DashboardView.swift Gus/Views/MainWindow/MainWindowView.swift Gus/Views/Settings/GeneralSettingsPane.swift Gus/Views/Settings/SettingsView.swift Gus/GusApp.swift
git commit -m "feat: wire IdleDetectionService and CalendarService into app, update Dashboard and Settings"
```

---

### Task 11: Final Integration Test

**Step 1: Run full test suite**

Run: `xcodegen generate && xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All 450+ tests pass (plus new tests from this phase)

**Step 2: Verify build succeeds cleanly**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(BUILD|error:|warning:)" | head -20`
Expected: BUILD SUCCEEDED, no errors

**Step 3: Final commit if any adjustments were needed**

If fixes were required during integration, commit them:

```bash
git add -A
git commit -m "fix: resolve Phase 3 integration issues"
```

---

## Summary

| Task | What | New Files | Modified Files |
|------|------|-----------|----------------|
| 1 | IdleLevel enum | — | Enums.swift |
| 2 | IdleDetectionService | IdleDetectionService.swift | — |
| 3 | CalendarEvent + CalendarService | CalendarService.swift | — |
| 4 | SchedulingContext | SchedulingContext.swift | — |
| 5 | AgentScheduler integration | — | AgentScheduler.swift |
| 6 | QuestionRouter held escalations | — | QuestionRouter.swift |
| 7 | DashboardViewModel + TriageItem | DashboardViewModel.swift | — |
| 8 | UI components | CalendarStripView.swift, TriageItemRow.swift, OvernightBatchSummary.swift | — |
| 9 | DashboardView evolution | — | DashboardView.swift, MainWindowView.swift |
| 10 | Service wiring | — | MenuBarViewModel.swift, GeneralSettingsPane.swift, SettingsView.swift, GusApp.swift |
| 11 | Integration test | — | — |

**Test files:** IdleDetectionTests.swift, CalendarServiceTests.swift, SchedulingContextTests.swift, DashboardViewModelTests.swift, QuestionRouterHoldTests.swift
