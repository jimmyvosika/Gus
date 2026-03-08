# Sprint: Agent Wiring & Smart Scheduling

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Make autonomous agents actually run by wiring auto-pickup into the scheduler tick loop, adding resource-weight scheduling, flowing pre-planning preferences into pipeline prompts, and notifying per-task completion via WhatsApp.

**Architecture:** AgentScheduler.tick() gains a new `pickUpAgentTasks()` call that finds AI-owned tasks needing pipelines, scores them with TaskScorer, and starts pipelines respecting resource-weight concurrency limits. Pipeline prompts incorporate output format and notes from the originating TonightQueueEntry or task metadata.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, XcodeGen, macOS 15+

---

### Task 1: Agent task auto-pickup in scheduler tick

The scheduler `tick()` currently only manages overnight batches. For 24/7 autonomous agents, it must also discover AI-owned tasks needing pipelines and start them.

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`
- Test: `GusTests/AgentSchedulerTests.swift`

**What to implement:**

Add a `pickUpAgentTasks()` method called from `tick()` (after the existing batch logic, before escalation checks):

```swift
private func pickUpAgentTasks() {
    // 1. Count available pipeline slots (maxConcurrentSessions minus active pipelines & batch sessions)
    let usedSlots = activePipelines.count + activeBatchSessionIDs.count
    let availableSlots = max(0, maxConcurrentSessions - usedSlots)
    guard availableSlots > 0 else { return }

    // 2. Query AI-owned tasks with progress in [.fresh, .inProgress] that don't already have an active pipeline
    let aiRaw = TaskOwner.ai.rawValue
    let freshRaw = TaskProgress.fresh.rawValue
    let inProgressRaw = TaskProgress.inProgress.rawValue
    let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate {
        $0.ownerRaw == aiRaw &&
        !$0.isCompleted &&
        ($0.progressRaw == freshRaw || $0.progressRaw == inProgressRaw)
    })
    guard let candidates = try? modelContext.fetch(descriptor) else { return }

    // 3. Filter out tasks that already have an active pipeline
    let activePipelineTaskIDs = Set(activePipelines.keys)
    let eligible = candidates.filter { !activePipelineTaskIDs.contains($0.id) }
    guard !eligible.isEmpty else { return }

    // 4. Score and sort by TaskScorer
    let scorer = TaskScorer()
    let scored = eligible.map { (task: $0, score: scorer.score(task: $0)) }
        .sorted { $0.score > $1.score }

    // 5. Start pipelines for top N
    for (task, _) in scored.prefix(availableSlots) {
        startAgentPipeline(for: task.id)
    }
}
```

Update `tick()` to call `pickUpAgentTasks()`:
```swift
private func tick() {
    // ... existing batch logic ...

    // Always pick up eligible AI tasks (even when batch is disabled)
    pickUpAgentTasks()

    // Always check question escalations and pipeline cleanup
    questionRouter?.checkEscalations()
    cleanupCompletedPipelines()
}
```

**Test:** Add `testPickUpAgentTasks` — create 3 AI-owned tasks with `.fresh` progress, call `pickUpAgentTasks()`, verify `activePipelines.count` is 2 (respecting maxConcurrentSessions = 2).

**Commit:** `feat: wire agent task auto-pickup into scheduler tick loop`

---

### Task 2: Resource-weight concurrency budget

Replace simple slot counting with a weighted budget so lightweight steps can run in parallel while heavyweight steps consume more capacity.

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`
- Test: `GusTests/AgentSchedulerTests.swift`

**What to implement:**

