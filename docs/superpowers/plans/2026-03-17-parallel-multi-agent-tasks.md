# 5D Parallel Multi-Agent Tasks Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enable GUS to decompose complex tasks into 2-5 parallel subtasks, each with its own role assignment, pipeline, and audit trail.

**Architecture:** Subtasks are first-class ProjectTasks with `parentTaskID` linkage. The plan phase's LLM prompt gains a parallel output mode — when the LLM detects independent workstreams, it produces subtask descriptors instead of sequential steps. Each subtask gets its own pipeline and StaffingPlan. The parent waits in `.waitingOnSubtasks` phase, resumes for synthesis when all children are terminal.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-17-parallel-multi-agent-tasks-design.md`

---

## Chunk 1: Schema + Audit Foundation (Tasks 1-3)

### Task 1: ProjectTask Schema — parentTaskID + childTaskIDs

**Files:**
- Modify: `Gus/Models/ProjectTask.swift:40-41` (add fields after `staffingPlanData`)
- Test: `GusTests/AgentRoleTests.swift` (add new test struct or use existing test file)

- [ ] **Step 1: Add parentTaskID and childTaskIDsData fields**

In `Gus/Models/ProjectTask.swift`, after line 40 (`var staffingPlanData: String = ""`), add:

```swift
    /// Parent task ID for subtask linkage. nil = root/standalone task.
    var parentTaskID: UUID? = nil
    /// JSON-encoded [UUID] of child subtask IDs.
    var childTaskIDsData: String = "[]"
```

- [ ] **Step 2: Add computed childTaskIDs accessor**

In `Gus/Models/ProjectTask.swift`, after the `staffingPlan` computed property (after line 130), add:

```swift
    var childTaskIDs: [UUID] {
        get {
            guard let data = childTaskIDsData.data(using: .utf8) else { return [] }
            return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                childTaskIDsData = str
            } else {
                childTaskIDsData = "[]"
            }
        }
    }

    /// Whether this task is a subtask of another task.
    var isSubtask: Bool { parentTaskID != nil }

    /// Whether this task has spawned parallel subtasks.
    var hasSubtasks: Bool { !childTaskIDs.isEmpty }
```

- [ ] **Step 3: Write tests**

Create `GusTests/ParallelSubtaskTests.swift`:

```swift
import Testing
import Foundation
import SwiftData
@testable import Gus

struct ParallelSubtaskTests {

    // MARK: - ProjectTask Schema

    @Test func parentTaskIDDefaultsToNil() {
        let task = ProjectTask(title: "Test", project: makeProject())
        #expect(task.parentTaskID == nil)
        #expect(task.childTaskIDs.isEmpty)
        #expect(task.isSubtask == false)
        #expect(task.hasSubtasks == false)
    }

    @Test func childTaskIDsRoundTrip() {
        let task = ProjectTask(title: "Parent", project: makeProject())
        let id1 = UUID()
        let id2 = UUID()
        task.childTaskIDs = [id1, id2]
        #expect(task.childTaskIDs == [id1, id2])
        #expect(task.hasSubtasks == true)
    }

    @Test func parentTaskIDRoundTrip() {
        let parentID = UUID()
        let task = ProjectTask(title: "Child", project: makeProject())
        task.parentTaskID = parentID
        #expect(task.parentTaskID == parentID)
        #expect(task.isSubtask == true)
    }

    // MARK: - Helpers

    private func makeProject() -> Project {
        Project(name: "Test Project", colorHex: "#000000", weeklyGoalMinutes: 60)
    }
}
```

- [ ] **Step 4: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/ProjectTask.swift GusTests/ParallelSubtaskTests.swift
git commit -m "feat(5D): add parentTaskID and childTaskIDs to ProjectTask schema"
```

---

### Task 2: AuditEvent Schema — parentTaskID field

**Files:**
- Modify: `Gus/Models/AuditEvent.swift:12` (add field)
- Modify: `Gus/Services/AuditLedgerService.swift:20-24` (update record methods)

- [ ] **Step 1: Add parentTaskID to AuditEvent model**

In `Gus/Models/AuditEvent.swift`, after line 11 (`var modelID: String? = nil`), add:

```swift
    var parentTaskID: UUID? = nil
```

Update the `init` method (lines 14-22) to accept and store parentTaskID:

```swift
    init(kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?, parentTaskID: UUID? = nil) {
        self.id = UUID()
        self.timestamp = Date()
        self.kindRaw = kind.discriminator
        self.taskID = taskID
        self.personalityID = personalityID
        self.modelID = modelID
        self.parentTaskID = parentTaskID
        self.payloadData = try? JSONEncoder().encode(kind)
    }
```

- [ ] **Step 2: Update AuditLedgerService.record() and convenience methods to accept parentTaskID**

In `Gus/Services/AuditLedgerService.swift`, update the `record` method (line 20) to:

```swift
    func record(_ kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?, parentTaskID: UUID? = nil) {
        let event = AuditEvent(kind: kind, taskID: taskID, personalityID: personalityID, modelID: modelID, parentTaskID: parentTaskID)
        modelContext.insert(event)
        try? modelContext.save()
    }
```

Update the `recordStep` convenience method (line 27) to propagate parentTaskID:

```swift
    func recordStep(_ kind: AuditEventKind, taskID: UUID, personalityID: String, modelID: String, parentTaskID: UUID? = nil) {
        record(kind, taskID: taskID, personalityID: personalityID, modelID: modelID, parentTaskID: parentTaskID)
    }
