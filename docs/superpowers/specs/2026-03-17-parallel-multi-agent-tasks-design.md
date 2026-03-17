# 5D Parallel Multi-Agent Tasks — Design Spec

## Goal

Enable GUS to decompose complex tasks into 2-5 parallel subtasks, each with its own role assignment, pipeline, and audit trail. Subtasks run concurrently as independent ProjectTasks, and the parent task synthesizes results when all children complete.

## Architecture

Subtasks are first-class ProjectTasks with a `parentTaskID` link. The existing plan phase's LLM prompt gains a second output format: when the LLM detects independent workstreams, it produces subtask descriptors instead of sequential steps. Each subtask gets its own pipeline, its own StaffingPlan (per-subtask role assignment via RoleRecruitmentService), and its own audit events tagged with `parentTaskID`. The parent pipeline enters a `.waitingOnSubtasks` phase, resumes into handoff/synthesis when all children are terminal.

No user opt-in required — the LLM decides autonomously during planning. Simple tasks produce steps as before. Night Shift benefits most from parallelization.

## Tech Stack

Swift 6, SwiftData, SwiftUI, XcodeGen. Extends AgentPipeline, AgentScheduler, ProjectTask, RoleRecruitmentService, AuditEvent, AuditLedgerService.

---

## Section 1: ProjectTask Schema

### New Fields

```swift
// On ProjectTask (@Model)
var parentTaskID: UUID? = nil         // nil = root task
var childTaskIDsData: String = "[]"   // JSON-encoded [UUID]
```

Computed accessor `childTaskIDs: [UUID]` using the same JSON-string pattern as `AgentRole.priorities`.

### Subtask Properties

- Subtasks are real ProjectTasks belonging to the same Project as the parent
- Inherit the parent's `taskSpec` context but get their own `title`, `agentNotes`, `staffingPlan`
- Visible in UI, grouped under parent
- Own lifecycle: recruitment -> intelligence -> plan -> implement -> verify -> handoff -> completed
- Parent task progress derives from children: "3 of 4 subtasks done"

### Cost Rollup

Parent task cost = aggregate across parent + all child taskIDs. Not a denormalized counter — a query: `WHERE taskID IN (parentID, ...childIDs)`. The audit ledger's existing cost events already carry taskID; the rollup is just a wider query via `AuditLedgerService.totalCost(forTaskTree:)`.

---

## Section 2: Plan Phase — Parallel Decomposition

### Decomposition Prompt

The existing `decompose()` method's LLM prompt gains a second output format. One LLM call, one response, richer output schema:

```
Choose one mode:

MODE: sequential (default)
For tasks that are a single workstream with dependencies between steps.
Output: {"mode": "sequential", "steps": [{"title", "instruction", "resourceWeight", "estimatedMinutes", "executionType"}]}

MODE: parallel
For tasks with 2-5 independent workstreams that don't depend on each other's output.
Maximum 5 parallel subtasks — if the task needs more, group related workstreams.
Output: {"mode": "parallel", "subtasks": [{"title", "description", "domain", "suggestedRole"}]}
```

### Parsing

- If `mode == "sequential"`: existing step-creation logic runs unchanged
- If `mode == "parallel"`: create N child ProjectTasks, staff each, transition parent to `.waitingOnSubtasks`
- Cap enforcement: if LLM returns >5 subtasks, truncate to first 5 with a log warning
- Minimum 2 subtasks for parallel mode; if only 1 subtask returned, treat as sequential fallback

### Per-Subtask Staffing

Each child task gets its own `RoleRecruitmentService.staffTaskByID()` call. The subtask descriptor's `suggestedRole` field is passed as context — if the suggested role exists and is active, recruitment uses it directly. Otherwise, the full 5-tier matching algorithm runs.

The decomposition prompt includes the available role catalog (slugs + summaries) so the LLM can make informed role suggestions.

### Available Roles in Prompt

Same pattern as recruitment's `identifyNeeds()`: fetch all active AgentRoles, format as `slug (domain): summary`, inject into prompt.

---

## Section 3: Pipeline Lifecycle

### New Phase

```swift
case waitingOnSubtasks  // parent is waiting for children to complete
```

Added to `AgentPipeline.Phase` enum.

### Parent Pipeline Flow

1. `decompose()` detects `mode == "parallel"`, creates 2-5 child ProjectTasks
2. Each child: `parentTaskID = parent.id`, `owner = .ai`, `progress = .inProgress`, same Project
3. Parent's `childTaskIDs` populated
4. Each child passed to `RoleRecruitmentService.staffTaskByID()` for per-subtask role assignment
5. Parent pipeline transitions to `.waitingOnSubtasks`, returns (stays in `activePipelines` but idle)
6. `AgentScheduler.startAgentPipeline()` called for each child
7. Children respect `maxConcurrentSessions` — natural throttling via scheduler queue

