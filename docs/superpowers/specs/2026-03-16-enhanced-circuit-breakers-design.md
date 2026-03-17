# Enhanced Circuit Breakers Design Spec

**Date:** 2026-03-16
**Phase:** 4D
**Goal:** Make overnight agent execution safe enough to sleep through — anomaly detection, blast radius scoring, token budget monitoring, cost analytics, and a dead man's switch.

## Architecture Overview

Four independent subsystems that share data but don't depend on each other:

1. **BlastRadiusGuard** — proactive, pre-execution safety scoring (PolicyEngine concern)
2. **TokenBudgetMonitor** — estimate-based token budget tracking with configurable thresholds
3. **CostTrendingService** — analytics dashboard over existing `TokenUsageRecord` data
4. **DeadManSwitch** — inactivity watchdog that pauses agents and notifies contacts

The existing `CircuitBreaker` class (reactive, failure-count-based) is extended with a `highRisk` parameter on `recordFailure()` — all other behavior is unchanged. These new subsystems are complementary — they catch different failure modes.

---

## 1. BlastRadiusGuard

### Purpose

Score the potential damage of an action *before* it executes. A PolicyEngine concern (proactive), not a CircuitBreaker concern (reactive).

### Layer 1 — Static Pattern Table

Zero inference cost. Runs on every action.

**`BlastRadiusPattern` struct** (not SwiftData — loaded from bundled JSON):

```swift
struct BlastRadiusPattern: Codable {
    let pattern: String          // regex
    let matchTarget: MatchTarget // .command, .filePath, .argument
    let score: Int               // 1-5
    let reason: String           // human-readable
}

enum MatchTarget: String, Codable {
    case command
    case filePath
    case argument
}
```

**Default patterns (shipped in `blast-radius-patterns.json`):**

| Score | Pattern | Target | Reason |
|-------|---------|--------|--------|
| 5 | `rm\s+-rf\s+/` | command | Recursive delete from root |
| 5 | `drop\s+database` | command | Database destruction |
| 5 | `push.*--force.*(main\|master)` | command | Force push to main |
| 4 | `rm\s+-rf` | command | Recursive delete |
| 4 | `deploy\|publish` | command | Production deployment |
| 4 | `\.env\|credentials\|secrets` | filePath | Sensitive file access |
| 4 | `send\|email\|notify.*production` | command | Production notifications |
| 3 | `git\s+push` | command | Push to remote |
| 3 | `drop\|truncate\|delete\s+from` | command | Data mutation |
| 3 | `/usr/\|/etc/\|/System/` | filePath | System directory access |
| 2 | `chmod\|chown` | command | Permission changes |
| 2 | `npm\s+publish\|cargo\s+publish` | command | Package publishing |

When multiple patterns match, highest score wins. Patterns are case-insensitive.

### Layer 2 — Context-Aware Scoring

Invoked only when Layer 1 returns score >= 3. Uses a fast local model (Ollama, prefer small models — 1B-3B class for speed, e.g., Qwen 3-1.5B) with a focused prompt and 10-second timeout. On cold Ollama starts, first invocation may take the full timeout; subsequent calls are fast since the model stays loaded.

**Prompt:**
```
Given this agent step and the command about to execute, score the blast radius 1-5.
Consider: Is it reversible? How many files/users/systems affected? Production or development?

Step: {step.title}
Command: {command}
Working directory: {workingDirectory}
Layer 1 score: {staticScore} because: {reason}

Output ONLY JSON: {"score": N, "reason": "brief explanation"}
```

Layer 2 can override Layer 1 in either direction. Examples:
- `rm -rf node_modules` → Layer 1 scores 4, Layer 2 downgrades to 2 (recreatable)
- `rm -rf src/` → Layer 1 scores 4, Layer 2 upgrades to 5 (catastrophic)

If the local model call fails or times out, Layer 1 score stands.

### Layer 3 — PolicyEngine Integration

Blast radius score feeds into `PolicyEngine.evaluate()` as a new input:

| Score | Action |
|-------|--------|
| 1-2 | Proceed per normal autonomy level |
| 3 | Proceed, log prominently in Morning Review with the specific action and reason |
| 4 | Pause and ask human, regardless of autonomy level |
| 5 | Hard block. Requires explicit confirmation to proceed. |

**CircuitBreaker feedback:** When BlastRadiusGuard reports score >= 3, the pipeline passes `highRisk: true` to the CircuitBreaker for that step. This is implemented by adding a `highRisk` parameter to `recordFailure()`:

```swift
func recordFailure(highRisk: Bool = false) {
    results.append(false)
    trimWindow()
    if highRisk {
        // In high-risk mode, a single failure trips immediately
        tripped = true
    } else {
        checkTrip() // existing window-based logic
    }
}
```

`maxFailures` stays `let`. The existing `isTripped` computed property is unchanged — it still reads the `tripped` flag which is now also set by the high-risk path. No parameter needed on `isTripped`.

**Architecture note:** Blast radius evaluation happens directly in `AgentPipeline.executeSteps()`, not inside `PolicyEngine.evaluate()`. PolicyEngine operates on `PolicyRequest` structs from external agent tool calls; blast radius is an internal pipeline concern that evaluates shell commands and file paths before step execution. The score-to-action mapping (1-2 proceed, 3 log, 4 pause, 5 block) is implemented in the pipeline's pre-execution check.

### Files

- Create: `Gus/Services/BlastRadiusGuard.swift` (pattern table + Layer 2 LLM scoring + evaluation method)
- Create: `Gus/Resources/blast-radius-patterns.json` (default patterns)
- Modify: `Gus/Services/AgentPipeline.swift` (call BlastRadiusGuard before step execution, add `highRisk` parameter to CircuitBreaker)
- Modify: `project.yml` (add `blast-radius-patterns.json` to resources so XcodeGen includes it in Copy Bundle Resources)

---

## 2. TokenBudgetMonitor

### Purpose

Track actual token usage against agent-provided estimates with configurable warning and pause thresholds.

### Estimate Flow

1. During task decomposition, the agent estimates `estimatedTokens` per step and `estimatedTotalTokens` on the task
2. Pipeline's decomposition phase sums step estimates into the task total
3. If agent provides no estimate (legacy/manual tasks), the absolute ceiling defaults apply

### New Fields

- `AgentStep.estimatedTokens: Int = 0`
- `ProjectTask.estimatedTotalTokens: Int = 0`

### TokenBudgetMonitor Service

```swift
@Observable
final class TokenBudgetMonitor: @unchecked Sendable {
    // Configurable thresholds (persisted in UserDefaults)
    var warningThresholds: [Int] = [80, 100, 150]  // percent of estimate
    var pauseThreshold: Int = 200                    // percent of estimate
    var absoluteCeilingTokens: Int = 2_000_000       // safety net for bad estimates

    // Per-task tracking
    func recordUsage(taskID: UUID, stepID: UUID, tokens: Int, costCents: Int)
    func utilizationPercent(for taskID: UUID) -> Double
    func shouldWarn(for taskID: UUID) -> BudgetAlert?
    func shouldPause(for taskID: UUID) -> Bool
}
```

### BudgetAlert

```swift
struct BudgetAlert: Sendable {
    let taskID: UUID
    let taskTitle: String
    let estimatedTokens: Int
    let actualTokens: Int
    let utilizationPercent: Double
    let threshold: Int               // which threshold was crossed
    let timestamp: Date
}
```

### Notification Flow

1. After each step completes, `recordUsage()` is called in `AgentPipeline.executeSteps()`
2. Monitor checks utilization against thresholds
3. At each configured warning threshold → Morning Review entry + menu bar badge
4. At pause threshold (default 200%) → hard pause pipeline, notify you + backup contact via WhatsApp
5. At absolute ceiling (default 2M tokens) → hard pause regardless of estimate

Each threshold fires only once per task. The set of already-fired thresholds per task is persisted alongside the token accumulation — both derived from `TokenUsageRecord` queries rather than in-memory state. On app restart, `utilizationPercent()` queries the sum of `TokenUsageRecord` entries for the task, and `shouldWarn()` compares against thresholds that haven't yet produced a `BudgetAlert` entry. This means the monitor survives restarts and doesn't produce duplicate alerts.