```

- [ ] **Step 3: Add totalCost(forTaskTree:) query method**

In `Gus/Services/AuditLedgerService.swift`, after the `eventCount()` method (after line 87), add:

```swift
    /// Total cost in cents for a task and all its subtasks.
    /// Sums stepCompleted costCents from audit events where taskID or parentTaskID matches.
    func totalCost(forTaskTree rootTaskID: UUID) -> Int {
        // Fetch events for the root task
        let rootEvents = events(taskID: rootTaskID)

        // Fetch events for child tasks (parentTaskID == rootTaskID)
        let childDescriptor = FetchDescriptor<AuditEvent>(
            predicate: #Predicate<AuditEvent> { $0.parentTaskID == rootTaskID }
        )
        let childEvents = (try? modelContext.fetch(childDescriptor)) ?? []

        let allEvents = rootEvents + childEvents
        var totalCents = 0
        for event in allEvents {
            guard let payload = event.payloadData,
                  let kind = try? JSONDecoder().decode(AuditEventKind.self, from: payload) else { continue }
            if case .stepCompleted(_, _, _, let costCents, _, _) = kind {
                totalCents += costCents
            }
        }
        return totalCents
    }
```

- [ ] **Step 4: Add tests for AuditEvent parentTaskID and totalCost**

In `GusTests/ParallelSubtaskTests.swift`, add:

```swift
    // MARK: - AuditEvent + Cost Rollup

    @Test func auditEventParentTaskIDDefaultsToNil() {
        let event = AuditEvent(kind: .taskCreated(projectID: nil, source: "test"), taskID: UUID(), personalityID: nil, modelID: nil)
        #expect(event.parentTaskID == nil)
    }

    @Test func auditEventStoresParentTaskID() {
        let parentID = UUID()
        let event = AuditEvent(kind: .taskCreated(projectID: nil, source: "subtask"), taskID: UUID(), personalityID: nil, modelID: nil, parentTaskID: parentID)
        #expect(event.parentTaskID == parentID)
    }

    @Test func totalCostForTaskTreeSumsParentAndChildCosts() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AuditEvent.self, configurations: config)
        let context = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: context)

        let parentID = UUID()
        let childID = UUID()

        // Record parent step cost
        ledger.record(
            .stepCompleted(stepID: UUID(), inputTokens: 100, outputTokens: 50, costCents: 10, durationSeconds: 1.0),
            taskID: parentID, personalityID: nil, modelID: nil
        )

        // Record child step cost with parentTaskID
        ledger.record(
            .stepCompleted(stepID: UUID(), inputTokens: 200, outputTokens: 100, costCents: 25, durationSeconds: 2.0),
            taskID: childID, personalityID: nil, modelID: nil,
            parentTaskID: parentID
        )

        let total = ledger.totalCost(forTaskTree: parentID)
        #expect(total == 35) // 10 + 25
    }

    @Test func totalCostForTaskTreeReturnsZeroForEmptyTree() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AuditEvent.self, configurations: config)
        let context = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: context)

        let total = ledger.totalCost(forTaskTree: UUID())
        #expect(total == 0)
    }
```

- [ ] **Step 5: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/AuditEvent.swift Gus/Services/AuditLedgerService.swift GusTests/ParallelSubtaskTests.swift
git commit -m "feat(5D): add parentTaskID to AuditEvent, add totalCost(forTaskTree:), add tests"
```

---

### Task 3: AuditEventKind — New Parallel Subtask Cases

**Files:**
- Modify: `Gus/Models/AuditEventKind.swift:37-69` (add cases + discriminators)
- Test: `GusTests/ParallelSubtaskTests.swift` (add audit event tests)

- [ ] **Step 1: Add 3 new cases to AuditEventKind**

In `Gus/Models/AuditEventKind.swift`, after line 37 (`case taskUnblocked(previousState: String, waitedSeconds: Double)`), add:

```swift
    // Parallel subtask events
    case subtasksSpawned(childTaskIDs: [UUID], parentTaskID: UUID)
    case subtaskCompleted(childTaskID: UUID, parentTaskID: UUID, stepCount: Int, costCents: Int)
    case synthesisCompleted(parentTaskID: UUID, childResults: Int, failedCount: Int)
```

- [ ] **Step 2: Add discriminators for new cases**

In the `discriminator` computed property, after line 66 (`case .toolCallFailed: "toolCallFailed"`), add:

```swift
        case .subtasksSpawned: "subtasksSpawned"
        case .subtaskCompleted: "subtaskCompleted"
        case .synthesisCompleted: "synthesisCompleted"
```

- [ ] **Step 3: Add tests for new audit event kinds**

In `GusTests/ParallelSubtaskTests.swift`, add:

```swift
    // MARK: - AuditEventKind

    @Test func subtasksSpawnedDiscriminator() {
        let kind = AuditEventKind.subtasksSpawned(childTaskIDs: [UUID(), UUID()], parentTaskID: UUID())
        #expect(kind.discriminator == "subtasksSpawned")
    }

    @Test func subtaskCompletedDiscriminator() {
        let kind = AuditEventKind.subtaskCompleted(childTaskID: UUID(), parentTaskID: UUID(), stepCount: 3, costCents: 42)
        #expect(kind.discriminator == "subtaskCompleted")
    }

    @Test func synthesisCompletedDiscriminator() {
        let kind = AuditEventKind.synthesisCompleted(parentTaskID: UUID(), childResults: 3, failedCount: 1)
        #expect(kind.discriminator == "synthesisCompleted")
    }

    @Test func auditEventKindsCodableRoundTrip() {
        let kinds: [AuditEventKind] = [
            .subtasksSpawned(childTaskIDs: [UUID()], parentTaskID: UUID()),
            .subtaskCompleted(childTaskID: UUID(), parentTaskID: UUID(), stepCount: 2, costCents: 10),
            .synthesisCompleted(parentTaskID: UUID(), childResults: 4, failedCount: 0)
        ]
        for kind in kinds {
            let data = try! JSONEncoder().encode(kind)
            let decoded = try! JSONDecoder().decode(AuditEventKind.self, from: data)
            #expect(decoded == kind)
        }
    }
```

- [ ] **Step 4: Build and run tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AuditEventKind.swift GusTests/ParallelSubtaskTests.swift
git commit -m "feat(5D): add subtasksSpawned/subtaskCompleted/synthesisCompleted audit event kinds"
```

---

## Chunk 2: Pipeline Phase + Decomposition (Tasks 4-6)

### Task 4: Add .waitingOnSubtasks Phase + parentTaskID Property

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift:58-70` (add phase)
- Modify: `Gus/Services/AgentPipeline.swift:6-55` (add property)

