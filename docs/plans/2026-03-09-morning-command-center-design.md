# Phase 3: Morning Command Center — Design

**Date:** 2026-03-09
**Scope:** Idle Detection, Calendar-Aware Scheduling, Morning Review Dashboard
**Approach:** Layered Services — independent @Observable services feeding into AgentScheduler via SchedulingContext

---

## Overview

Three features that make Jimmy's mornings effortless and his agents smarter about when to work:

1. **Idle Detection** — detects when Jimmy steps away, runs moderate/heavyweight tasks during breaks
2. **Calendar-Aware Scheduling** — reads EventKit calendars, pauses agents during meetings, suppresses notifications during focus blocks
3. **Morning Review Dashboard** — evolves the existing Dashboard tab into a triage inbox so Jimmy can process overnight results in 5 minutes

---

## 1. Idle Detection Service

**`Gus/Services/IdleDetectionService.swift`** — `@Observable`, `@unchecked Sendable`

**Mechanism:**
- Queries `CGEventSource.secondsSinceLastEventType(.combinedSessionState, .any)` every 15 seconds via `Timer.publish`
- No special permissions needed (CGEventSource works from user-space)

**Exposed properties:**
- `idleSeconds: TimeInterval` — raw idle time
- `isIdle: Bool` — idle > threshold
- `idleLevel: IdleLevel` — `.active`, `.idle` (>threshold), `.deepIdle` (>30 min)

**New enum `IdleLevel`** in Enums.swift:
```swift
enum IdleLevel: String, Codable, CaseIterable, Sendable {
    case active, idle, deepIdle
}
```

**Settings:** Slider in General Settings — "Idle threshold" (1-15 min, default 5).

**Integration with AgentScheduler:**
- When `idleLevel >= .idle`: scheduler treats moderate/heavyweight tasks as eligible (same as overnight window)
- When user returns (idle → active): pause heavyweight tasks mid-step, let moderate tasks finish current step then pause
- Lightweight tasks unaffected by idle state

**UserDefaults key:** `"idle.thresholdMinutes"` (Int, default 5)

---

## 2. Calendar-Aware Scheduling

**`Gus/Services/CalendarService.swift`** — `@Observable`, `@unchecked Sendable`

**EventKit integration:**
- Request read-only access via `EKEventStore.requestFullAccessToEvents()`
- Fetch today's events on launch + refresh every 5 minutes via `Timer.publish`
- Listen for `EKEventStoreChanged` notification for real-time calendar updates
- Read-only — GUS never creates, modifies, or deletes calendar events

**Exposed properties:**
- `todayEvents: [CalendarEvent]`
- `currentEvent: CalendarEvent?` — event happening right now
- `nextEvent: CalendarEvent?` — next upcoming event today
- `minutesUntilNextEvent: Int?`
- `isBusy: Bool` — in a meeting right now
- `isInPreMeetingBuffer: Bool` — next event starts within buffer window

**New struct `CalendarEvent`** (not SwiftData — ephemeral, re-fetched):
```swift
struct CalendarEvent: Identifiable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarName: String
    let isFocusBlock: Bool
}
```

**Focus block detection:** Events with title containing configurable keywords ("focus", "deep work", "do not disturb", "blocked") tagged `isFocusBlock = true`.

**Scheduling behavior:**
- Busy (in meeting): lightweight tasks only, suppress all notifications
- Pre-meeting buffer (configurable, default 15 min): don't start new moderate/heavyweight tasks
- Focus block: zero notifications, lightweight tasks only
- Meeting ends: deliver queued notifications in batch, resume normal scheduling

**Integration with QuestionRouter:**
- When busy: hold all escalations in a queue
- When meeting ends: flush held escalations immediately
- Exception: questions waiting > 30 min AND meeting ends → escalate immediately

