# Gus Autonomous Agents Design

**Date:** 2026-03-08
**Scope:** 24/7 autonomous task execution with task chat, step decomposition, smart scheduling, and multi-channel notifications

## Overview

Gus becomes a fully autonomous AI project manager. When tasks are assigned to AI (`owner == .ai`), Gus picks them up, investigates, asks questions, decomposes into steps, executes, and delivers results — all through a persistent chat interface per task.

## Architecture Summary

```
AgentScheduler (24/7 polling loop)
  ├─ TaskScorer (smart priority: urgency, age, effort, project, resource weight)
  ├─ AgentPipeline (per-task lifecycle: investigate → decompose → execute → deliver)
  │   ├─ Task Chat (persistent message thread per task)
  │   ├─ AgentSteps (decomposed sub-tasks with independent scheduling)
  │   └─ Error Recovery (retry, circuit breaker, human escalation)
  ├─ QuestionRouter (multi-channel notification escalation)
  └─ SecretsStore (system + project-scoped secrets)
```

---

## 1. AgentScheduler (evolved OvernightScheduler)

### No Modes — Smart Scheduling

The scheduler runs 24/7 and makes resource-aware decisions. The overnight window becomes a preference for heavyweight tasks, not a gate.

**Resource Classification per step:**
- `lightweight` — API calls, research, text generation, small file operations. Run anytime.
- `moderate` — Code compilation, moderate data processing. Run anytime if machine isn't busy, prefer off-hours.
- `heavyweight` — Mass scraping, large builds, GPU-intensive work. Chunk during day, batch at night.

**Scheduling logic:**
- Lightweight steps: execute immediately if a slot is available
- Moderate steps: execute if CPU usage < 70% (configurable threshold)
- Heavyweight steps:
  - During day: chunk into smaller pieces, execute one at a time with pauses
  - Overnight window: batch multiple heavyweight steps, full concurrency

**Task sources (priority order in fillConcurrencySlots):**
1. TonightQueueEntries (user-curated, highest priority)
2. ProjectTasks with `isUrgent && owner == .ai`
3. WorkItems with `isAutoExecute` (transcript-sourced)
4. ProjectTasks with `owner == .ai` scored by TaskScorer

**Smart scoring (reuses PlannerService patterns):**
- Urgency weight (isUrgent flag + age bonus)
- Project priority boost
- Effort estimate (prefer quick wins when slots are scarce)
- Resource weight (lightweight gets scheduling bonus during day)
- Time-of-day fit (heavyweight gets boost during overnight hours)
- Dependency readiness (all deps resolved = higher score)

**Concurrency:** Configurable `maxConcurrentSessions` (default 2). Round-robin by project to avoid starving one project. Blocked pipelines (waiting for human) yield their slot.

### Rename

`OvernightScheduler` → `AgentScheduler`. The overnight batch becomes a scheduling preference, not a separate system. Backward-compatible: overnight settings (startHour, endHour) still work as hints for heavyweight scheduling.

---

## 2. AgentStep Model

When the agent picks up a task, it decomposes it into independently schedulable steps.

### Model

```swift
@Model
final class AgentStep {
    var id: UUID = UUID()
    var taskID: UUID                        // parent ProjectTask
    var stepNumber: Int = 0
    var title: String = ""
    var instruction: String = ""
    var resourceWeight: String = "lightweight"  // lightweight/moderate/heavyweight
    var estimatedMinutes: Int = 5
    var statusRaw: String = "pending"       // pending/running/paused/completed/failed/skipped

    // Execution context
    var providerRaw: String = ""            // preferred LLM provider (empty = use default)
    var model: String = ""                  // specific model override
    var workingDirectory: String = ""       // per-step override (empty = inherit from task/project)
    var executionType: String = "api"       // api/cli/shell
    var commandTemplate: String = ""        // for shell steps

    // Output & artifacts
    var output: String = ""
    var artifactPaths: [String] = []        // files created/modified
    var errorMessage: String = ""

    // Token tracking
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var totalTokens: Int = 0
    var estimatedCostCents: Int = 0

    // Dependencies
    var dependsOnStepIDs: [UUID] = []
    var blockedReason: String = ""

    // Timestamps
    var startedAt: Date?
    var completedAt: Date?
    var pausedAt: Date?
    var createdAt: Date = Date()
}
```

### Enums

```swift
enum AgentStepStatus: String, Codable, CaseIterable, Sendable {
    case pending, running, paused, completed, failed, skipped
}

enum ResourceWeight: String, Codable, CaseIterable, Sendable {
    case lightweight, moderate, heavyweight
}
```

### Decomposition Flow

1. Agent picks up task → calls LLM: "Break this task into steps with title, instruction, resource weight, estimated minutes, execution type, preferred provider"
2. Parses JSON → creates AgentStep records
3. Posts step plan to task chat
4. AI can modify steps mid-execution (add/remove/reorder remaining steps)
5. Step dependencies enable parallel execution where possible

---

## 3. Task Chat System

Every AI-owned task gets a persistent chat thread — the primary interface between Gus and the human.

### TaskMessage Model

