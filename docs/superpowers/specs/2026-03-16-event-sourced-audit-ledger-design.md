# Event-Sourced Audit Ledger (5B) Design Spec

## Goal

Append-only, strongly-typed event ledger that records every significant action across GUS's pipeline, policy engine, budget system, and council — with `modelID` and `personalityID` stamped on every execution event for future calibration, drift detection, and Reflexion loop analysis.

## Context

GUS already captures audit data across 5+ models:

- **PolicyAuditEntry** (SwiftData) — policy decisions with risk levels and rule matches
- **AgentStep** (SwiftData) — step execution state, but mutated in place (no event trail)
- **TaskMessage** (SwiftData) — rich timeline with personality attribution, closest to event-sourcing
- **TokenUsageRecord** (SwiftData) — per-LLM-call token/cost tracking
- **CouncilSession + CouncilDecision** (SwiftData + JSON file) — council outcomes

**What's missing:**
- No step state-transition event log (pending→running→failed→retrying→completed is 4 transitions but only final state persists)
- No retry event trail (attemptCount increments but no record of each attempt's error)
- No model fallback events (when provider X fails and system switches to provider Y)
- No circuit breaker trip events persisted
- No budget warning/pause events persisted (beyond BudgetEnforcementService's in-memory state)
- No personality confidence change audit trail

The audit ledger fills these gaps as a **parallel event stream** — existing models stay untouched, the ledger runs alongside them.

## Design Decisions

- **Parallel stream, not replacement** — existing models are load-bearing (UI views, dashboards, cost trending query them directly). The ledger is additive. Consolidation is a future Phase 7 concern.
- **Strongly-typed enum events** — `AuditEventKind` Swift enum with associated values, not a generic JSON blob. Compile-time exhaustiveness checks catch missing handlers when new event types are added.
- **modelID + personalityID on every execution event** — stamps which model and which personality handled each step, building months of production data for calibration before that system exists.
- **Full step lifecycle** — bookend events (started/completed/failed) plus paused, resumed, retrying, and model fallback. The fallback event is critical calibration signal.
- **Size-based archival at 25,000 events** — oldest events archived to JSON files in App Support, keeping the active SwiftData table lean. At ~5K events/month, this triggers roughly every 5 months.
- **One flexible query method** — `events(since:, ofType:, taskID:, personalityID:, modelID:, limit:)` with optional filters. Purpose-built query methods added when calibration defines its exact needs.

---

## Data Model

### AuditEvent (`Gus/Models/AuditEvent.swift`)

SwiftData `@Model`:

```swift
@Model
final class AuditEvent {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var kindRaw: String = ""              // maps to AuditEventKind discriminator
    var taskID: UUID? = nil               // which task (nil for system events)
    var personalityID: String? = nil      // roleSlug — which personality was active
    var modelID: String? = nil            // "provider:model" format
    var payloadData: Data? = nil          // JSON-encoded event-specific details

    init(kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?) {
        self.id = UUID()
        self.timestamp = Date()
        self.kindRaw = kind.discriminator
        self.taskID = taskID
        self.personalityID = personalityID
        self.modelID = modelID
        self.payloadData = try? JSONEncoder().encode(kind)
    }
}
```

### AuditEventKind (`Gus/Models/AuditEventKind.swift`)

Strongly-typed enum with associated values. Conforms to `Codable`, `Sendable`.

```swift
enum AuditEventKind: Codable, Sendable {
    // Task lifecycle
    case taskCreated(projectID: UUID?, source: String)
    case taskCompleted(stepCount: Int, totalCostCents: Int, durationSeconds: Double)
    case taskFailed(reason: String)

    // Step execution (full lifecycle)
    case stepStarted(stepID: UUID, estimatedCostCents: Int)
    case stepCompleted(stepID: UUID, inputTokens: Int, outputTokens: Int, costCents: Int, durationSeconds: Double)
    case stepFailed(stepID: UUID, error: String, attemptNumber: Int)
    case stepPaused(stepID: UUID, reason: String)
    case stepResumed(stepID: UUID)
    case stepRetrying(stepID: UUID, attemptNumber: Int, previousError: String)
    case modelFallback(stepID: UUID, fromModel: String, toModel: String, reason: String)

    // Policy decisions
    case policyDecision(action: String, riskLevel: String, approved: Bool, ruleID: String?)

    // Budget events
    case budgetWarning(utilization: Int)
    case budgetPaused(spentCents: Int, limitCents: Int)
    case budgetResumed
    case budgetReset(previousSpendCents: Int)

    // Council events
    case councilStarted(sessionID: UUID, personalityIDs: [String])
    case councilVoteCompleted(sessionID: UUID, winnerPersonalityID: String, agreementScore: Double)
    case councilCompleted(sessionID: UUID, costCents: Int, rounds: Int)

    // System events
    case circuitBreakerTripped(reason: String)
    case archivalCompleted(archivedCount: Int, remainingCount: Int)
}
```

Each case has a `discriminator` string (e.g. `"stepStarted"`, `"policyDecision"`) used for `kindRaw` to enable SwiftData predicate filtering by event type.

---

## AuditLedgerService (`Gus/Services/AuditLedgerService.swift`)

`@Observable final class AuditLedgerService: @unchecked Sendable`

### Recording

**Core method:**
```swift
func record(_ kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?)
```
Creates an `AuditEvent`, inserts into SwiftData, saves.

**Convenience methods** that enforce required fields:
- `recordStep(_ kind: AuditEventKind, taskID: UUID, stepID: UUID, personalityID: String, modelID: String)` — step events always require task, personality, and model
- `recordPolicy(_ kind: AuditEventKind, taskID: UUID)` — policy events require task
- `recordBudget(_ kind: AuditEventKind, personalityID: String)` — budget events require personality

### Querying

```swift
func events(since: Date? = nil, ofType: String? = nil, taskID: UUID? = nil,
            personalityID: String? = nil, modelID: String? = nil,
            limit: Int? = nil) -> [AuditEvent]
```
Builds a FetchDescriptor with optional predicate filters. Default sort: timestamp descending.

```swift
func eventCount() -> Int
```
Used by archival to check the 25,000 threshold.

### Archival

```swift
func archiveIfNeeded()
```
- Checks `eventCount()`
- If > 25,000: fetches oldest events beyond the 25,000 threshold
- Writes them to `~/Library/Application Support/GUS/audit-archive-YYYY-MM-DD.json`
- Deletes archived events from SwiftData
- Records an `archivalCompleted` event

Called on app launch and every 30 minutes via the existing DMS timer.

---

## Emission Points

All emissions are **alongside** existing logging — nothing is replaced.

### AgentPipeline.swift (~10 emission points)

- `taskCreated` — at the beginning of `run()` / `resume()`
- `stepStarted` — where `step.status = .running` is set, before LLM call
- `stepCompleted` — after `costGuard.recordCost()` + `recordTokenUsage()` (both smart executor and fallback executor paths)
- `stepFailed` — in catch blocks where `step.status = .failed` is set
- `stepPaused` — where `isPaused = true` is set (budget, circuit breaker, human)
- `stepResumed` — at top of `executeSteps()` when resuming from paused state
- `stepRetrying` — where `attemptCount` is incremented before retry
- `modelFallback` — in fallback chain path when switching providers
- `taskCompleted` — where `phase` transitions to `.delivering`
- `taskFailed` — where `phase` transitions to `.failed`
- `circuitBreakerTripped` — where circuit breaker check triggers a pause

### PolicyEngine.swift (1 emission point)

- `policyDecision` — alongside existing `logAuditEntry()` in `evaluate(request:)`

### BudgetEnforcementService.swift (4 emission points)

- `budgetWarning` — when `canExecute()` returns `.warning` (emitted from pipeline's budget check)
- `budgetPaused` — when `recordSpend()` sets `isPaused = true`
- `budgetResumed` — in `resume()`
- `budgetReset` — in `resetIfNewMonth()` for each reset personality

### CouncilOrchestrator.swift (3 emission points)

- `councilStarted` — when a council session begins
- `councilVoteCompleted` — after voting resolves
- `councilCompleted` — when council finishes

---

## Wiring (`Gus/GusApp.swift`)

In `init()`, after budget enforcement setup:
```swift
// Audit Ledger
let auditLedger = AuditLedgerService(modelContext: circuitBreakerContext)
auditLedger.archiveIfNeeded()
self.auditLedger = auditLedger
vm.agentScheduler.auditLedger = auditLedger
```

Wire into services via AgentScheduler:
- `AgentScheduler.auditLedger` → wired into each pipeline
- `PolicyEngine.auditLedger` — set directly from GusApp
- `BudgetEnforcementService.auditLedger` — set directly from GusApp
- `CouncilOrchestrator.auditLedger` — set directly from GusApp

Add `auditLedger.archiveIfNeeded()` to the 30-minute DMS timer.

Register `AuditEvent.self` in the schema array.

---

## Files Summary

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/AuditEvent.swift` | SwiftData model with top-level queryable fields |
| `Gus/Models/AuditEventKind.swift` | Strongly-typed enum with associated values, Codable |
| `Gus/Services/AuditLedgerService.swift` | Record, query, archive — core ledger service |
| `GusTests/AuditLedgerTests.swift` | Model + service tests |

### Modified Files
| File | Change |
|------|--------|
| `Gus/GusApp.swift` | Register schema, create service, wire to scheduler/services, add to DMS timer |
| `Gus/Services/AgentPipeline.swift` | Add auditLedger property, emit ~10 event types at execution points |
| `Gus/Services/AgentScheduler.swift` | Add auditLedger property, wire into pipeline creation |
| `Gus/Services/PolicyEngine.swift` | Add auditLedger property, emit policyDecision |
| `Gus/Services/BudgetEnforcementService.swift` | Add auditLedger property, emit budget events |
| `Gus/Services/CouncilOrchestrator.swift` | Add auditLedger property, emit council events |

---

## Testing Strategy

- **AuditEventKind encoding/decoding tests**: each event kind round-trips through JSON correctly, discriminator strings are stable
- **AuditLedgerService tests**: record + query with filters, event count, archival threshold triggering, archived file creation, convenience method field enforcement
- **No pipeline integration tests** — emission points are simple `auditLedger?.record(...)` calls, verified by build success

Expected: ~15-20 tests in 1 test file.