**Settings in General Settings pane:**
- Toggle: "Calendar-aware scheduling" (on/off)
- Pre-meeting buffer picker: 5 / 10 / 15 / 30 min
- Focus block keywords: editable text field (comma-separated)
- Calendar picker: checkboxes per calendar

**UserDefaults keys:**
- `"calendar.enabled"` (Bool, default true)
- `"calendar.bufferMinutes"` (Int, default 15)
- `"calendar.focusKeywords"` (String, default "focus,deep work,do not disturb,blocked")
- `"calendar.selectedCalendarIDs"` (String, comma-separated)

---

## 3. Morning Review Dashboard

The existing `DashboardView` evolves. New triage sections at top, existing project summaries below.

### Layout

```
┌─────────────────────────────────────────────────┐
│ 📅 Today: 3 meetings, 4 free hours              │  Calendar strip
│ ░░░░██░░░░░░██████░░░░░░██░░░░░░░░░░░░░░░░░░░░ │
├─────────────────────────────────────────────────┤
│ ⚡ 3 items need attention                        │  Triage section
│                                                   │  (collapsible)
│ 🟡 TrueFood: "Which database should I use?"     │
│    [Reply]  [Open Chat]                          │
│                                                   │
│ 🟢 ShopJimmy: Report completed ✓                │
│    [Mark Reviewed]  [Open Chat]                  │
│                                                   │
│ 🔴 BrightPk: Step 3 failed — API timeout        │
│    [Retry]  [Open Chat]  [Dismiss]               │
├─────────────────────────────────────────────────┤
│ Completed Overnight (5)            [All Reviewed]│  Batch summary
│ ✓ TrueFood — Write Q3 report         12 min     │  (collapsible)
│ ✓ ShopJimmy — Update inventory        8 min     │
│ ...                                              │
├─────────────────────────────────────────────────┤
│ [Existing project summaries, week plan, etc.]    │  Current dashboard
└─────────────────────────────────────────────────┘
```

### Triage Section — "Needs Attention"

Queries three sources:
1. **Agent questions** — `TaskMessage` where `awaitingReply == true`, `senderRaw == "ai"`. Actions: Reply, Open Chat.
2. **Completed tasks awaiting review** — `ProjectTask` where `progressRaw == "awaitingReview"`. Actions: Mark Reviewed, Open Chat.
3. **Failed steps** — `AgentStep` where `statusRaw == "failed"`, parent task still in progress. Actions: Retry, Open Chat, Dismiss.

Sorted: questions first (oldest first), then failures, then awaiting review.

Collapses to zero height when no items exist.

### Batch Summary — "Completed Overnight"

Queries `ProjectTask` where `completedAt` is today, `isAITask == true`. Shows task title, project, duration. "Mark All Reviewed" button.

Collapsible, state persisted via `@AppStorage("dashboard.batchCollapsed")`.

### Calendar Strip

Horizontal bar showing today's schedule. Meeting blocks colored, free time light. Current time vertical indicator. Total free hours count. Tooltip on hover for meeting title. Data from `CalendarService.todayEvents`.

### Menu Bar Badge

`MenuBarViewModel` gets `morningReviewCount` — count of triage items. Shown as "⚡3" in menu bar title when > 0.

### New ViewModel

**`Gus/ViewModels/DashboardViewModel.swift`** — `@Observable` with `ModelContext`

Injected: `CalendarService`, `IdleDetectionService`, `AgentScheduler`

Properties: `triageItems: [TriageItem]`, `completedOvernight: [ProjectTask]`, `morningReviewCount: Int`

Methods: `markReviewed(task:)`, `retryStep(step:)`, `skipStep(step:)`, `markAllReviewed()`, `refresh()`

**New struct `TriageItem`** (view model, not persisted):
```swift
struct TriageItem: Identifiable {
    enum Kind { case question, awaitingReview, failedStep }
    let id: UUID
    let kind: Kind
    let title: String
    let projectName: String
    let projectColorHex: String
    let subtitle: String
    let relatedTaskID: UUID
    let relatedStepID: UUID?
    let createdAt: Date
}
```