```swift
@Model
final class TaskMessage {
    var id: UUID = UUID()
    var taskID: UUID                     // parent ProjectTask
    var senderRaw: String = "ai"         // "ai" or "human"
    var content: String = ""             // markdown-capable
    var messageType: String = "text"     // text/summary/question/status/artifact/error
    var artifactPaths: [String] = []     // attached files
    var isRead: Bool = false
    var stepID: UUID?                    // which AgentStep generated this
    var createdAt: Date = Date()

    // Questions
    var awaitingReply: Bool = false
    var replyDeadline: Date?             // when to escalate
}
```

### Message Types

| Type | Purpose | Visual |
|------|---------|--------|
| `summary` | AI's understanding of the task | Bordered card with bullets |
| `question` | AI needs human input | Highlighted, "Reply needed" badge |
| `status` | Step progress update | Compact progress line |
| `text` | Normal conversation | Standard message bubble |
| `artifact` | File attachment | File chip (clickable → preview) |
| `error` | Something went wrong | Red-tinted with retry button |

### AI Investigation Flow

1. Agent picks up task (`owner == .ai`, `progress == .fresh`)
2. Sets `progress = .investigating`
3. Posts `summary`: "Here's my understanding: [bullets]. Questions: [list]"
4. If questions → posts `question` messages with `awaitingReply = true`
5. Waits for human reply (or timeout → escalate)
6. On reply → feeds back to LLM, may ask follow-ups
7. Once clarified → decompose into steps → posts plan
8. During execution → `status` updates per step
9. On completion → final `summary` + `progress = .awaitingReview`

### Notification Escalation

When `awaitingReply == true` and no response:

| Time | Channel |
|------|---------|
| Immediately | App notification + sidebar badge |
| 10 min | WhatsApp message with the question |
| 20 min | Slack/SMS (configurable) |
| 30 min | Email (configurable) |

Escalation chain is configurable per-user in Settings.

---

## 4. Secrets Store

System-level and project-scoped secrets for agent execution.

### SecretEntry Model

```swift
@Model
final class SecretEntry {
    var id: UUID = UUID()
    var key: String = ""                 // "OPENAI_API_KEY", "DATABASE_URL", etc.
    var projectID: UUID?                 // nil = system default, set = project override
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    // Actual value stored in Keychain, keyed by record ID
}
```

### Resolution Order

1. Project-specific secret (matching projectID)
2. System default (projectID == nil)
3. Existing KeychainHelper keys (backward compatible)

### UI

- Settings pane: system-wide secrets management
- Project Settings: per-project secret overrides
- Values masked with reveal toggle, never logged

---

## 5. AgentPipeline — Execution Engine

Orchestrates the full lifecycle per task.

### Phases

```swift
@Observable
final class AgentPipeline {
    let taskID: UUID

    func run() async {
        await investigate()   // read task, post summary, ask questions, wait
        await decompose()     // create AgentSteps from LLM plan
        await executeSteps()  // run steps, post updates, handle failures
        await deliver()       // post completion, set awaitingReview
    }
}
```

**Phase 1 — Investigate:** Read task context, call LLM for summary, ask questions via task chat, wait for human responses.

**Phase 2 — Decompose:** Call LLM to break task into steps, create AgentStep records, post plan to chat.

**Phase 3 — Execute:** Run steps in order (respecting dependencies), post status updates, handle errors with retry/escalation.

**Phase 4 — Deliver:** Post final summary with artifacts, set `progress = .awaitingReview`, notify human.

### Pause/Resume

- Pipeline checks `isPaused` flag between steps
- Paused by user action or resource constraint
- State fully persisted in AgentStep records — survives app restart
- On restart: scan for `status == .running` steps → mark failed, resume from last completed

---

## 6. Error Recovery & Resilience

### Step-Level Retry

| Attempt | Behavior |
|---------|----------|
| 1 | Execute. On failure → post `error`, wait 30s, retry |
| 2 | AI analyzes error, adjusts approach. On failure → wait 2 min |
| 3 | Final attempt. If fails → mark step failed, ask human via `question` |

### Error Classification

| Type | Action |
|------|--------|
| Transient (rate limit, timeout) | Simple retry with backoff |
| Auth (bad key, expired token) | Ask human to check secrets |
| Logic (wrong output, assertion) | AI rewrites step instruction, retry |
| Resource (OOM, disk full) | Pause immediately, escalate |
| Unknown | Log everything, escalate after 2 retries |

### Circuit Breakers

**Per-provider:** Track last 10 API calls. If > 50% fail → disable provider for 15 min. Probe after cooldown. Fallback to secondary provider if configured.

**Per-project:** If 3 consecutive tasks fail → pause all AI work on that project. Ask human to investigate.

**Global:** If daily cost exceeds limit → pause all agents until next day. If 5+ tasks across projects fail in 1 hour → pause everything, notify human.

### Cost Guards

- `maxCostCentsPerTask: Int = 500` ($5 default per task)
- `maxDailyCostCents: Int = 5000` ($50/day default)
- Tracked via AgentStep token usage (precise per-step accounting)
- Exceeding budget → pause and ask human

### Runaway Detection