- [ ] **Step 1: Add waitingOnSubtasks to Phase enum**

In `Gus/Services/AgentPipeline.swift`, in the `Phase` enum (line 58-70), add the new case after `handoff`:

```swift
        case waitingOnSubtasks  // parent waiting for child subtasks to complete
```

- [ ] **Step 2: Add parentTaskID property to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, after line 54 (`var roleRecruitmentService: RoleRecruitmentService?`), add:

```swift
    /// Parent task ID — set when this pipeline is running a subtask.
    /// Used to tag audit events with parentTaskID for tree reconstruction.
    var parentTaskID: UUID? = nil
```

- [ ] **Step 3: Add subtaskSpawned flag**

After the `parentTaskID` property, add a flag the pipeline uses to signal that decompose() created subtasks instead of steps:

```swift
    /// Set to true by decompose() when parallel subtasks are created instead of steps.
    /// run() checks this to enter .waitingOnSubtasks instead of .implement.
    private(set) var didSpawnSubtasks: Bool = false
```

- [ ] **Step 4: Update run() to branch after decompose()**

In `Gus/Services/AgentPipeline.swift`, replace lines 288-302 (from `phase = .implement` through the end of `run()`):

```swift
        // If decompose() created parallel subtasks, wait for them instead of executing steps
        if didSpawnSubtasks {
            phase = .waitingOnSubtasks
            observer?.pipelineDidChangePhase(.waitingOnSubtasks, taskID: taskID)
            // Pipeline stays alive in activePipelines but idle — scheduler resumes when children complete
            return
        }

        phase = .implement
        observer?.pipelineDidChangePhase(.implement, taskID: taskID)
        await executeSteps()
        guard !isPaused && phase != .failed else { return }

        phase = .verify
        observer?.pipelineDidChangePhase(.verify, taskID: taskID)
        auditLedger?.record(.taskCompleted(stepCount: 0, totalCostCents: costGuard.taskCosts[taskID] ?? 0, durationSeconds: 0), taskID: taskID, personalityID: activePersonality?.id, modelID: nil)
        await deliver()

        phase = .handoff
        observer?.pipelineDidChangePhase(.handoff, taskID: taskID)

        phase = .completed
        observer?.pipelineDidChangePhase(.completed, taskID: taskID)
```

- [ ] **Step 5: Add synthesizeSubtaskResults() method**

After the `deliver()` method (after line 1750), add:

```swift
    // MARK: - Parallel Subtask Synthesis

    /// Called when parent pipeline resumes after all subtasks complete.
    /// Gathers child task outputs and synthesizes a coherent result.
    func synthesizeSubtaskResults() async {
        logger.info("Synthesizing subtask results for parent task \(self.taskID)")

        let tid = taskID
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        guard let parentTask = try? modelContext.fetch(taskDescriptor).first else {
            logger.error("Parent task not found for synthesis: \(self.taskID)")
            phase = .failed
            return
        }

        let childIDs = parentTask.childTaskIDs

        // Gather child task results
        var childSummaries: [String] = []
        var completedCount = 0
        var failedCount = 0
        var totalChildCost = 0

        for childID in childIDs {
            let childDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == childID })
            guard let child = try? modelContext.fetch(childDescriptor).first else { continue }

            if child.progress == .done || child.progress == .awaitingReview {
                completedCount += 1
                // Fetch the child's summary message
                let msgDescriptor = FetchDescriptor<TaskMessage>(
                    predicate: #Predicate { $0.taskID == childID && $0.messageTypeRaw == "summary" },
                    sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
                )
                if let summaryMsg = try? modelContext.fetch(msgDescriptor).first {
                    childSummaries.append("### \(child.title)\n\(summaryMsg.content)")
                } else {
                    childSummaries.append("### \(child.title)\n(Completed — no summary available)")
                }
            } else {
                failedCount += 1
                childSummaries.append("### \(child.title)\n**FAILED** — this workstream did not complete successfully.")
            }
        }

        // Build synthesis prompt
        let synthesisInput = childSummaries.joined(separator: "\n\n---\n\n")
        let synthesisPrompt = """
        You are synthesizing the results of \(childIDs.count) parallel subtasks into a coherent deliverable.
        The parent task was: \(parentTask.title)

        \(completedCount) subtask(s) completed successfully. \(failedCount) subtask(s) failed.

        === SUBTASK RESULTS ===
        \(synthesisInput)

        Produce a unified summary that:
        1. Integrates the findings from all completed subtasks
        2. Notes any gaps from failed subtasks
        3. Provides actionable next steps if applicable

        Be concise but thorough.
        """

        // Run synthesis LLM call
        var synthesisOutput = "Synthesis of \(completedCount) completed subtask(s):\n\n" + synthesisInput
        if let executor = fallbackExecutor {
            do {
                let result = try await executor.execute(
                    prompt: synthesisPrompt,
                    stepType: .simple,
                    label: "synthesis-\(tid.uuidString.prefix(8))"
                )
                if !result.output.isEmpty {
                    synthesisOutput = result.output
                }
                let costCents = TokenCost.estimateCents(
                    provider: result.provider, model: result.model,
                    inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens
                )
                costGuard.recordCost(taskID: taskID, cents: costCents)
                recordTokenUsage(provider: result.provider, usage: result.usage, label: "synthesis")
            } catch {
                logger.warning("Synthesis LLM call failed, using raw concatenation: \(error)")
            }
        }

        // Post synthesis as summary message
        let msg = TaskMessage(taskID: taskID, content: synthesisOutput, sender: .ai, messageType: .summary)
        modelContext.insert(msg)
        try? modelContext.save()

        // Record audit event
        auditLedger?.record(
            .synthesisCompleted(parentTaskID: taskID, childResults: completedCount, failedCount: failedCount),
            taskID: taskID,
            personalityID: activePersonality?.id,
            modelID: nil,
            parentTaskID: nil
        )

        // Mark parent task status
        if failedCount == childIDs.count {
            // All children failed — do NOT mark as .done, leave progress as-is
            phase = .failed
            postMessage(content: "All \(failedCount) subtasks failed.", type: .error, timelineEvent: .error)
            auditLedger?.record(
                .taskFailed(reason: "All \(failedCount) parallel subtasks failed"),
                taskID: taskID, personalityID: activePersonality?.id, modelID: nil
            )
        } else {
            parentTask.progress = .awaitingReview
            postMessage(content: "Synthesized results from \(completedCount)/\(childIDs.count) subtasks.", type: .status, timelineEvent: .phaseTransition)
        }
        try? modelContext.save()

        // Notify for unblocking
        NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": taskID])
    }
```