Add a resource budget model:
```swift
// MARK: - Resource Budget

/// Capacity units available for concurrent work.
/// Lightweight = 1 unit, Moderate = 2 units, Heavyweight = 4 units.
private var resourceBudget: Int { maxConcurrentSessions * 2 }

private var usedResourceUnits: Int {
    var units = 0
    for (taskID, _) in activePipelines {
        let weight = currentPipelineWeight(taskID: taskID)
        units += weight.capacityUnits
    }
    // Batch sessions count as moderate
    units += activeBatchSessionIDs.count * ResourceWeight.moderate.capacityUnits
    return units
}

private func currentPipelineWeight(taskID: UUID) -> ResourceWeight {
    let tid = taskID
    let runningRaw = AgentStepStatus.running.rawValue
    let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate {
        $0.taskID == tid && $0.statusRaw == runningRaw
    })
    guard let steps = try? modelContext.fetch(descriptor), let step = steps.first else {
        return .lightweight
    }
    return step.weight
}
```

Add computed property to `ResourceWeight` enum in `Enums.swift`:
```swift
var capacityUnits: Int {
    switch self {
    case .lightweight: 1
    case .moderate: 2
    case .heavyweight: 4
    }
}
```

Update `pickUpAgentTasks()` to use `usedResourceUnits < resourceBudget` instead of simple slot count.

**Test:** Add `testResourceBudgetRespectsWeight` — verify that with budget=4, one heavyweight pipeline (4 units) prevents starting another, but 3 lightweight pipelines (3 units) can run.

**Commit:** `feat: add resource-weight concurrency budget to scheduler`

---

### Task 3: Time-of-day gating for heavyweight steps

Heavyweight steps should prefer overnight hours. During the day, only lightweight/moderate steps run.

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`
- Test: `GusTests/AgentSchedulerTests.swift`

**What to implement:**

Add a method:
```swift
/// During daytime, only lightweight and moderate tasks are eligible.
/// During overnight window, all weights are allowed.
private func isEligibleByTimeOfDay(task: ProjectTask) -> Bool {
    // If we're in the overnight window, everything is eligible
    if isWithinOvernightWindow() { return true }

    // During day, check if the task's pending steps are heavyweight
    let tid = task.id
    let pendingRaw = AgentStepStatus.pending.rawValue
    let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate {
        $0.taskID == tid && $0.statusRaw == pendingRaw
    })
    guard let steps = try? modelContext.fetch(descriptor) else { return true }

    // If any pending step is heavyweight, defer to overnight
    let hasHeavyweight = steps.contains { $0.weight == .heavyweight }
    return !hasHeavyweight
}
```

Wire into `pickUpAgentTasks()` filter:
```swift
let eligible = candidates.filter {
    !activePipelineTaskIDs.contains($0.id) && isEligibleByTimeOfDay(task: $0)
}
```

**Test:** Add `testHeavyweightDeferredToDaytime` — create a task with a heavyweight pending step, verify it's filtered out during daytime but allowed during overnight window.

**Commit:** `feat: add time-of-day gating for heavyweight agent steps`

---

### Task 4: Pipeline prompt integration with pre-planning preferences

When a pipeline runs `investigate()` and `decompose()`, the LLM prompts should include output format and notes if the task was queued with preferences.

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Modify: `Gus/Models/ProjectTask.swift` (add optional notes/outputFormat fields)
- Test: `GusTests/AgentPipelineTests.swift`

**What to implement:**

Add two stored properties to `ProjectTask`:
```swift
var agentNotes: String = ""
var agentOutputFormatRaw: String = "markdown"

