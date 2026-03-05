# FlowShift — Design Document

**Date:** 2026-03-05
**Status:** Approved
**Tagline:** "Commit to the work. The clock can move."

---

## Overview

FlowShift is a macOS menu bar app that tracks weekly project commitments through focus blocks. It is not a calendar or pomodoro timer — it's a weekly commitment allocator with a live focus runner. Pause/interruptions shift the schedule; time is preserved for the project.

## Technology Decisions

| Decision | Choice |
|----------|--------|
| Language | Swift |
| UI Framework | SwiftUI |
| macOS Target | 15+ (Sequoia) |
| Persistence | SwiftData |
| Architecture | Pure SwiftData + MVVM |
| Notifications | Native macOS (UserNotifications) + in-app visual alerts |

## Data Models (SwiftData)

### Project (`@Model`)
- `name: String`
- `colorHex: String`
- `isActive: Bool` (default true)
- `weeklyGoalMinutes: Int`
- `allowOverGoal: Bool` (default true)
- `minBlockMinutes: Int` (default 30)
- `preferredBlockMinutes: Int` (default 60)
- `maxBlockMinutes: Int` (default 120)
- `priorityBoost: Double` (default 1.0)
- `createdAt: Date`
- `updatedAt: Date`
- Relationships: `rules: ProjectRules` (1:1), `sessions: [Session]` (1:many)

### ProjectRules (`@Model`)
- `dayMask: Int` — bitmask (Mon=1, Tue=2, Wed=4, Thu=8, Fri=16, Sat=32, Sun=64)
- `bucketMask: Int` — bitmask (daytime=1, evening=2, weekend=4)
- `preferBucketMask: Int` (default 0)
- `weekendPreferenceWeight: Double` (default 1.0)
- `enforcementMode: EnforcementMode` (.hard / .soft)
- Relationship: `project: Project`

### Week (`@Model`)
- `startDate: Date`
- `endDate: Date`
- `isCleared: Bool` (default false)
- `clearedAt: Date?`
- Relationship: `overrides: [WeeklyOverride]`

### WeeklyOverride (`@Model`)
- `carryoverMinutes: Int` (default 0)
- `adjustedGoalMinutes: Int?`
- Relationships: `week: Week`, `project: Project`

### Session (`@Model`)
- `startTimestamp: Date`
- `endTimestamp: Date`
- `activeSeconds: Int`
- `pausedSeconds: Int` (default 0)
- `note: String?`
- Relationship: `project: Project`

### PlanQueueItem (`@Model`)
- `suggestedMinutes: Int`
- `bucket: Int`
- `status: QueueItemStatus` (queued/active/done/skipped)
- `createdAt: Date`
- Relationships: `week: Week`, `project: Project`

### Enums
- `TimeBucket`: `.daytime`, `.evening`, `.weekend`
- `EnforcementMode`: `.hard`, `.soft`
- `CarryoverMode`: `.none`, `.limited`, `.full`
- `QueueItemStatus`: `.queued`, `.active`, `.done`, `.skipped`
- `RunnerState`: `.idle`, `.running`, `.paused`

### Settings (UserDefaults / @AppStorage)
- `weekStartDay: Int` (default 2 = Monday, configurable)
- `weekendDefinition: Int` (0 = Sat-Sun, 1 = Fri evening-Sun)
- `carryoverMode: CarryoverMode`
- `showFloatingWidget: Bool`

## Project Structure

```
FlowShift/
├── FlowShiftApp.swift
├── Models/
│   ├── Project.swift
│   ├── ProjectRules.swift
│   ├── Week.swift
│   ├── WeeklyOverride.swift
│   ├── Session.swift
│   ├── PlanQueueItem.swift
│   └── Enums.swift
├── Services/
│   ├── PlannerService.swift
│   ├── RunnerService.swift
│   ├── WeekService.swift
│   └── BucketService.swift
├── ViewModels/
│   ├── MenuBarViewModel.swift
│   ├── TodayViewModel.swift
│   ├── WeekViewModel.swift
│   ├── ProjectsViewModel.swift
│   └── HistoryViewModel.swift
├── Views/
│   ├── MenuBar/
│   │   └── MenuBarView.swift
│   ├── MainWindow/
│   │   ├── MainWindowView.swift
│   │   ├── TodayView.swift
│   │   ├── WeekView.swift
│   │   ├── ProjectsView.swift
│   │   ├── ProjectEditorView.swift
│   │   └── HistoryView.swift
│   └── Widget/
│       └── FloatingWidgetView.swift
├── Utilities/
│   ├── TimeFormatting.swift
│   ├── ColorExtensions.swift
│   └── DateExtensions.swift
└── Resources/
    └── Assets.xcassets
```

## Runner State Machine

### States
- **Idle**: No active block. Menu bar shows "FlowShift" or next suggestion.
- **Running**: Countdown active. `remainingSeconds` ticks down via 1s Timer.
- **Paused**: `remainingSeconds` frozen. Timer stops firing.

### Transitions
- `start(project, duration)`: Idle → Running. Sets `remainingSeconds = duration * 60`, `targetEnd = now + remainingSeconds`.
- `pause()`: Running → Paused. Freezes `remainingSeconds = targetEnd - now`.
- `resume()`: Paused → Running. Recomputes `targetEnd = now + remainingSeconds`.
- `extend(minutes)`: Running/Paused → same state. Adds minutes (snapped to granularity) to `remainingSeconds`.
- `finish()`: Running/Paused → Idle. Creates Session log entry. Triggers planner recomputation.
- `switch(project)`: Finish current + start new.