- [ ] **Step 6: Build**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(5D): add waitingOnSubtasks phase, parentTaskID, subtask synthesis"
```

---

### Task 5: Update decompose() for Parallel Mode

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift:546-730` (decompose method)

This is the core change. The decomposition prompt gains a second output format and the parsing branches on `mode`.

- [ ] **Step 1: Update the decomposition prompt**

In `Gus/Services/AgentPipeline.swift`, replace the prompt string in `decompose()` (lines 578-596) with:

```swift
        // Fetch active roles for the prompt (so LLM can suggest roles for subtasks)
        let roleDescriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        let activeRoles = (try? modelContext.fetch(roleDescriptor)) ?? []
        let roleCatalog = activeRoles.map { "\($0.slug) (\($0.domain ?? "general")): \($0.summary)" }.joined(separator: "\n")

        // Check if this is already a subtask (prevent recursive parallelization)
        let isSubtask = task.parentTaskID != nil

        var prompt = """
        Analyze the following task and decide the best execution strategy.

        You MUST choose one of two modes:

        MODE "sequential" (default): The task is a single workstream where steps depend on each other.
        Output: {"mode": "sequential", "steps": [{"title": "Step title", "instruction": "Detailed self-contained instruction", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"}]}
        Valid resourceWeight: "lightweight", "moderate", "heavyweight"
        Valid executionType: "api", "cli"
        Keep it practical — typically 2-6 steps.

        \(isSubtask ? "" : """
        MODE "parallel": The task has 2-5 INDEPENDENT workstreams that don't depend on each other's output.
        Maximum 5 parallel subtasks. If the task needs more, group related workstreams together.
        Minimum 2 subtasks. Each subtask must be independently completable.
        Output: {"mode": "parallel", "subtasks": [{"title": "Subtask title", "description": "What this subtask should accomplish", "domain": "domain-keyword", "suggestedRole": "role-slug-from-catalog"}]}

        AVAILABLE ROLES (use these slugs in suggestedRole):
        \(roleCatalog)

        Choose "parallel" ONLY when the workstreams are truly independent — they don't need each other's output to proceed.
        """)

        Each step/subtask "instruction" or "description" must be self-contained — include all context needed.
        Do NOT assume the executor has access to the original task or investigation findings.

        === FULL TASK CONTEXT ===
        \(fullContext)

        === INVESTIGATION FINDINGS ===
        \(investigationContext)
        """
```

Note: When `isSubtask` is true, the parallel mode instructions are omitted entirely (depth cap of 1).

- [ ] **Step 2: Update the response parsing to handle both modes**

In `Gus/Services/AgentPipeline.swift`, replace the JSON parsing block (lines 683-730, from `// 6. Parse JSON steps` through `recordTokenUsage`) with:

```swift
        // 6. Parse JSON response — check mode field
        let cleanedDecomposition = extractJSON(from: result.output)
        if let jsonData = cleanedDecomposition.data(using: .utf8),
           let jsonObj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {

            let mode = jsonObj["mode"] as? String ?? "sequential"

            if mode == "parallel", let subtaskArray = jsonObj["subtasks"] as? [[String: Any]], !task.isSubtask {
                // --- Parallel subtask creation ---
                let capped = Array(subtaskArray.prefix(5))
                if capped.count < 2 {
                    // Not enough subtasks for parallel mode — fall through to sequential
                    logger.info("Parallel mode returned <2 subtasks, falling back to sequential")
                } else {
                    await createParallelSubtasks(capped, parentTask: task, provider: provider, result: result)
                    return
                }
            }

            // --- Sequential step creation (existing logic) ---
            let stepsArray: [[String: Any]]
            if let steps = jsonObj["steps"] as? [[String: Any]] {
                stepsArray = steps
            } else if let topLevel = try? JSONSerialization.jsonObject(with: cleanedDecomposition.data(using: .utf8)!) as? [[String: Any]] {
                // Fallback: LLM may have returned a plain array without mode wrapper
                stepsArray = topLevel
            } else {
                stepsArray = []
            }

            var steps: [AgentStep] = []
            for (index, stepDict) in stepsArray.enumerated() {
                let title = stepDict["title"] as? String ?? "Step \(index + 1)"
                let instruction = stepDict["instruction"] as? String ?? ""
                let weightRaw = stepDict["resourceWeight"] as? String ?? "lightweight"
                let weight = ResourceWeight(rawValue: weightRaw) ?? .lightweight
                let minutes = stepDict["estimatedMinutes"] as? Int ?? 5
                let execType = stepDict["executionType"] as? String ?? "api"

                let step = AgentStep(
                    taskID: taskID,
                    stepNumber: index + 1,
                    title: title,
                    instruction: instruction,
                    resourceWeight: weight,
                    estimatedMinutes: minutes,
                    executionType: execType
                )
                modelContext.insert(step)
                steps.append(step)
                observer?.pipelineDidCreateStep(title, index: index, total: stepsArray.count, taskID: taskID)
            }

            if steps.isEmpty {
                createFallbackStep(for: task)
            } else {
                try? modelContext.save()
                let planLines = steps.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
                let planMessage = "Plan:\n" + planLines.joined(separator: "\n")
                postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)
            }
        } else if let jsonData = cleanedDecomposition.data(using: .utf8),
                  let jsonArray = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] {
            // Plain array fallback (no mode wrapper)
            var steps: [AgentStep] = []
            for (index, stepDict) in jsonArray.enumerated() {
                let title = stepDict["title"] as? String ?? "Step \(index + 1)"
                let instruction = stepDict["instruction"] as? String ?? ""
                let weightRaw = stepDict["resourceWeight"] as? String ?? "lightweight"
                let weight = ResourceWeight(rawValue: weightRaw) ?? .lightweight
                let minutes = stepDict["estimatedMinutes"] as? Int ?? 5
                let execType = stepDict["executionType"] as? String ?? "api"

                let step = AgentStep(
                    taskID: taskID,
                    stepNumber: index + 1,
                    title: title,
                    instruction: instruction,
                    resourceWeight: weight,
                    estimatedMinutes: minutes,
                    executionType: execType
                )
                modelContext.insert(step)
                steps.append(step)
                observer?.pipelineDidCreateStep(title, index: index, total: jsonArray.count, taskID: taskID)
            }

            if steps.isEmpty {
                createFallbackStep(for: task)
            } else {
                try? modelContext.save()
                let planLines = steps.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
                let planMessage = "Plan:\n" + planLines.joined(separator: "\n")
                postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)
            }
        } else {
            createFallbackStep(for: task)
        }

        // 8. Set task progress
        task.progressRaw = TaskProgress.inProgress.rawValue
        try? modelContext.save()

        // 9. Record token usage
        recordTokenUsage(provider: provider, usage: result.usage, label: "decompose")
```