---

## 4. Wiring — SchedulingContext

**`Gus/Models/SchedulingContext.swift`**

Lightweight struct that answers "what's allowed right now":

```swift
struct SchedulingContext {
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
    var allowsNotifications: Bool {
        !isBusy && !isFocusBlock
    }
}
```

AgentScheduler calls `buildSchedulingContext()` before each scheduling decision, pulling from IdleDetectionService, CalendarService, and existing overnight window logic.

---

## 5. Service Initialization

In `GusApp.swift`:
```
IdleDetectionService()              ← no dependencies
CalendarService()                   ← no dependencies
AgentScheduler(idle:, calendar:)    ← receives both
DashboardViewModel(calendar:, scheduler:, modelContext:)
MenuBarViewModel(scheduler:, ...)   ← gets morningReviewCount
```

---

## File Inventory

### New Files (7)

| File | Type | Purpose |
|------|------|---------|
| `Gus/Services/IdleDetectionService.swift` | Service | CGEventSource idle time tracking |
| `Gus/Services/CalendarService.swift` | Service | EventKit calendar read + busy/focus detection |
| `Gus/Models/SchedulingContext.swift` | Struct | "What's allowed right now" decision struct |
| `Gus/ViewModels/DashboardViewModel.swift` | ViewModel | Triage queries, batch summary, review actions |
| `Gus/Views/Components/CalendarStripView.swift` | View | Horizontal today-schedule bar |
| `Gus/Views/Components/TriageItemRow.swift` | View | Individual triage item with action buttons |
| `Gus/Views/Components/OvernightBatchSummary.swift` | View | Completed task list with Mark All Reviewed |

### Modified Files (7)

| File | Change |
|------|--------|
| `Gus/Models/Enums.swift` | Add `IdleLevel` enum |
| `Gus/Services/AgentScheduler.swift` | Accept idle/calendar services, use SchedulingContext for eligibility |
| `Gus/Services/QuestionRouter.swift` | Add held escalation queue, flush on meeting end |
| `Gus/Views/MainWindow/DashboardView.swift` | Add triage, batch summary, calendar strip sections |
| `Gus/ViewModels/MenuBarViewModel.swift` | Add morningReviewCount, ⚡ badge |
| `Gus/Views/Settings/GeneralSettingsPane.swift` | Add idle and calendar settings sections |
| `Gus/GusApp.swift` | Init new services, wire dependencies |

### Test Files (5)

| File | Coverage |
|------|----------|
| `GusTests/IdleDetectionTests.swift` | Threshold logic, level transitions, active detection |
| `GusTests/CalendarServiceTests.swift` | Event parsing, busy detection, buffer calc, focus keywords |
| `GusTests/SchedulingContextTests.swift` | All combinations → allows heavyweight/moderate/notifications |
| `GusTests/DashboardViewModelTests.swift` | Triage queries, mark reviewed, retry, batch summary |
| `GusTests/QuestionRouterHoldTests.swift` | Hold during meeting, flush on end, 30-min override |

---

## Success Criteria

1. Jimmy opens laptop in morning → Dashboard shows triage items with action buttons, completed overnight section, calendar strip
2. All triage items have inline actions (Reply, Mark Reviewed, Retry, Dismiss) — no need to navigate away
3. "Mark All Reviewed" clears the completed batch in one click
4. Menu bar shows "⚡3" when 3 items need attention, disappears when cleared
5. Jimmy steps away for 5+ min → GUS starts running moderate/heavyweight tasks
6. Jimmy returns → heavyweight tasks pause gracefully, no jarring behavior
7. During a calendar meeting → agents run lightweight only, no WhatsApp pings
8. Meeting ends → queued notifications deliver in batch
9. Focus block on calendar → zero interruptions
10. 15 min before a meeting → no new heavyweight tasks started
11. All existing 450+ tests continue to pass
