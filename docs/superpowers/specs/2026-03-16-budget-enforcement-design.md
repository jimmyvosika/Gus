# Budget Enforcement (4E) Design Spec

## Goal

Per-personality monthly budget caps that pause agents when spending exceeds configured limits, with a dedicated Settings pane for configuring and monitoring budgets.

## Context

GUS already has several cost-tracking layers:

- **CostGuard** (in-memory, per-task/daily) — lightweight circuit-breaker in AgentPipeline that prevents runaway single tasks. Stays as-is.
- **TokenBudgetMonitor** (persistent, per-task) — estimate-based token tracking with warning/pause thresholds. Stays as-is.
- **CostTrendingService** (read-only analytics) — aggregates spend by day/agent/model for the Cost Dashboard. Stays as-is.
- **TokenUsageRecord** (SwiftData) — persists every API call's token count and cost in cents, with `contextLabel` storing the personality name used.

Budget Enforcement adds the missing layer: **persistent per-personality monthly spending caps** with automatic pause at 100% and configurable warnings.

## Design Decisions

- **Per-personality budgets, not per-project** — personalities are the execution unit in GUS's council/pipeline system. Paperclip AI validates this model.
- **Layer on top of CostGuard** — CostGuard remains as a fast in-memory safety net for per-task/daily limits. Budget Enforcement is the persistent monthly layer. Both are checked independently; either can pause the pipeline.
- **Pause immediately at 100%** — when a personality's monthly spend reaches its cap, in-flight tasks using that personality pause at the next step boundary (current LLM call completes, but no further steps execute). Manual resume required.
- **Dedicated Budgets settings pane** — separate from Safety settings. Table view of all personalities with inline budget editing, utilization bars, and resume controls.

---

## Data Model

### PersonalityBudget (`Gus/Models/PersonalityBudget.swift`)

SwiftData `@Model`:

```swift
@Model
final class PersonalityBudget {
    var id: UUID = UUID()
    var personalityID: String = ""        // AgentPersonality.id
    var monthlyLimitCents: Int = 0        // 0 = unlimited
    var softWarningPercent: Int = 80      // warn at this % of limit
    var currentMonthSpendCents: Int = 0   // running total, reset on 1st
    var lastResetDate: Date = Date()      // when counter was last zeroed
    var isPaused: Bool = false            // true when 100% hit

    init(personalityID: String, monthlyLimitCents: Int = 0) { ... }
}
```

**Monthly reset logic**: On app launch and every 30 minutes (on the existing DMS timer), check if `lastResetDate` is in a previous calendar month. If so, zero `currentMonthSpendCents`, set `isPaused = false`, update `lastResetDate` to now.

**Schema registration**: Add `PersonalityBudget.self` to the schema array in `GusApp.swift`.

---

## BudgetEnforcementService (`Gus/Services/BudgetEnforcementService.swift`)

`@Observable final class BudgetEnforcementService: @unchecked Sendable`

### Properties

- `modelContext: ModelContext`
- In-memory cache: `[String: PersonalityBudget]` keyed by personalityID, loaded on init and refreshed after mutations

### Methods

**`canExecute(personalityID:) -> BudgetStatus`**
- Returns `.allowed` if no budget set (limit = 0) or spend < softWarning threshold
- Returns `.warning(percent: Int)` if spend >= softWarning% but < 100%
- Returns `.paused` if `isPaused == true` or spend >= 100% of limit

**`recordSpend(personalityID:, cents:)`**
- Increments `currentMonthSpendCents` on the PersonalityBudget
- If spend crosses softWarning threshold: fires system notification
- If spend reaches 100%: sets `isPaused = true`, fires system notification + WhatsApp message
- Persists via `modelContext.save()`

**`resume(personalityID:)`**
- Sets `isPaused = false` on the PersonalityBudget
- Does NOT increase the budget — the personality will re-pause if it spends more and is still at/above 100%
- This is an explicit manual override for "I know it's over budget, let it run"

**`resetIfNewMonth()`**
- Fetches all PersonalityBudget records
- For each where `lastResetDate` is in a previous calendar month: zero `currentMonthSpendCents`, set `isPaused = false`, set `lastResetDate = Date()`
- Called on app launch and every 30 minutes via DMS timer

**`budgets() -> [PersonalityBudget]`**
- Returns all PersonalityBudget records sorted by personalityID
- Used by Settings UI

**`setBudget(personalityID:, monthlyLimitCents:)`**
- Creates or updates the PersonalityBudget for the given personality
- Used by Settings UI

**`setAllBudgets(monthlyLimitCents:)`**
- Bulk-set the same limit on all existing PersonalityBudget records
- Used by the "Set All" button in Settings

### BudgetStatus Enum

```swift
enum BudgetStatus: Sendable {
    case allowed
    case warning(percent: Int)
    case paused
}
```

---

## Pipeline Integration

### AgentPipeline Changes (`Gus/Services/AgentPipeline.swift`)