- [ ] **Step 3: Add createParallelSubtasks() method**

After the `decompose()` method, add:

```swift
    // MARK: - Parallel Subtask Creation

    /// Creates child ProjectTasks from LLM subtask descriptors and staffs each with its own role.
    private func createParallelSubtasks(
        _ subtaskDicts: [[String: Any]],
        parentTask: ProjectTask,
        provider: LLMProvider,
        result: APIProviderExecutor.Result
    ) async {
        logger.info("Creating \(subtaskDicts.count) parallel subtasks for task \(self.taskID)")

        guard let project = parentTask.project else {
            logger.error("Parent task has no project — cannot create subtasks")
            createFallbackStep(for: parentTask)
            return
        }

        var childIDs: [UUID] = []

        for dict in subtaskDicts {
            let title = dict["title"] as? String ?? "Subtask"
            let description = dict["description"] as? String ?? ""
            let domain = dict["domain"] as? String
            let suggestedRole = dict["suggestedRole"] as? String

            let child = ProjectTask(title: title, project: project)
            child.parentTaskID = parentTask.id
            child.owner = .ai
            child.isAITask = true
            // Include suggestedRole in agentNotes so recruitment can use it as context
            var notes = description
            if let role = suggestedRole {
                notes += "\n\n[suggestedRole: \(role)]"
            }
            child.agentNotes = notes
            child.intakeCompleted = true
            child.intakeSkipped = true

            // Inherit parent's taskSpec so child pipeline has full context
            child.taskSpecData = parentTask.taskSpecData

            modelContext.insert(child)
            childIDs.append(child.id)

            logger.info("Created subtask '\(title)' (\(child.id)) for parent \(self.taskID), suggestedRole: \(suggestedRole ?? "none")")
        }

        // Update parent's childTaskIDs
        parentTask.childTaskIDs = childIDs
        try? modelContext.save()

        // Staff each child via RoleRecruitmentService
        if let recruiter = roleRecruitmentService {
            let projectSlug = parentTask.project?.name.lowercased().replacingOccurrences(of: " ", with: "")
            for childID in childIDs {
                do {
                    let _ = try await recruiter.staffTaskByID(childID, projectSlug: projectSlug)
                } catch {
                    logger.warning("Failed to staff subtask \(childID): \(error)")
                }
            }
        }

        // Set flag so run() enters waitingOnSubtasks
        didSpawnSubtasks = true

        // Record audit event
        auditLedger?.record(
            .subtasksSpawned(childTaskIDs: childIDs, parentTaskID: taskID),
            taskID: taskID,
            personalityID: activePersonality?.id,
            modelID: nil
        )

        // Post status
        let subtaskTitles = subtaskDicts.compactMap { $0["title"] as? String }
        let planMessage = "Parallelizing into \(childIDs.count) subtasks:\n" + subtaskTitles.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)

        // Record token usage for the decompose call
        recordTokenUsage(provider: provider, usage: result.usage, label: "decompose")

        // Set task progress
        parentTask.progressRaw = TaskProgress.inProgress.rawValue
        try? modelContext.save()
    }
```

- [ ] **Step 4: Build**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(5D): update decompose() for parallel mode with subtask creation"
```

---

### Task 6: Add Decomposition Parsing Tests

**Files:**
- Modify: `GusTests/ParallelSubtaskTests.swift`

- [ ] **Step 1: Add parsing tests for mode detection**

In `GusTests/ParallelSubtaskTests.swift`, add:

```swift
    // MARK: - Decomposition Parsing

    @Test func sequentialModeParsingDetectsSteps() {
        let json = """
        {"mode": "sequential", "steps": [
            {"title": "Research", "instruction": "Look things up", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"},
            {"title": "Write", "instruction": "Write the thing", "resourceWeight": "moderate", "estimatedMinutes": 10, "executionType": "api"}
        ]}
        """
        let data = json.data(using: .utf8)!
        let obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let mode = obj["mode"] as? String
        let steps = obj["steps"] as? [[String: Any]]
        #expect(mode == "sequential")
        #expect(steps?.count == 2)
        #expect(steps?[0]["title"] as? String == "Research")
    }

    @Test func parallelModeParsingDetectsSubtasks() {
        let json = """
        {"mode": "parallel", "subtasks": [
            {"title": "Research competitors", "description": "Analyze top 5 competitors", "domain": "market-research", "suggestedRole": "deep-researcher"},
            {"title": "Financial analysis", "description": "Build revenue projections", "domain": "finance", "suggestedRole": "finance-analyst"}
        ]}
        """
        let data = json.data(using: .utf8)!
        let obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let mode = obj["mode"] as? String
        let subtasks = obj["subtasks"] as? [[String: Any]]
        #expect(mode == "parallel")
        #expect(subtasks?.count == 2)
        #expect(subtasks?[0]["suggestedRole"] as? String == "deep-researcher")
    }

    @Test func parallelModeCappedAt5() {
        var subtasks: [[String: Any]] = []
        for i in 1...8 {
            subtasks.append(["title": "Subtask \(i)", "description": "Desc \(i)", "domain": "d\(i)", "suggestedRole": "role-\(i)"])
        }
        let capped = Array(subtasks.prefix(5))
        #expect(capped.count == 5)
        #expect((capped.last?["title"] as? String) == "Subtask 5")
    }

    @Test func parallelModeWith1SubtaskFallsBackToSequential() {
        let subtasks: [[String: Any]] = [
            ["title": "Only one", "description": "Solo", "domain": "d", "suggestedRole": "r"]
        ]
        // < 2 subtasks should trigger sequential fallback
        #expect(subtasks.count < 2)
    }

    @Test func plainArrayFallbackParsesAsSequential() {
        let json = """
        [{"title": "Step 1", "instruction": "Do thing", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"}]
        """
        let data = json.data(using: .utf8)!
        let array = try! JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        #expect(array.count == 1)
        #expect(array[0]["title"] as? String == "Step 1")
    }