var agentOutputFormat: OutputFormat {
    get { OutputFormat(rawValue: agentOutputFormatRaw) ?? .markdown }
    set { agentOutputFormatRaw = newValue.rawValue }
}
```

Update `AgentScheduler.handleQueueTaskRequest()` to set these fields when creating the task or queue entry.

In `AgentPipeline.investigate()`, append to the investigation prompt:
```swift
if !task.agentNotes.isEmpty {
    prompt += "\n\nUser instructions: \(task.agentNotes)"
}
prompt += "\n\nOutput format: \(task.agentOutputFormat.label)"
```

Same pattern in `decompose()` — the step generation prompt includes the output format constraint.

**Test:** Add `testPipelinePromptsIncludeNotes` — set `agentNotes` and `agentOutputFormatRaw` on a task, verify the built prompt contains them (extract prompt building into a testable helper).

**Commit:** `feat: flow pre-planning preferences into pipeline prompts`

---

### Task 5: WhatsApp per-task completion notifications

When an agent pipeline completes a task, send a WhatsApp notification with the task title and project name.

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Modify: `Gus/Services/WhatsAppService.swift`
- Test: `GusTests/AgentPipelineTests.swift`

**What to implement:**

Add a `whatsAppService` property to `AgentPipeline`:
```swift
var whatsAppService: WhatsAppService?
```

Wire it from `AgentScheduler.startAgentPipeline()` when creating the pipeline.

In `AgentPipeline.deliver()`, after posting the completion message, send WhatsApp:
```swift
// Notify via WhatsApp
if let service = whatsAppService, service.isEnabled {
    Task { await service.sendMessage("Task completed: \(task.title) (\(projectName))") }
}
```

Add a new convenience method to `WhatsAppService`:
```swift
func sendAgentTaskCompleted(title: String, projectName: String) async {
    let text = "✅ Agent completed: \(title)\nProject: \(projectName)"
    await sendMessage(text)
}
```

**Test:** Verify `deliver()` calls the WhatsApp service method (mock or just verify the method exists and compiles).

**Commit:** `feat: send WhatsApp notification on agent task completion`

---

### Task 6: Pipeline status in menu bar

Show active pipeline count and current phase in the menu bar for visibility.

**Files:**
- Modify: `Gus/ViewModels/MenuBarViewModel.swift`
- Modify: `Gus/Views/MenuBar/MenuBarView.swift`
- Test: Build verification

**What to implement:**

Add to `MenuBarViewModel`:
```swift
var activePipelineCount: Int {
    agentScheduler?.activePipelines.count ?? 0
}

var activePipelineSummary: String? {
    guard let pipelines = agentScheduler?.activePipelines, !pipelines.isEmpty else { return nil }
    let phases = pipelines.values.map { $0.phase.rawValue }
    let counts = Dictionary(grouping: phases) { $0 }.mapValues { $0.count }
    return counts.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
}
```

Add to `MenuBarView` between the task timer section and controls section:
```swift
if viewModel.activePipelineCount > 0 {
    HStack {
        Image(systemName: "cpu")
            .foregroundStyle(.blue)
        Text("\(viewModel.activePipelineCount) agent\(viewModel.activePipelineCount == 1 ? "" : "s") running")
            .font(.caption)
        Spacer()
        if let summary = viewModel.activePipelineSummary {
            Text(summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    Divider()
}
```

**Commit:** `feat: show active agent pipeline status in menu bar`

---

### Task 7: Tests + full build verification

Run full test suite and verify clean build.

**Steps:**
1. `xcodegen generate`
2. `xcodebuild -project Gus.xcodeproj -scheme Gus build`
3. `xcodebuild -project Gus.xcodeproj -scheme GusTests test`
4. Verify 0 failures

**Commit:** Fix any issues found

---

## Files Summary

| Task | File | Change |
|------|------|--------|
| 1 | AgentScheduler.swift | `pickUpAgentTasks()` + wire into `tick()` |
| 1 | AgentSchedulerTests.swift | Auto-pickup test |
| 2 | AgentScheduler.swift | Resource budget model |
| 2 | Enums.swift | `capacityUnits` on ResourceWeight |
| 2 | AgentSchedulerTests.swift | Budget test |
| 3 | AgentScheduler.swift | `isEligibleByTimeOfDay()` |
| 3 | AgentSchedulerTests.swift | Time gating test |
| 4 | ProjectTask.swift | `agentNotes`, `agentOutputFormatRaw` |
| 4 | AgentPipeline.swift | Prompt integration |
| 4 | AgentPipelineTests.swift | Prompt content test |
| 5 | AgentPipeline.swift | WhatsApp service ref + deliver notification |
| 5 | WhatsAppService.swift | `sendAgentTaskCompleted()` |
| 6 | MenuBarViewModel.swift | Pipeline count + summary |
| 6 | MenuBarView.swift | Pipeline status section |
| 7 | All | Build + test verification |