### Child Pipeline Flow

Standard pipeline: recruitment -> intelligence -> plan -> implement -> verify -> handoff -> completed. Each child carries its `parentTaskID` as a property for audit event tagging. Children can themselves produce sequential steps (normal decompose) but should NOT recursively produce parallel subtasks (depth cap of 1).

### Completion Coordination

Reuses existing `WaitingState` machinery:

1. Child task completes -> triggers `checkTaskCompletionUnblocks()` (exists)
2. New method: `checkSubtaskCompletion(parentTaskID:)` in AgentScheduler
3. Fetches all child tasks for parent. If all are terminal (done or failed), resumes parent pipeline
4. Parent resumes into `.handoff` phase for synthesis

### Synthesis (Parent Handoff)

- Gathers all child task outputs from their TaskMessages/AgentSteps
- Runs one final LLM call to synthesize into coherent deliverable
- Parent's handoff role from its own StaffingPlan applies
- Notes which subtasks succeeded and which failed

### Failure Handling

- Child fails: mark failed, continue other children. Don't fail parent immediately.
- All children terminal: parent resumes. Synthesis notes failures and missing pieces.
- ALL children failed: parent transitions to `.failed`.
- Partial success: synthesize what's available, note gaps, let human decide if failed subtasks need retrying.

---

## Section 4: Audit Trail

### AuditEvent Schema

```swift
// New field on AuditEvent (@Model)
var parentTaskID: UUID? = nil   // links subtask events to root task
```

Default nil for migration safety.

### New AuditEventKind Cases

```swift
case subtasksSpawned(childTaskIDs: [UUID], parentTaskID: UUID)
case subtaskCompleted(childTaskID: UUID, parentTaskID: UUID, stepCount: Int, costCents: Int)
case synthesisCompleted(parentTaskID: UUID, childResults: Int, failedCount: Int)
```

### Recording

- Child pipelines read `parentTaskID` from their ProjectTask at startup, carry as property
- Every audit event from a child includes both `taskID` (subtask) and `parentTaskID` (root)
- Parent records `subtasksSpawned` when decomposition creates children
- Parent records `subtaskCompleted` as each child finishes (in `checkSubtaskCompletion`)
- Parent records `synthesisCompleted` after handoff synthesis

### Cost Rollup Query

```swift
// AuditLedgerService
func totalCost(forTaskTree rootTaskID: UUID) -> Int
```

Fetches all audit events where `taskID == rootTaskID OR parentTaskID == rootTaskID`, sums cost fields across stepCompleted events.

### Calibration Prep

Every child audit event carries: `taskID` (subtask), `parentTaskID` (root), `modelID`, `personalityID`. Future calibration queries: "all stepCompleted events where parentTaskID = X and roleSlug = Y and modelID = Z" to evaluate model-role performance in parallel execution context.

---

## Files to Create

| File | Purpose |
|------|---------|
| (none) | All changes are modifications to existing files |

## Files to Modify

| File | Change |
|------|--------|
| `Gus/Models/ProjectTask.swift` | Add `parentTaskID`, `childTaskIDsData`, computed `childTaskIDs` |
| `Gus/Models/AuditEvent.swift` | Add `parentTaskID` field |
| `Gus/Models/AuditEventKind.swift` | Add 3 new cases + discriminators |
| `Gus/Services/AgentPipeline.swift` | Add `.waitingOnSubtasks` phase, update `decompose()` for parallel mode, add `parentTaskID` property, add synthesis logic in handoff, depth guard against recursive parallelization |
| `Gus/Services/AgentScheduler.swift` | Add `checkSubtaskCompletion()`, update `startAgentPipeline()` to propagate parentTaskID, wire child pipeline spawning |
| `Gus/Services/RoleRecruitmentService.swift` | No API changes needed — `staffTaskByID()` already works per-task |
| `Gus/Services/AuditLedgerService.swift` | Add `totalCost(forTaskTree:)`, update `record()` to accept parentTaskID |
| `Gus/Models/StaffingTypes.swift` | No changes — per-task staffing already works |
| `GusTests/` | Tests for decomposition parsing, subtask creation, completion coordination, cost rollup |

## Constraints

- Max 2-5 parallel subtasks per decomposition (enforced in prompt + parsing)
- No recursive parallelization (children cannot spawn grandchildren subtasks)
- Children respect existing `maxConcurrentSessions` throttle
- Cost rollup is query-based, not denormalized
- All SwiftData fields have defaults for lightweight migration