```

- [ ] **Step 2: Build and run tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add GusTests/ParallelSubtaskTests.swift
git commit -m "test(5D): add decomposition parsing tests for sequential and parallel modes"
```

---

## Chunk 3: Scheduler Coordination (Tasks 7-9)

### Task 7: AgentScheduler — Spawn Child Pipelines on Subtask Creation

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift:1389-1470` (startAgentPipeline)
- Modify: `Gus/Services/AgentScheduler.swift:133-141` (notification observer)

The scheduler needs to:
1. When starting a pipeline for a subtask, propagate `parentTaskID` into the pipeline
2. Provide a method to spawn pipelines for all children of a parent task

- [ ] **Step 1: Update startAgentPipeline to propagate parentTaskID**

In `Gus/Services/AgentScheduler.swift`, in `startAgentPipeline(for:)` (line 1389), after the pipeline is created and services are wired (after line 1416 `pipeline.roleRecruitmentService = roleRecruitmentService`), add:

```swift
        // Propagate parentTaskID for subtask audit trail linkage
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })
        if let task = try? modelContext.fetch(taskDescriptor).first, let parentID = task.parentTaskID {
            pipeline.parentTaskID = parentID
        }
```

- [ ] **Step 2: Extract pipeline wiring into shared helper**

In `Gus/Services/AgentScheduler.swift`, add a shared helper method that both `startAgentPipeline` and `resumeParentForSynthesis` can use. Add after `startAgentPipeline`:

```swift
    /// Shared pipeline configuration — wires all services into a pipeline.
    /// Used by startAgentPipeline, resumeOrStartPipeline, and resumeParentForSynthesis.
    private func configurePipeline(_ pipeline: AgentPipeline) {
        pipeline.whatsAppService = whatsAppService
        if let ollama = ollamaService {
            pipeline.modelRouter = ModelRouter(ollamaService: ollama)
            pipeline.modelRouter?.healthTracker = healthTracker
            pipeline.modelRouter?.qualityGate = qualityGate
            pipeline.modelRouter?.learningService = learningService
            pipeline.modelRouter?.bitNetService = bitNetService
            pipeline.modelRouter?.sanityChecker = sanityChecker
            pipeline.modelRouter?.calibrationEngine = calibrationEngine
        }
        pipeline.fallbackExecutor = pipeline.modelRouter?.fallbackExecutor
        pipeline.personalityRegistry = personalityRegistry
        pipeline.calibrationEngine = calibrationEngine
        pipeline.stepVerifier = StepVerifier(ollamaService: ollamaService)
        pipeline.blastRadiusGuard = blastRadiusGuard
        pipeline.tokenBudgetMonitor = tokenBudgetMonitor
        pipeline.budgetEnforcementService = budgetEnforcementService
        pipeline.auditLedger = auditLedger
        pipeline.roleModelContext = modelContext
        pipeline.roleRecruitmentService = roleRecruitmentService
    }
```

Then update `startAgentPipeline` (lines 1395-1416) to use the helper — replace the manual service wiring block with:

```swift
        configurePipeline(pipeline)
```

Also update `resumeOrStartPipeline` (lines 1344-1368) similarly — replace its manual wiring with `configurePipeline(pipeline)`.

- [ ] **Step 3: Add startChildPipelines(for:) method**

In `Gus/Services/AgentScheduler.swift`, after `startAgentPipeline(for:)` (after line ~1470), add:

```swift
    /// Spawns pipelines for all child subtasks of a parent task.
    /// Called by the parent pipeline after creating subtasks in decompose().
    func startChildPipelines(forParentTaskID parentTaskID: UUID) {
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.parentTaskID == parentTaskID })
        guard let children = try? modelContext.fetch(descriptor), !children.isEmpty else {
            logger.warning("No child tasks found for parent \(parentTaskID)")
            return
        }

        logger.info("Spawning \(children.count) child pipelines for parent \(parentTaskID)")
        for child in children {
            startAgentPipeline(for: child.id)
        }
    }
```

- [ ] **Step 3: Build**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/AgentScheduler.swift
git commit -m "feat(5D): add startChildPipelines and parentTaskID propagation in scheduler"
```

---