- Step runs > 3x estimated time → post warning
- Step produces > 10x expected output → pause and flag
- Same error 3 times on same step → hard stop

### Crash Recovery

- All state in SwiftData (AgentStep, TaskMessage records)
- On app launch: scan `status == .running` steps → mark failed
- Resume tasks with `progress == .inProgress` from last completed step
- Post status: "I was interrupted. Resuming from step N."

---

## 7. Task Chat UI

### Layout — 3-Pane

```
┌──────────────┬────────────────────────┬──────────────┐
│  Task List   │     Chat Thread        │  File Preview │
│              │                        │              │
│ 🟢 TrueFood │  [AI] Summary:         │  report.md   │
│   Write rpt  │  • Research market     │  ──────────  │
│              │  • Draft sections      │  # Q3 Report │
│ 🟡 ShopJimmy│  • Format as PDF       │  ...         │
│   Fix bug    │                        │              │
│              │  [AI] Step 1 done ✓    │              │
│ 🔴 BrightPk │                        │              │
│   Scrape data│  [AI] Question:        │              │
│   (waiting)  │  Which DB to use?      │              │
│              │                        │              │
│              │  ┌──────────────────┐  │              │
│              │  │ Type a reply...  │  │              │
│              │  │ 📎 Drop files   │  │              │
│              │  └──────────────────┘  │              │
└──────────────┴────────────────────────┴──────────────┘
```

### Left Sidebar (Task List)

- Grouped by project (emoji + color dot)
- Status: green (running), yellow (waiting for human), red (failed/paused)
- Unread badge count
- Sort: waiting-for-human first → running → completed
- Click to switch chat

### Center (Chat Thread)

- Scrollable history, newest at bottom
- AI messages left, human messages right
- Visual distinction by message type (summary cards, question highlights, status lines, error alerts)
- Auto-scroll to newest on new messages
- Artifact chips clickable → opens in right pane

### Right Pane (File Preview)

- Preview of clicked artifact (markdown, code, images, PDF)
- Collapse when no file selected
- Download button

### Bottom Input

- Text field + drag-and-drop attachment zone
- Enter to send, attachments saved as artifacts
- Files saved to `~/.gus/artifacts/{taskID}/`

### Integration

- ProjectTasksView: "Open Chat" button on AI-owned tasks
- Menu bar: badge count for tasks awaiting human input
- Notification banner for new questions

---

## New Files Summary

| File | Type | Purpose |
|------|------|---------|
| `Gus/Models/AgentStep.swift` | Model | Step decomposition with full metadata |
| `Gus/Models/TaskMessage.swift` | Model | Persistent chat messages per task |
| `Gus/Models/SecretEntry.swift` | Model | System + project-scoped secrets |
| `Gus/Models/Enums.swift` | Enums | AgentStepStatus, ResourceWeight additions |
| `Gus/Services/AgentScheduler.swift` | Service | Evolved from OvernightScheduler, 24/7 |
| `Gus/Services/AgentPipeline.swift` | Service | Per-task lifecycle execution engine |
| `Gus/Services/TaskScorer.swift` | Service | Smart priority scoring |
| `Gus/Services/QuestionRouter.swift` | Service | Multi-channel notification escalation |
| `Gus/Services/SecretsStore.swift` | Service | Secret resolution with project scoping |
| `Gus/Views/MainWindow/AgentChatView.swift` | View | 3-pane task chat UI |
| `Gus/Views/Components/ChatMessageView.swift` | View | Individual message rendering |
| `Gus/Views/Components/FilePreviewView.swift` | View | Artifact preview pane |
| `Gus/Views/Settings/SecretsSettingsPane.swift` | View | Secrets management UI |

## Modified Files

| File | Change |
|------|--------|
| `Gus/GusApp.swift` | Register new models in Schema, init AgentScheduler |
| `Gus/Models/ProjectTask.swift` | Add relationship/query for AgentSteps and TaskMessages |
| `Gus/Models/Enums.swift` | Add AgentStepStatus, ResourceWeight enums |
| `Gus/Views/MainWindow/MainWindowView.swift` | Add "Agent" tab |
| `Gus/Views/MainWindow/ProjectTasksView.swift` | "Open Chat" button on AI tasks |
| `Gus/Views/MenuBar/MenuBarView.swift` | Badge count for awaiting-human tasks |
| `Gus/Views/Settings/SettingsView.swift` | Secrets pane |
| `Gus/Services/OvernightScheduler.swift` | Rename → AgentScheduler, remove time gate |

## Success Criteria

1. Assign a task to AI → Gus investigates, posts summary, asks questions in chat
2. Reply to questions → Gus decomposes into steps, executes, delivers result
3. Heavyweight task during day → Gus chunks it, runs pieces between lightweight work
4. Step fails → retries with modified approach, escalates to human after 3 attempts
5. Provider goes down → circuit breaker trips, fallback to secondary provider
6. No response to question → escalation: app → WhatsApp → Slack → email
7. App crashes mid-task → resumes from last completed step on restart
8. Per-project secrets override system defaults for API calls
9. All existing 309+ tests continue to pass
10. Cost tracking per step, with budget guards