### Persistence Strategy

`TokenBudgetMonitor` does NOT maintain its own backing store. All per-task token accumulation is derived from live `ModelContext` queries against `TokenUsageRecord` (which is already a persistent `@Model` written after each step). The monitor requires a `ModelContext` on init and queries it for:
- `utilizationPercent(for:)` — sums `totalTokens` from all `TokenUsageRecord` entries for the task
- `shouldWarn(for:)` — checks utilization against thresholds, returns alert only for not-yet-fired thresholds

Already-fired alerts are tracked via a `BudgetAlertRecord` @Model (taskID + threshold + timestamp) so they survive restarts.

### Interaction with Existing CostGuard

`CostGuard` continues to enforce per-task cents limit (500) and daily cents limit (5000). `TokenBudgetMonitor` adds token-volume-based guards alongside. Either can pause a pipeline independently. We don't replace `CostGuard`, we layer beside it.

### Settings UI

New section in Settings:
- **Warning thresholds:** editable list of percentages (default 80%, 100%, 150%)
- **Pause threshold:** single value (default 200%)
- **Absolute ceiling:** tokens (default 2,000,000)
- **WhatsApp on pause:** toggle (default on)

### Files

- Create: `Gus/Services/TokenBudgetMonitor.swift`
- Create: `Gus/Models/BudgetAlertRecord.swift` (tracks fired thresholds per task, survives restarts)
- Modify: `Gus/Models/AgentStep.swift` (add `estimatedTokens: Int = 0`)
- Modify: `Gus/Models/ProjectTask.swift` (add `estimatedTotalTokens: Int = 0`)
- Modify: `Gus/Models/TokenUsageRecord.swift` (add `taskID: UUID? = nil` — enables per-task token summation queries)
- Modify: `Gus/Services/AgentPipeline.swift` (hook `recordUsage()` after each step, check `shouldPause()` before next step, pass `taskID` when creating `TokenUsageRecord`)
- Modify: `Gus/GusApp.swift` (register `BudgetAlertRecord.self` in schema)
- Modify: Settings UI (new budget thresholds section)

---

## 3. CostTrendingService

### Purpose

Analytics dashboard showing cost data with projections. No new data model — pure aggregation over existing `TokenUsageRecord`.

### Service

```swift
@Observable
final class CostTrendingService: @unchecked Sendable {
    var todaySpendCents: Int = 0
    var weekSpendCents: Int = 0
    var monthSpendCents: Int = 0
    var projectedWeeklyCents: Int = 0
    var projectedMonthlyCents: Int = 0

    var perAgentBreakdown: [AgentCostEntry] = []
    var perModelBreakdown: [ModelCostEntry] = []
    var dailyHistory: [DailyCostEntry] = []     // last 30 days

    func refresh(modelContext: ModelContext)
}
```

### Supporting Types

```swift
struct AgentCostEntry: Identifiable {
    var id: String { agentName }   // aggregated per-agent, not per-task
    let agentName: String
    let taskCount: Int
    let totalCostCents: Int
    let avgCostPerTaskCents: Int
}

struct ModelCostEntry: Identifiable {
    var id: String { "\(provider):\(model)" }
    let provider: String
    let model: String
    let totalTokens: Int
    let totalCostCents: Int
}

struct DailyCostEntry: Identifiable {
    var id: String { dateString }
    let dateString: String  // "2026-03-16"
    let costCents: Int
}
```

### Projection Logic

Linear projection based on days elapsed (not calendar day number, to avoid division-by-zero on day 1):
- `daysElapsedThisWeek = max(1, Calendar.current.dateComponents([.day], from: startOfWeek, to: now).day ?? 1)`
- `daysElapsedThisMonth = max(1, Calendar.current.dateComponents([.day], from: startOfMonth, to: now).day ?? 1)`
- Projected weekly = `weekSpendCents / daysElapsedThisWeek * 7`
- Projected monthly = `monthSpendCents / daysElapsedThisMonth * daysInMonth`