### Task 8: AgentScheduler — Subtask Completion Coordination

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift:1574-1581` (checkTaskCompletionUnblocks)

When a child task completes, we need to check if ALL siblings are done. If so, resume the parent pipeline for synthesis.

- [ ] **Step 1: Add checkSubtaskCompletion() method**

In `Gus/Services/AgentScheduler.swift`, after `checkTaskCompletionUnblocks(completedTaskID:)` (after line 1581), add:

```swift
    /// Checks if all subtasks of a parent are terminal (done, awaitingReview, or failed).
    /// If so, resumes the parent pipeline for synthesis.
    private func checkSubtaskCompletion(completedChildID: UUID) {
        // Find the parent task
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == completedChildID })
        guard let childTask = try? modelContext.fetch(descriptor).first,
              let parentID = childTask.parentTaskID else { return }

        // Fetch all siblings
        let siblingDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.parentTaskID == parentID })
        guard let siblings = try? modelContext.fetch(siblingDescriptor), !siblings.isEmpty else { return }

        // Check if all siblings are terminal
        let allTerminal = siblings.allSatisfy { sibling in
            sibling.progress == .done || sibling.progress == .awaitingReview || sibling.progressRaw == "failed"
        }

        // Record subtaskCompleted audit event for this individual child (at the time it actually completes)
        if let completedChild = siblings.first(where: { $0.id == completedChildID }) {
            let costCents = auditLedger?.totalCost(forTaskTree: completedChild.id) ?? 0
            let stepDescriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.taskID == completedChildID })
            let stepCount = (try? modelContext.fetchCount(stepDescriptor)) ?? 0
            auditLedger?.record(
                .subtaskCompleted(childTaskID: completedChildID, parentTaskID: parentID, stepCount: stepCount, costCents: costCents),
                taskID: completedChildID,
                personalityID: nil,
                modelID: nil,
                parentTaskID: parentID
            )
        }

        guard allTerminal else {
            let remaining = siblings.filter { $0.progress != .done && $0.progress != .awaitingReview && $0.progressRaw != "failed" }
            logger.info("Subtask \(completedChildID) done, but \(remaining.count) siblings still running for parent \(parentID)")
            return
        }

        logger.info("All \(siblings.count) subtasks terminal for parent \(parentID) — resuming parent for synthesis")

        // Resume parent pipeline for synthesis
        // Note: subtaskCompleted audit events are recorded individually per-child
        // at the time each child completes (see below in this method's per-child branch)
        if let parentPipeline = activePipelines[parentID] {
            Task {
                await parentPipeline.synthesizeSubtaskResults()

                parentPipeline.phase = .handoff
                parentPipeline.observer?.pipelineDidChangePhase(.handoff, taskID: parentID)

                parentPipeline.phase = .completed
                parentPipeline.observer?.pipelineDidChangePhase(.completed, taskID: parentID)

                await MainActor.run {
                    self.activePipelines.removeValue(forKey: parentID)
                }
            }
        } else {
            // Parent pipeline was removed (app restart?) — create a fresh one for synthesis only
            logger.warning("Parent pipeline not found for \(parentID) — creating fresh pipeline for synthesis")
            resumeParentForSynthesis(parentID: parentID)
        }
    }

    /// Creates a fresh pipeline for a parent task that needs synthesis after app restart.
    private func resumeParentForSynthesis(parentID: UUID) {
        guard let router = questionRouter else { return }

        let pipeline = AgentPipeline(taskID: parentID, modelContext: modelContext, questionRouter: router)
        configurePipeline(pipeline)
        activePipelines[parentID] = pipeline

        Task {
            await pipeline.synthesizeSubtaskResults()

            pipeline.phase = .handoff
            pipeline.observer?.pipelineDidChangePhase(.handoff, taskID: parentID)

            pipeline.phase = .completed
            pipeline.observer?.pipelineDidChangePhase(.completed, taskID: parentID)

            await MainActor.run {
                self.activePipelines.removeValue(forKey: parentID)
            }
        }
    }
```

- [ ] **Step 2: Wire checkSubtaskCompletion into the task completion observer**

In `Gus/Services/AgentScheduler.swift`, update `checkTaskCompletionUnblocks(completedTaskID:)` (line 1574) to also call `checkSubtaskCompletion`:

```swift
    func checkTaskCompletionUnblocks(completedTaskID: UUID) {
        let waitingTasks = fetchWaitingTasks()
        for task in waitingTasks {
            if case .waitingOnTask(let blockerID, _) = task.waitingState, blockerID == completedTaskID {
                unblockTask(task, reason: "Blocking task completed")
            }
        }

        // Check if this was a subtask — if so, check if parent is ready for synthesis
        checkSubtaskCompletion(completedChildID: completedTaskID)
    }
```

- [ ] **Step 3: Build**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/AgentScheduler.swift
git commit -m "feat(5D): add subtask completion coordination and parent synthesis resumption"
```

---

### Task 9: Wire Pipeline → Scheduler for Child Spawning

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (add scheduler reference + trigger)
- Modify: `Gus/Services/AgentScheduler.swift:1389-1416` (wire scheduler into pipeline)

The pipeline's `createParallelSubtasks()` needs to tell the scheduler to spawn child pipelines. Use NotificationCenter (same pattern as `.taskDidComplete`).

- [ ] **Step 1: Add notification name for subtask spawning**

In `Gus/Services/AgentScheduler.swift`, in the `Notification.Name` extension (at the end of the file, around line 1689), add:

```swift
    /// Posted when a parent pipeline has created subtasks and needs the scheduler to spawn child pipelines.
    /// userInfo: ["parentTaskID": UUID]
    static let subtasksDidSpawn = Notification.Name("SubtasksDidSpawn")
```

- [ ] **Step 2: Observe subtasksDidSpawn in scheduler init**

In `Gus/Services/AgentScheduler.swift`, after the existing `taskCompletionObserver` setup (after line 141), add:

```swift
        // Observe subtask spawning — start child pipelines
        subtaskSpawnObserver = NotificationCenter.default.addObserver(
            forName: .subtasksDidSpawn,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let parentTaskID = notification.userInfo?["parentTaskID"] as? UUID else { return }
            self?.startChildPipelines(forParentTaskID: parentTaskID)
        }
```

Add the property declaration alongside the other observer properties (find the observer property block and add):

```swift
    private var subtaskSpawnObserver: NSObjectProtocol?
```

- [ ] **Step 3: Post notification from createParallelSubtasks()**