### Alerts
- At 300 seconds remaining: notification + menu bar flash.
- At 0 seconds: timer stops, menu bar shows "0:00" and flashes. No auto-switch. Dropdown shows: Finish & Log, Extend, Switch to next.

### Schedule Shifting
Queue items are stored as durations. Displayed timeline computed at render time by accumulating durations from `now`. Pause/extend automatically shifts displayed times.

## Planner Algorithm

### Per-project metrics
```
goal = weeklyGoalMinutes + carryoverMinutes + (adjustedGoalMinutes ?? 0)
done = sum(sessions this week).activeSeconds / 60
remaining = max(0, goal - done)
allowedToday = (dayMask & currentDayBit) != 0 && (bucketMask & currentBucketBit) != 0
allowedDaysLeft = count remaining days where (dayMask & dayBit) != 0
urgency = remaining / max(1, allowedDaysLeft)
```

### Staleness
```
hoursSinceLastSession = min(72, hours since most recent session end)
staleness = min(1.0, hoursSinceLastSession / 24.0)
```

### Bucket preference multiplier
```
currentBucket not in bucketMask → 0.0 (ineligible)
currentBucket in preferBucketMask → 1.25
currentBucket allowed but not preferred → 0.90
```

### Final score
```
score = (urgency * 1.0) + (staleness * 30.0) + (remaining > 0 ? 10.0 : 0.0)
score *= priorityBoost
score *= bucketPrefMultiplier
```

### Eligibility
- bucketPrefMultiplier == 0.0 → skip
- remaining == 0 && !allowOverGoal → skip
- remaining == 0 && allowOverGoal → eligible, score *= 0.1

### Block duration selection
```
duration = preferredBlockMinutes
duration = clamp(duration, minBlockMinutes, maxBlockMinutes)
if remaining < preferredBlockMinutes:
    duration = max(minBlockMinutes, roundToGranularity(remaining))
```

### Queue generation
Sort eligible projects by score descending. Pick top → add to queue with computed duration → subtract duration from remaining → re-score → repeat until 3-7 items or all ineligible.

### Trigger points
App launch, block finish, manual start, opening Today view, every 15 minutes if idle.

## UI Surfaces

### Menu Bar (MenuBarExtra, .window style)
**Label:**
- Idle: `◉ FlowShift`
- Running: `● ProjectName | mm:ss` (project color dot)
- Paused: `⏸ ProjectName | mm:ss`

**Dropdown:** Pause/Resume, Extend (+10m/+15m), Finish & Log, Quick Note, Next suggestion, Switch project list, Open FlowShift, Quit.

### Main Window (4 tabs)
- **Today**: Queue with Start buttons, live countdown for current block
- **Week**: Progress bars per project (done/goal), behind/on-track indicator
- **Projects**: CRUD editor with all project fields
- **History**: Sessions grouped by day

### Floating Widget
~200x80px always-on-top window. Project color bar, name, large countdown. Pulse animation at 5 min remaining. Togglable from settings.

### Color Theme
- Light: bg #F7F7F8, surface #FFFFFF, text #0C0D0E
- Dark: bg #0F1115, surface #171A21, text #F2F4F8
- Project colors: ShopJimmy #2D7FF9, TrueFood #29C07F, BrightPink #E44BD8, Cleaning #F6B73C, Rammy #8B6CFF

## Week Logic & Carryover

### Week rollover
On app launch / periodically: check if `currentDate >= currentWeek.endDate`. If yes:
1. Compute shortfall per project: `max(0, effectiveGoal - minutesLogged)`
2. Apply carryover: none → 0, full → shortfall, limited → min(shortfall, limit)
3. Create new Week + WeeklyOverride records

### Clear button
Sets `week.isCleared = true`, zeros carryover, optionally resets adjusted goals.

### Week start
Configurable (Monday default). Stored in UserDefaults.

### Weekend definition
Configurable: Sat-Sun only, or Fri 17:00-Sun 23:59 (default). BucketService uses this to determine current bucket.

## Time Buckets
- Weekday Daytime: 09:00-17:00
- Weekday Evening: 17:00-23:30
- Weekend: per weekend definition setting

Bitmask: daytime=1, evening=2, weekend=4
Days bitmask: Mon=1, Tue=2, Wed=4, Thu=8, Fri=16, Sat=32, Sun=64

## Seed Data
5 projects pre-loaded for demo/validation:

| Project | Goal | Days | Buckets | Preferred | Block Size |
|---------|------|------|---------|-----------|------------|
| ShopJimmy | 7h/week | Mon-Fri | daytime | daytime | 60m pref |
| TrueFood | 20h/week | Mon-Sun | daytime,evening | daytime | 60m pref |
| BrightPink | 15h/week | Mon-Fri | daytime | daytime | 60m pref |
| Cleaning | 4h/week | Mon-Sun | daytime,evening,weekend | weekend | 60m pref |
| Rammy | 3h/week | Sat-Sun | weekend | weekend | 90m pref |

## MVP Acceptance Criteria
1. User can define projects with weekly hours and constraints.
2. App suggests next block based on remaining time and constraints.
3. Timer runs in menu bar; pause/extend shifts displayed schedule.
4. Completing a block logs time, updates progress, updates suggestions.
5. No suggesting outside allowed days or buckets.
6. Soft preferences bias but don't hard-force (unless configured).
7. Week starts configurable; carryover works; clear button resets.
8. Manual override always available.

## Phases
- **Phase 1 (MVP)**: Models, persistence, Projects editor, Runner, Week progress, Planner, Menu bar UI, Floating widget
- **Phase 2**: Quick notes, 5-min warning, better queue rendering, clear carryover UI, weekend toggle
- **Phase 3**: Calendar integration, context actions, widget polish, reports