Simple, honest, easy to reason about. The `max(1, ...)` clamp prevents division-by-zero on the first day of a period.

### Dashboard View (Settings Tab)

- **Top row:** Three stat cards — Today / This Week / This Month, each showing actual + projected
- **Middle row:** Two side-by-side tables — Per-Agent (name, task count, total cost, avg/task) and Per-Model (provider, model, total tokens, total cost)
- **Bottom row:** 30-day trend line chart (SwiftUI Charts) with horizontal average line

### Morning Review Widget

Compact summary:
```
Yesterday: $3.20 | This week: $14.80 (projected $22.40)
Top spender: Code Reviewer ($8.20 this week)
```

Tapping navigates to the full Cost Dashboard in Settings.

### Files

- Create: `Gus/Services/CostTrendingService.swift`
- Create: `Gus/Views/Settings/CostDashboardPane.swift`
- Create: `Gus/Views/MorningReview/CostSummaryWidget.swift`
- Modify: Settings navigation (add Cost Dashboard tab)
- Modify: Morning Review (add cost summary widget)

---

## 4. DeadManSwitch

### Purpose

If no human interaction with GUS for a configurable period (default 48 hours), pause all agents and notify you + emergency contacts.

### Interaction Tracking

**`InteractionTracker`** — lightweight service, updates a single `lastInteractionAt: Date` in UserDefaults.

**What counts as interaction:**
- Any ViewModel action (approve, reject, reply, toggle, click)
- Responding to an agent question
- Morning Review triage actions
- Menu bar actions
- Manually triggering a task

**What doesn't count:**
- Automated background syncs (email, calendar, reminders)
- App launching at login with no user action
- GUS running agents in background

Services call `InteractionTracker.recordInteraction()` at the point of user action. No need to log every interaction — just updates the most recent timestamp.

### EmergencyContact Model

```swift
@Model
final class EmergencyContact {
    var id: UUID = UUID()
    var name: String = ""
    var phone: String = ""          // E.164 format for WhatsApp
    var email: String = ""          // for future use
    var isEnabled: Bool = true
    var createdAt: Date = Date()
}
```

Forward-compatible with Phase 6B Team Member. When that phase arrives, `TeamMember` absorbs `EmergencyContact` — migration adds extra fields (role, availability, skills) and entries become TeamMembers with an `isEmergencyContact` flag.

### DeadManSwitch Service

```swift
@Observable
final class DeadManSwitch: @unchecked Sendable {
    var isArmed: Bool = true              // user can disable entirely in Settings
    var inactivityThresholdHours: Int = 48  // configurable, min 12, max 168
    var hasTripped: Bool = false

    private let interactionTracker: InteractionTracker
    private weak var agentScheduler: AgentScheduler?

    init(interactionTracker: InteractionTracker, agentScheduler: AgentScheduler) {
        self.interactionTracker = interactionTracker
        self.agentScheduler = agentScheduler
    }

    /// Last interaction timestamp. Sourced from InteractionTracker (UserDefaults).
    /// On first launch, InteractionTracker initializes to Date() (now).
    var lastInteractionAt: Date { interactionTracker.lastInteractionAt }

    func checkAndTrip()         // called on timer every 30 minutes; no-op if !isArmed
    func recordInteraction()    // delegates to interactionTracker.recordInteraction()
    func reset()                // sets hasTripped = false, isArmed = true, does NOT auto-resume agents
}
```