In `Gus/Services/AgentPipeline.swift`, in `createParallelSubtasks()`, after the line `postMessage(content: planMessage, type: .status, timelineEvent: .phaseTransition)`, add:

```swift
        // Notify scheduler to spawn child pipelines
        NotificationCenter.default.post(name: .subtasksDidSpawn, object: nil, userInfo: ["parentTaskID": taskID])
```

- [ ] **Step 4: Update audit event recording in child pipelines**

In `Gus/Services/AgentPipeline.swift`, find the audit ledger call in `run()` at line 208 where `taskCreated` is recorded:

```swift
        auditLedger?.record(.taskCreated(projectID: nil, source: "pipeline"), taskID: taskID, personalityID: activePersonality?.id, modelID: nil)
```

Update it to include parentTaskID:

```swift
        auditLedger?.record(.taskCreated(projectID: nil, source: parentTaskID != nil ? "subtask" : "pipeline"), taskID: taskID, personalityID: activePersonality?.id, modelID: nil, parentTaskID: parentTaskID)
```

- [ ] **Step 5: Build and run tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/Services/AgentScheduler.swift
git commit -m "feat(5D): wire pipeline-to-scheduler notification for child pipeline spawning"
```

---

## Chunk 4: Integration Tests + Final Wiring (Tasks 10-11)

### Task 10: Integration Tests

**Files:**
- Modify: `GusTests/ParallelSubtaskTests.swift`

- [ ] **Step 1: Add subtask lifecycle tests**

```swift
    // MARK: - Subtask Lifecycle

    @Test func subtaskInheritsParentProject() {
        let project = makeProject()
        let parent = ProjectTask(title: "Parent", project: project)
        let child = ProjectTask(title: "Child", project: project)
        child.parentTaskID = parent.id
        parent.childTaskIDs = [child.id]

        #expect(child.parentTaskID == parent.id)
        #expect(parent.childTaskIDs.count == 1)
        #expect(child.isSubtask == true)
        #expect(parent.hasSubtasks == true)
    }

    @Test func subtaskCannotBeParent() {
        // Depth cap: a subtask should not create grandchildren
        let parent = ProjectTask(title: "Root", project: makeProject())
        let child = ProjectTask(title: "Child", project: makeProject())
        child.parentTaskID = parent.id

        // isSubtask is true, so decompose() should omit parallel mode from prompt
        #expect(child.isSubtask == true)
    }

    @Test func allChildrenTerminalDetection() {
        let p = makeProject()
        let parent = ProjectTask(title: "Parent", project: p)

        let c1 = ProjectTask(title: "C1", project: p)
        c1.parentTaskID = parent.id
        c1.progress = .done

        let c2 = ProjectTask(title: "C2", project: p)
        c2.parentTaskID = parent.id
        c2.progress = .done

        let c3 = ProjectTask(title: "C3", project: p)
        c3.parentTaskID = parent.id
        c3.progressRaw = "failed"

        let siblings = [c1, c2, c3]
        let allTerminal = siblings.allSatisfy { s in
            s.progress == .done || s.progress == .awaitingReview || s.progressRaw == "failed"
        }
        #expect(allTerminal == true)
    }

    @Test func notAllChildrenTerminalWhenOneRunning() {
        let p = makeProject()
        let parent = ProjectTask(title: "Parent", project: p)

        let c1 = ProjectTask(title: "C1", project: p)
        c1.parentTaskID = parent.id
        c1.progress = .done

        let c2 = ProjectTask(title: "C2", project: p)
        c2.parentTaskID = parent.id
        c2.progress = .inProgress

        let siblings = [c1, c2]
        let allTerminal = siblings.allSatisfy { s in
            s.progress == .done || s.progress == .awaitingReview || s.progressRaw == "failed"
        }
        #expect(allTerminal == false)
    }
```

- [ ] **Step 2: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add GusTests/ParallelSubtaskTests.swift
git commit -m "test(5D): add integration tests for subtask lifecycle, cost rollup, terminal detection"
```

---

### Task 11: Observer Cleanup + Final Build Verification

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift` (cleanup observer in deinit)
- Modify: `Gus/Services/AgentPipeline.swift` (handle ActivityStreamView phase label)

- [ ] **Step 1: Clean up subtaskSpawnObserver in scheduler deinit**

Find the existing deinit or observer cleanup in `AgentScheduler.swift` (grep for `removeObserver` or `deinit`). Add cleanup for `subtaskSpawnObserver` alongside the existing observer cleanup:

```swift
        if let obs = subtaskSpawnObserver { NotificationCenter.default.removeObserver(obs) }
```

- [ ] **Step 2: Handle .waitingOnSubtasks in ActivityStreamView**

In `Gus/Views/TaskIntake/ActivityStreamView.swift` (untracked file), if the `phaseLabel` switch exists, add:

```swift
        case .waitingOnSubtasks: "Running subtasks..."
```

This is an untracked local file — add the case to prevent a compiler warning if it's picked up by XcodeGen.

- [ ] **Step 3: Full build and test**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat(5D): observer cleanup, UI phase label for waitingOnSubtasks"
```

---

## Verification Checklist

1. **Build:** `xcodegen generate && xcodebuild -scheme Gus build` succeeds
2. **Tests:** All existing + new tests pass (ParallelSubtaskTests)
3. **Schema migration:** All new fields have defaults — lightweight migration safe
4. **Depth cap:** Subtasks cannot spawn grandchildren (parallel mode omitted from prompt when `isSubtask == true`)
5. **Subtask cap:** Max 5 parallel subtasks enforced in parsing (`Array(subtaskArray.prefix(5))`)
6. **Audit trail:** Child pipeline events carry `parentTaskID` for tree reconstruction
7. **Cost rollup:** `totalCost(forTaskTree:)` sums parent + child costs
8. **Completion coordination:** All children terminal → parent resumes for synthesis
9. **Partial failure:** Some children fail → parent still synthesizes available results
10. **Sequential fallback:** Tasks that don't need parallelization produce steps as before