Add property:
```swift
var budgetEnforcementService: BudgetEnforcementService?
```

In `executeSteps()`, before each step execution (after the blast radius check, before the circuit breaker check), add:

```swift
// Check personality budget
if let budgetService = budgetEnforcementService,
   let personalityID = activePersonality?.id {
    switch budgetService.canExecute(personalityID: personalityID) {
    case .paused:
        isPaused = true
        postMessage(content: "Budget exceeded for \(activePersonality?.name ?? personalityID) — pipeline paused", type: .status)
        return
    case .warning(let percent):
        postMessage(content: "Budget warning: \(activePersonality?.name ?? personalityID) at \(percent)% of monthly limit", type: .status)
    case .allowed:
        break
    }
}
```

After each step's cost is recorded (where `recordTokenUsage()` is called), also record spend:

```swift
if let budgetService = budgetEnforcementService,
   let personalityID = activePersonality?.id {
    budgetService.recordSpend(personalityID: personalityID, cents: costCents)
}
```

### AgentScheduler Changes (`Gus/Services/AgentScheduler.swift`)

Add property:
```swift
var budgetEnforcementService: BudgetEnforcementService?
```

Wire into both pipeline creation sites (resume and start):
```swift
pipeline.budgetEnforcementService = budgetEnforcementService
```

---

## Settings UI

### BudgetsSettingsPane (`Gus/Views/Settings/BudgetsSettingsPane.swift`)

Dedicated Settings tab with:

**Summary row at top:**
- Total monthly spend across all personalities (cents formatted as dollars)
- Total budget allocated across all personalities

**Table view** listing all enabled personalities from PersonalityRegistry:
- Columns: Personality Name | Category | Monthly Limit ($) | Spent This Month ($) | Utilization Bar | Status
- Utilization bar: green <80%, yellow 80-99%, red at 100%+
- Status column: "Active", "Warning", or "Paused" badge
- Monthly Limit is inline-editable (TextField, in dollars, stored as cents). 0 = unlimited.
- Resume button appears next to any paused personality

**Bulk actions:**
- "Set All" button with a dollar amount field — applies the same limit to every personality

### SettingsView Changes (`Gus/Views/Settings/SettingsView.swift`)

- Add `case budgets = "Budgets"` to SettingsSection enum
- Add `case .budgets: "dollarsign.arrow.circlepath"` to `icon`
- Add `var budgetEnforcementService: BudgetEnforcementService?` property
- Add `case .budgets: BudgetsSettingsPane(...)` to navigation switch

---

## GusApp Wiring (`Gus/GusApp.swift`)

In `init()`, after the existing Enhanced Circuit Breakers wiring:

```swift
// Budget Enforcement
let budgetService = BudgetEnforcementService(modelContext: circuitBreakerContext)
budgetService.resetIfNewMonth()
self.budgetEnforcementService = budgetService
vm.agentScheduler.budgetEnforcementService = budgetService
```

Add to the existing 30-minute DMS timer callback:
```swift
budgetService?.resetIfNewMonth()
```

Wire into SettingsView instantiation:
```swift
budgetEnforcementService: budgetEnforcementService
```

Register `PersonalityBudget.self` in the schema array.

---

## Notifications

- **80% warning**: `UNUserNotificationCenter` notification — "{personality} has used {percent}% of its monthly budget (${spent}/${limit})"
- **100% pause**: `UNUserNotificationCenter` notification + WhatsApp message via existing `whatsAppService` — "{personality} budget exceeded — agents paused. Monthly limit: ${limit}, spent: ${spent}"

Notification deduplication: use the existing `BudgetAlertRecord` pattern — record fired thresholds per personality per month to prevent repeated notifications.

---

## Files Summary

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/PersonalityBudget.swift` | SwiftData model for per-personality monthly budget |
| `Gus/Services/BudgetEnforcementService.swift` | Core enforcement logic with canExecute/recordSpend/reset |
| `Gus/Views/Settings/BudgetsSettingsPane.swift` | Dedicated budgets Settings tab |

### Modified Files
| File | Change |
|------|--------|
| `Gus/Services/AgentPipeline.swift` | Add budgetEnforcementService property, check before steps, record spend after steps |
| `Gus/Services/AgentScheduler.swift` | Add budgetEnforcementService property, wire into pipeline creation |
| `Gus/Views/Settings/SettingsView.swift` | Add budgets case + property |
| `Gus/GusApp.swift` | Create service, register schema, wire to scheduler and settings |

---

## Testing Strategy

- **PersonalityBudget model tests**: defaults, monthly reset logic
- **BudgetEnforcementService tests**: canExecute at various spend levels, recordSpend threshold crossing, resume behavior, resetIfNewMonth across month boundaries, setBudget/setAllBudgets
- **Pipeline integration**: verify pipeline pauses when personality is over budget (mock service)
- **No UI tests** — SwiftUI previews for visual verification

Expected: ~15-20 new tests across 2 test files.