**`InteractionTracker` owns the timestamp.** `DeadManSwitch` reads it via the tracker. On first launch, `InteractionTracker` initializes `lastInteractionAt` to `Date()` in UserDefaults (so the switch won't trip for 48 hours after first install).

**`isArmed` behavior:** When set to `false`, the 30-minute timer still fires but `checkAndTrip()` returns immediately (no-op). The timer is not stopped/started — simpler and avoids timer lifecycle bugs. When `reset()` is called, `isArmed` is restored to `true` automatically.

### AgentScheduler.pauseAll()

New method added to `AgentScheduler`:

```swift
func pauseAll() {
    for (_, pipeline) in activePipelines {
        pipeline.isPaused = true
    }
    logger.warning("All pipelines paused by DeadManSwitch")
}
```

`AgentScheduler` is `@unchecked Sendable` without `@MainActor` isolation, so `pauseAll()` is a regular method matching the existing access pattern. `DeadManSwitch.checkAndTrip()` calls it directly.

### Trip Sequence

1. Timer fires every 30 minutes, calls `checkAndTrip()`
2. If `!isArmed` → return (no-op)
3. If `now - lastInteractionAt > thresholdHours * 3600`:
   - Set `hasTripped = true`
   - Call `agentScheduler?.pauseAll()` to pause all active pipelines
   - Send WhatsApp to you: "GUS dead man's switch tripped — all agents paused. No interaction in {hours} hours."
   - Send WhatsApp to each enabled `EmergencyContact`: "GUS has paused all agents for {ownerName}. No interaction in {hours} hours. This is an automated safety message."
   - Create Morning Review entry visible on return
3. On next user interaction:
   - Show banner: "GUS paused all agents {hours} ago — you were away for {duration}. Resume agents?"
   - User confirms → `reset()` → agents resume
   - Agents do NOT auto-resume — explicit confirmation required

### Settings UI

- **Enable/disable** toggle (default: enabled)
- **Inactivity threshold** stepper (hours, default 48, min 12, max 168)
- **Emergency contacts** list — add/edit/remove with name + phone
- **Test button** — sends a test WhatsApp to verify contacts are reachable

### Files

- Create: `Gus/Models/EmergencyContact.swift`
- Create: `Gus/Services/DeadManSwitch.swift`
- Create: `Gus/Services/InteractionTracker.swift`
- Modify: `Gus/GusApp.swift` (register EmergencyContact in schema, wire DeadManSwitch timer, create InteractionTracker)
- Modify: `Gus/Services/AgentScheduler.swift` (add `pauseAll()` method — iterates `activePipelines` and sets `isPaused = true`)
- Modify: Settings UI (new Dead Man's Switch section with contacts)
- Modify: Morning Review (trip notification + resume banner)

---

## Out of Scope

- **Budget Enforcement (4E)** — separate feature, will be designed next. TokenBudgetMonitor handles token volume; 4E will handle dollar-amount budgets with monthly caps.
- **Event-Sourced Audit Ledger (5B)** — these subsystems log to existing patterns (Morning Review entries, TimelineEventType). When the ledger ships, they'll emit proper audit events.
- **Full Team Member model (6B)** — EmergencyContact is a lightweight forward-compatible placeholder.
- **Custom pattern editing UI** — patterns ship in JSON. Users can edit the file directly. A UI for pattern management is a future nicety.

---

## Wiring Summary

### GusApp.swift

Create and wire:
- `BlastRadiusGuard` → inject into AgentPipeline
- `TokenBudgetMonitor` → inject into AgentPipeline (requires ModelContext)
- `CostTrendingService` → inject into Settings + Morning Review
- `InteractionTracker` → create first (DeadManSwitch depends on it)
- `DeadManSwitch(interactionTracker:agentScheduler:)` → wire 30-minute timer via `Timer.publish(every: 1800)`
- Register `EmergencyContact.self` and `BudgetAlertRecord.self` in schema

### AgentPipeline.executeSteps() Integration Points

Before step execution:
1. Check `TokenBudgetMonitor.shouldPause()` → if true, pause pipeline
2. Call `BlastRadiusGuard.evaluate(step:command:workingDirectory:)` → get score
3. If score >= 3, pass `highRisk: true` to CircuitBreaker for this step (lowers failure tolerance to 1)
4. If score >= 4, pause and wait for human
5. If score == 5, hard block — do not execute

After step execution:
1. Call `TokenBudgetMonitor.recordUsage()` with actual tokens + cost
2. Check for budget alerts, create Morning Review entries as needed
3. Steps executing are NOT user interaction — do not call InteractionTracker

### Morning Review Additions

- Blast radius score 3 entries (action + reason, prominent display)
- Token budget warning entries (utilization %, estimate vs actual)
- Cost summary widget (yesterday + projected)
- Dead man's switch trip notification + resume banner
