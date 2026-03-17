# Waiting-On State Machine (4C) Design Spec

## Goal

Structured waiting states on tasks with reactive auto-unblock triggers — so tasks blocked on people, external dependencies, other tasks, or future dates automatically resume when the blocker clears.

## Context

GUS tasks can get blocked for reasons beyond the agent's control: waiting for a human to review something, waiting for a client to send credentials, waiting for another task to finish, or waiting for a specific date. Currently the only mechanism is `waitingOnName: String?` on ProjectTask — an unstructured string with no type information, no auto-unblock, and no audit trail.

The scheduler already handles `awaitingHuman` as a progress state (for questions routed through QuestionRouter), and AgentStep has unused `dependsOnStepIDs` infrastructure. This feature adds task-level structured waiting with reactive unblock.

## Design Decisions

- **Enum on ProjectTask, not a separate service** — the 4 waiting states are simple enough to live as a JSON-encoded field on the task model. No dedicated WaitingStateManager needed.
- **Reactive unblock, not polling** — email reply unblocks fire when email sync completes, task completion unblocks fire immediately when the blocking task finishes. Only schedule unblocks use the 30-min DMS timer (acceptable latency for date-based triggers).
- **AI-suggested, human-confirmed** — the pipeline detects blocking language in LLM responses and suggests a waiting state via task chat. User must confirm before it takes effect. No auto-setting.
- **Email matching: address + thread ID** — stores email address for sender-based matching and thread ID for thread-based matching. Both checked on email sync. Covers email-originated tasks (thread match) and manually-set waits (address match).
- **Unblocked Today as lightweight surface** — since Morning Review doesn't exist yet, unblocked tasks surface via a dashboard section and menu bar badge. Future Morning Review queries the same method.

---

## Data Model

### WaitingState (`Gus/Models/WaitingState.swift`)

Strongly-typed enum with associated values. Conforms to `Codable`, `Sendable`, `Equatable`.

```swift
enum WaitingState: Codable, Sendable, Equatable {
    case waitingOnHuman(name: String, emailAddress: String?)
    case waitingOnExternal(description: String, emailAddress: String?, emailThreadID: String?)
    case waitingOnTask(taskID: UUID, taskTitle: String)
    case waitingOnSchedule(date: Date, reason: String)
}
```

Each case carries metadata for both display and auto-unblock matching:
- `emailAddress` on human/external — for email reply matching
- `emailThreadID` on external — for thread-based matching (email-originated tasks)
- `taskTitle` on waitingOnTask — display without fetching the other task
- `date` + `reason` on schedule — timer-based unblock and display

### ProjectTask changes (`Gus/Models/ProjectTask.swift`)

New fields:
- `waitingStateData: Data = Data()` — JSON-encoded `WaitingState?`
- `waitingStateSince: Date? = nil` — when the waiting state was set
- `unblockedAt: Date? = nil` — when auto-unblock fired

Computed property:
- `waitingState: WaitingState?` — get/set through JSON encode/decode (matching existing `dependsOnStepIDs` pattern on AgentStep)

Updated computed property:
- `isWaitingOn: Bool` — returns `waitingState != nil || (waitingOnName != nil && !waitingOnName!.isEmpty)` during migration period (supports both old and new data). Once `waitingOnName` is removed in a future cleanup, simplifies to `waitingState != nil`.

Existing `waitingOnName: String?` stays as deprecated — existing UI reads it, remove in future cleanup.

### AuditEventKind addition (`Gus/Models/AuditEventKind.swift`)

New case:
```swift
case taskUnblocked(previousState: String, waitedSeconds: Double)
```

`previousState` is human-readable (e.g., "Waiting on John (john@acme.com)") for the audit trail without needing to decode `WaitingState`.

---

## Unblock Triggers

All unblocks perform the same 4 operations:
1. `task.waitingState = nil`
2. `task.unblockedAt = Date()`
3. `task.progress = .inProgress` (always — even if the task was `.fresh` before waiting, `.inProgress` is correct since the unblock means work can now proceed)
4. Audit ledger: `taskUnblocked(previousState:, waitedSeconds:)`

### Email reply unblock

Fires when email sync completes.

`AgentScheduler` subscribes to the existing `emailSyncDidComplete` notification (posted by `EmailSyncService` after sync). On receiving it, the scheduler queries its own `ModelContext` for waiting tasks with email-based waiting states and for recently-received inbound emails (emails with `receivedDate >= task.waitingStateSince`). No changes to `EmailSyncService` needed — the scheduler pulls what it needs independently.

For each waiting task with `.waitingOnHuman` or `.waitingOnExternal`:
- **Thread match**: if `emailThreadID` is set and a new message exists in that thread → unblock
- **Address match**: if `emailAddress` is set and a new inbound email from that address arrived since `waitingStateSince` → unblock

Wiring: `AgentScheduler.init` subscribes to `emailSyncDidComplete` via `NotificationCenter` → calls `checkEmailUnblocks()`

### Task completion unblock

Fires when any task transitions to `.done` — whether via pipeline completion or manual UI action.

`AgentPipeline` already posts phase-change notifications. Add a new `Notification.Name.taskDidComplete` posted from two locations:
1. `AgentPipeline` when phase transitions to `.completed`/`.delivering` (agent-driven completion)
2. The `progress` setter path in ViewModels where tasks are manually marked `.done`

`AgentScheduler` subscribes to `taskDidComplete` in `init`. On receiving it, queries all tasks where `waitingState` is `.waitingOnTask(taskID:)` matching the completed task's ID. Unblocks each.

### Orphaned task dependencies

If a blocking task is deleted (not completed), its `taskID` will never match a completion notification. The `checkScheduleUnblocks()` DMS timer sweep also checks for orphaned `waitingOnTask` states — where the referenced `taskID` no longer exists in SwiftData — and unblocks them with `previousState: "Blocking task deleted"`.

### Schedule date unblock

Fires on the existing 30-min DMS timer.

Query all tasks where `waitingState` is `.waitingOnSchedule(date:)` and `date <= Date()`. Unblock each.

Wiring: DMS timer → `scheduler.checkScheduleUnblocks()`

---

## AI Detection (Suggest-and-Confirm)

### Detection mechanism

No separate LLM call. Add a small instruction to the pipeline's system prompt:

```
If you determine this task cannot proceed because it requires input, approval,
or action from someone else, or must wait until a future date, include in your
response: [WAITING: type=human|external|schedule, name="...", reason="..."]
```

Note: `type=task` is intentionally excluded — the LLM has no visibility into GUS's task graph, so it cannot detect task-to-task dependencies. Task dependencies are set manually by the user or by the scheduler when decomposing work.

### WaitingStateDetector (`Gus/Services/WaitingStateDetector.swift`)

Simple struct (not a service) that parses LLM output for the `[WAITING: ...]` tag.

When detected:
1. Extract type, name, reason from the tag
2. Create a `TaskMessage` in task chat: "I think this task is blocked — waiting on **{name}** ({reason}). Should I mark it as waiting?" with `awaitingReply = true`
3. Pipeline transitions to `.awaitingHuman`
4. On user confirmation → set `WaitingState` on the task
5. On user rejection → pipeline continues

### What it doesn't do

- No separate LLM call — piggybacks on the step's existing response
- No auto-set — always asks first
- No scanning of old messages — only checks current step output

---

## Query Methods + Unblocked Today

### AgentScheduler query methods

```swift
func waitingTasks() -> [ProjectTask]
```
All tasks where `waitingState != nil`, sorted by `waitingStateSince` ascending (longest-waiting first).

```swift
func recentlyUnblockedTasks(since: Date) -> [ProjectTask]
```
All tasks where `unblockedAt != nil` and `unblockedAt >= since`. Morning Review will call with `Calendar.current.startOfDay(for: Date())`.

### Dashboard "Unblocked Today" section

Add to `DashboardViewModel`:
- `unblockedToday: [ProjectTask]` — queries `recentlyUnblockedTasks(since: startOfDay)`

Add to dashboard view:
- "Unblocked Today" section showing task title, what it was waiting on, how long it was blocked
- Only appears when there are unblocked tasks
- Tapping a task navigates to it

### Menu bar badge

Add to `MenuBarViewModel`:
- `unblockedTodayCount: Int` — count of unblocked tasks today
- If > 0, menu bar icon shows indicator (reuse existing badge pattern)

---

## Files Summary

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/WaitingState.swift` | Enum with 4 cases, Codable/Sendable/Equatable |
| `Gus/Services/WaitingStateDetector.swift` | Struct that parses LLM output for `[WAITING: ...]` tags |
| `GusTests/WaitingStateTests.swift` | Model + detector + unblock tests |

### Modified Files
| File | Change |
|------|--------|
| `Gus/Models/ProjectTask.swift` | Add `waitingStateData`, `waitingStateSince`, `unblockedAt`, computed `waitingState`, update `isWaitingOn` |
| `Gus/Models/AuditEventKind.swift` | Add `taskUnblocked` case + update discriminator |
| `Gus/Services/AgentScheduler.swift` | Add `waitingTasks()`, `recentlyUnblockedTasks(since:)`, subscribe to `taskDidComplete` + `emailSyncDidComplete` notifications, unblock check methods |
| `Gus/Services/AgentPipeline.swift` | Add waiting detection prompt, parse with WaitingStateDetector, suggest-and-confirm flow |
| `Gus/GusApp.swift` | Add schedule + orphan unblock check to DMS timer |
| `Gus/ViewModels/DashboardViewModel.swift` | Add `unblockedToday` property |
| `Gus/ViewModels/MenuBarViewModel.swift` | Add `unblockedTodayCount` for badge |
| `Gus/Views/MainWindow/DashboardView.swift` | Add "Unblocked Today" section |

---

## Known Limitations

- **Schedule unblock latency**: up to 30 minutes past the target date, since schedule unblocks run on the DMS timer. Acceptable trade-off — schedule waits are typically days/weeks out, not minutes.
- **Email matching requires address/thread at set time**: if a waiting state is set without an email address (e.g., "waiting on John" with no email), email auto-unblock won't fire. Manual unblock is the fallback.

---

## Testing Strategy

- **WaitingState encoding/decoding tests**: each case round-trips through JSON correctly
- **AuditEventKind `taskUnblocked` encoding test**: new case round-trips correctly, discriminator string is stable
- **WaitingStateDetector tests**: parses valid tags, ignores invalid/missing tags, handles edge cases (multiple tags, partial tags)
- **Unblock logic tests**: email address match, email thread match, task completion match, schedule date match, orphaned task dependency cleanup, unblock clears state + sets unblockedAt + updates progress
- **Query method tests**: waitingTasks returns correct sort order, recentlyUnblockedTasks filters by date correctly
- **No pipeline integration tests** — detection is a prompt addition + simple parse, verified by build success

Expected: ~20-25 tests in 1 test file.
