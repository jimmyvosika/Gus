# Phase 3: Morning Review + Passive Outcome Tracking Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Morning Review Inbox that surfaces overnight AI work in 6 structured sections, and add passive outcome tracking that feeds quality signals back into CalibrationMatrix for smarter model routing via CalibratedModelSelector.

**Architecture:** `OutcomeRecord` (SwiftData `@Model`) stores explicit + passive quality signals; `OutcomeTracker` (actor) records and aggregates those signals into `CalibrationMatrix.feedbackScore` using a weighted blend formula; `MorningReviewView` presents 6 task sections (Needs Attention, Completed Overnight, In Progress, Unblocked Today, Cost Summary, Upcoming) with "Looks Good" buttons that record `.accepted` outcomes. EventKit integration (Reminders sync, Calendar-aware scheduling) is deferred to a separate feature branch.

**Tech Stack:** Swift 6, SwiftData (`@Model`), `actor` for OutcomeTracker, `@Observable` for ViewModel, SwiftUI, Swift Testing framework (`@Test`, `#expect`).

---

## File Structure

| File | Create/Modify | Responsibility |
|------|---------------|---------------|
| `Gus/Models/OutcomeRecord.swift` | Create | SwiftData model + `OutcomeSignal` enum with quality scores |
| `Gus/Services/OutcomeTracker.swift` | Create | Records outcomes and aggregates into CalibrationMatrix |
| `Gus/ViewModels/MorningReviewViewModel.swift` | Create | `@Observable` ViewModel; 6-section queries, markReviewed, recordLooksGood |
| `Gus/Views/MorningReview/MorningReviewView.swift` | Create | SwiftUI view with 6 collapsible sections + "Looks Good" buttons |
| `GusTests/OutcomeTrackerTests.swift` | Create | Tests for OutcomeRecord, OutcomeSignal, OutcomeTracker, blending math |
| `GusTests/MorningReviewViewModelTests.swift` | Create | Tests for section categorization and timestamp filtering |
| `Gus/Models/ProjectTask.swift` | Modify | Add `lastPipelineModelID: String = ""` (lightweight migration safe) |
| `Gus/Models/CalibrationMatrix.swift` | Modify | Add `feedbackScore`, `feedbackCount`, `blendedScore` + `recomputeBlendedScore()` |
| `Gus/Models/AuditEventKind.swift` | Modify | Add `outcomeRecorded` and `feedbackAggregated` cases + discriminators |
| `Gus/Services/CalibratedModelSelector.swift` | Modify | `effectiveScore` now uses `blendedScore ?? compositeMean` — verify no extra change needed |
| `Gus/Services/AgentPipeline.swift` | Modify | Track `lastUsedModelID` and set `task.lastPipelineModelID` on completion |
| `Gus/Views/MainWindow/MainWindowView.swift` | Modify | Add Morning Review tab; add `outcomeTracker` + `costTrendingService` properties |
| `Gus/GusApp.swift` | Modify | Create OutcomeTracker, add `OutcomeRecord.self` to schema, add daily aggregation to dmsTimer |

---

## Chunk 1: Data Models

### Task 1: OutcomeRecord Model + CalibrationMatrix Migration

**Files:**
- Create: `Gus/Models/OutcomeRecord.swift`
- Modify: `Gus/Models/ProjectTask.swift`
- Modify: `Gus/Models/CalibrationMatrix.swift`
- Test: `GusTests/OutcomeTrackerTests.swift` (model tests only — extend in Task 4)

**Context:** `CalibrationMatrix` already stores per-(modelID, roleSlug) calibration scores (0–100). We're adding three new fields: `feedbackScore` (quality from real usage), `feedbackCount` (how many outcomes were recorded), and `blendedScore` (weighted combination). The blending formula: `feedbackWeight = min(0.6, feedbackCount / 100.0)`, minimum 10 outcomes required before blending kicks in. `ProjectTask.lastPipelineModelID` stores which model ran the task so we can attribute outcomes to a model when the user clicks "Looks Good".

- [ ] **Step 1: Write the failing tests**

Create `GusTests/OutcomeTrackerTests.swift`:

```swift
import Testing
import Foundation
import SwiftData
@testable import Gus

struct OutcomeTrackerTests {

    // MARK: - OutcomeSignal

    @Test func outcomeSignalRawValues() {
        #expect(OutcomeSignal.accepted.rawValue == "accepted")
        #expect(OutcomeSignal.reopened.rawValue == "reopened")
        #expect(OutcomeSignal.corrected.rawValue == "corrected")
        #expect(OutcomeSignal.edited.rawValue == "edited")
        #expect(OutcomeSignal.ignored.rawValue == "ignored")
    }

    @Test func outcomeSignalQualityScores() {
        #expect(OutcomeSignal.accepted.qualityScore == 100.0)
        #expect(OutcomeSignal.edited.qualityScore == 60.0)
        #expect(OutcomeSignal.ignored.qualityScore == 50.0)
        #expect(OutcomeSignal.corrected.qualityScore == 30.0)
        #expect(OutcomeSignal.reopened.qualityScore == 10.0)
    }

    // MARK: - OutcomeRecord

    @Test func outcomeRecordDefaultsAreClean() {
        let record = OutcomeRecord()
        #expect(record.signalRaw == "accepted")
        #expect(record.weight == 1.0)
        #expect(record.isAggregated == false)
        #expect(record.modelID == "")
        #expect(record.roleSlug == "")
        #expect(record.projectScope == nil)
    }

    @Test func outcomeRecordSignalRoundTrip() {
        let record = OutcomeRecord()
        record.signal = .corrected
        #expect(record.signal == .corrected)
        #expect(record.signalRaw == "corrected")
    }

    @Test func outcomeRecordSignalDefaultsToAcceptedForUnknownRaw() {
        let record = OutcomeRecord()
        record.signalRaw = "not_a_real_signal"
        #expect(record.signal == .accepted)
    }

    // MARK: - CalibrationMatrix blending

    @Test func blendedScoreIsNilUnderMinOutcomes() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 75.0
        matrix.feedbackScore = 90.0
        matrix.feedbackCount = 9  // one below threshold
        matrix.recomputeBlendedScore()
        #expect(matrix.blendedScore == nil)
    }

    @Test func blendedScoreAppliedAtMinOutcomes() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 75.0
        matrix.feedbackScore = 100.0
        matrix.feedbackCount = 10  // exactly at threshold
        matrix.recomputeBlendedScore()
        // feedbackWeight = min(0.6, 10/100) = 0.1
        // blended = 0.1 * 100 + 0.9 * 75 = 10 + 67.5 = 77.5
        let blended = matrix.blendedScore
        #expect(blended != nil)
        #expect(abs(blended! - 77.5) < 0.01)
    }

    @Test func blendedScoreCapsAt60Percent() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 50.0
        matrix.feedbackScore = 100.0
        matrix.feedbackCount = 200  // well above 100 cap
        matrix.recomputeBlendedScore()
        // feedbackWeight = min(0.6, 200/100) = 0.6
        // blended = 0.6 * 100 + 0.4 * 50 = 60 + 20 = 80.0
        let blended = matrix.blendedScore
        #expect(blended != nil)
        #expect(abs(blended! - 80.0) < 0.01)
    }

    @Test func blendedScoreIsNilWhenFeedbackScoreIsNil() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 75.0
        matrix.feedbackScore = nil
        matrix.feedbackCount = 50
        matrix.recomputeBlendedScore()
        #expect(matrix.blendedScore == nil)
    }

    @Test func effectiveScorePrefersBlendedScore() {
        let matrix = CalibrationMatrix()
        matrix.lastCalibrated = Date()  // fresh — stalenessDiscount = 1.0
        matrix.compositeMean = 60.0
        matrix.feedbackScore = 90.0
        matrix.feedbackCount = 20
        matrix.recomputeBlendedScore()
        // feedbackWeight = min(0.6, 20/100) = 0.2
        // blended = 0.2 * 90 + 0.8 * 60 = 18 + 48 = 66.0
        // effectiveScore = blendedScore * 1.0 = 66.0
        #expect(abs(matrix.effectiveScore - 66.0) < 0.01)
    }
}
```

- [ ] **Step 2: Run tests to confirm they fail**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/OutcomeTrackerTests test 2>&1 | grep -E '(passed|failed|error:)'
```

Expected: FAIL — `OutcomeSignal`, `OutcomeRecord` types don't exist yet.

- [ ] **Step 3: Create OutcomeRecord.swift**

Create `Gus/Models/OutcomeRecord.swift`:

```swift
import Foundation
import SwiftData

// MARK: - OutcomeSignal

/// Quality signal from a user interaction with a completed AI task.
enum OutcomeSignal: String, Codable, Sendable, CaseIterable {
    case accepted   // "Looks Good" button (weight 1.0) or passive 24h no-correction (weight 0.8)
    case reopened   // task moved back from done to in_progress
    case corrected  // user explicitly corrected agent output
    case edited     // user lightly edited output (less severe than corrected)
    case ignored    // task dismissed without acknowledgment (neutral)

    /// Quality score contribution (0–100) for calibration matrix blending.
    var qualityScore: Double {
        switch self {
        case .accepted:  return 100.0
        case .edited:    return 60.0
        case .ignored:   return 50.0  // neutral — doesn't help or hurt
        case .corrected: return 30.0
        case .reopened:  return 10.0
        }
    }
}

// MARK: - OutcomeRecord

/// Persists a single quality signal for a (modelID, roleSlug) pair.
/// OutcomeTracker.aggregateOutcomes() reads un-aggregated records and
/// rolls them into CalibrationMatrix.feedbackScore.
@Model
final class OutcomeRecord {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var modelID: String = ""         // empty = unknown (can't attribute to model)
    var roleSlug: String = ""        // empty = unknown
    var projectScope: String? = nil  // nil = global scope
    var pipelinePhase: String = ""   // AgentPipeline.Phase rawValue; empty = unknown
    var signalRaw: String = OutcomeSignal.accepted.rawValue
    var weight: Double = 1.0         // 1.0 = explicit user action, 0.8 = passive inference
    var recordedAt: Date = Date()
    var isAggregated: Bool = false   // set to true after aggregateOutcomes() processes this record

    init() {}

    var signal: OutcomeSignal {
        get { OutcomeSignal(rawValue: signalRaw) ?? .accepted }
        set { signalRaw = newValue.rawValue }
    }
}
```

- [ ] **Step 4: Add `feedbackScore`, `feedbackCount`, `blendedScore`, `recomputeBlendedScore()` to CalibrationMatrix**

Edit `Gus/Models/CalibrationMatrix.swift`. After `var runCount: Int = 0`, add:

```swift
    // Passive outcome feedback (populated by OutcomeTracker.aggregateOutcomes())
    var feedbackScore: Double? = nil    // weighted quality score from user outcomes (0–100), nil = no data
    var feedbackCount: Int = 0          // total OutcomeRecords aggregated into feedbackScore
    var blendedScore: Double? = nil     // feedbackWeight*feedbackScore + (1-weight)*compositeMean

    /// Recomputes blendedScore from current feedbackScore + compositeMean.
    /// feedbackWeight = min(0.6, feedbackCount / 100). Requires >= 10 outcomes.
    func recomputeBlendedScore() {
        guard feedbackCount >= 10, let fs = feedbackScore else {
            blendedScore = nil
            return
        }
        let feedbackWeight = min(0.6, Double(feedbackCount) / 100.0)
        blendedScore = feedbackWeight * fs + (1.0 - feedbackWeight) * compositeMean
    }
```

Also update `effectiveScore` to prefer `blendedScore` over `compositeMean`:

```swift
    var effectiveScore: Double {
        (blendedScore ?? compositeMean) * stalenessDiscount
    }
```

- [ ] **Step 5: Add `lastPipelineModelID` to ProjectTask**

Edit `Gus/Models/ProjectTask.swift`. After `var agentNotes: String = ""`, add:

```swift
    /// The Ollama model ID used in the most recent pipeline run for this task.
    /// Set by AgentPipeline on task completion. Used by OutcomeTracker to attribute outcomes.
    var lastPipelineModelID: String = ""
```

- [ ] **Step 6: Run tests to confirm they pass**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/OutcomeTrackerTests test 2>&1 | grep -E '(passed|failed|error:)'
```

Expected: All 9 OutcomeTrackerTests pass.

- [ ] **Step 7: Build check**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 8: Commit**

```bash
git add Gus/Models/OutcomeRecord.swift Gus/Models/CalibrationMatrix.swift \
  Gus/Models/ProjectTask.swift GusTests/OutcomeTrackerTests.swift
git commit -m "feat(outcome): OutcomeRecord model, OutcomeSignal, CalibrationMatrix blending fields"
```

---

### Task 2: AuditEventKind additions

**Files:**
- Modify: `Gus/Models/AuditEventKind.swift`

**Context:** AuditEventKind is the discriminated enum used by AuditLedgerService. Two new cases needed: `outcomeRecorded` (one per user interaction) and `feedbackAggregated` (one per daily aggregation run). Both need a stable `discriminator` string for SwiftData predicate filtering.

- [ ] **Step 1: Add the two new cases**

Edit `Gus/Models/AuditEventKind.swift`. After the `// Role versioning events` block and `case agentRoleReverted`, add:

```swift
    // Outcome tracking events
    case outcomeRecorded(taskID: UUID, modelID: String, roleSlug: String, signal: String, weight: Double)
    case feedbackAggregated(recordsProcessed: Int, matricesUpdated: Int)
```

In the `discriminator` computed property's switch statement, after `case .agentRoleReverted: "agentRoleReverted"`, add:

```swift
        case .outcomeRecorded: "outcomeRecorded"
        case .feedbackAggregated: "feedbackAggregated"
```

- [ ] **Step 2: Build check**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 3: Commit**

```bash
git add Gus/Models/AuditEventKind.swift
git commit -m "feat(outcome): add outcomeRecorded and feedbackAggregated audit event kinds"
```

---

### Task 3: GusApp schema registration

**Files:**
- Modify: `Gus/GusApp.swift`

**Context:** All SwiftData `@Model` types must be registered in `GusApp.schema`. Failing to add `OutcomeRecord.self` causes a runtime crash on first launch. New fields on existing models (`CalibrationMatrix`, `ProjectTask`) are lightweight migration compatible because they all have defaults.

- [ ] **Step 1: Add OutcomeRecord.self to schema**

Edit `Gus/GusApp.swift`. In `private static let schema = Schema([...])`, after `CalibrationMatrix.self`, add:

```swift
        OutcomeRecord.self
```

- [ ] **Step 2: Build check**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 3: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat(outcome): register OutcomeRecord in SwiftData schema"
```

---

## Chunk 2: Service Layer

### Task 4: OutcomeTracker actor

**Files:**
- Create: `Gus/Services/OutcomeTracker.swift`
- Extend: `GusTests/OutcomeTrackerTests.swift`

**Context:** `OutcomeTracker` is a Swift `actor` (not `@Observable`) because it writes to SwiftData from a background context. `recordOutcome()` is called from UI (via `Task { await ... }`). `aggregateOutcomes()` is called once daily from GusApp's maintenance timer. Aggregation groups un-processed records by `(modelID, roleSlug, projectScope)` and updates CalibrationMatrix using a running weighted average. Records with empty `modelID` are marked aggregated but skipped (can't attribute to a model).

- [ ] **Step 1: Write the failing service tests**

Append to `GusTests/OutcomeTrackerTests.swift` (inside the `struct OutcomeTrackerTests` block):

```swift
    // MARK: - OutcomeTracker.recordOutcome

    @Test func trackerRecordsOutcomeInSwiftData() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: OutcomeRecord.self, CalibrationMatrix.self,
            configurations: config
        )
        let context = ModelContext(container)
        let tracker = OutcomeTracker(modelContext: context, auditLedger: nil)

        await tracker.recordOutcome(
            taskID: UUID(),
            signal: .accepted,
            weight: 1.0,
            modelID: "gemma3:12b",
            roleSlug: "code-surgeon",
            pipelinePhase: "implement",
            projectScope: nil
        )

        let records = try context.fetch(FetchDescriptor<OutcomeRecord>())
        #expect(records.count == 1)
        #expect(records[0].signal == .accepted)
        #expect(records[0].modelID == "gemma3:12b")
        #expect(records[0].weight == 1.0)
        #expect(records[0].isAggregated == false)
    }

    // MARK: - OutcomeTracker.aggregateOutcomes

    @Test func trackerAggregates10RecordsIntoMatrix() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: OutcomeRecord.self, CalibrationMatrix.self,
            configurations: config
        )
        let context = ModelContext(container)

        // Pre-populate a matrix entry with calibration score
        let matrix = CalibrationMatrix()
        matrix.modelID = "gemma3:12b"
        matrix.roleSlug = "code-surgeon"
        matrix.compositeMean = 70.0
        matrix.runCount = 5
        matrix.promptCount = 10
        context.insert(matrix)
        try context.save()

        let tracker = OutcomeTracker(modelContext: context, auditLedger: nil)

        // Record 10 accepted outcomes (at minimum threshold)
        for _ in 0..<10 {
            await tracker.recordOutcome(
                taskID: UUID(),
                signal: .accepted,
                weight: 1.0,
                modelID: "gemma3:12b",
                roleSlug: "code-surgeon",
                pipelinePhase: "implement",
                projectScope: nil
            )
        }

        await tracker.aggregateOutcomes()

        let matrices = try context.fetch(FetchDescriptor<CalibrationMatrix>())
        let updated = matrices.first { $0.modelID == "gemma3:12b" }
        #expect(updated != nil)
        #expect(updated!.feedbackCount == 10)
        // All accepted = 100.0 quality score
        #expect(abs(updated!.feedbackScore! - 100.0) < 0.01)
        // blendedScore set (>= 10 outcomes, feedbackWeight=0.1)
        // 0.1*100 + 0.9*70 = 10 + 63 = 73.0
        #expect(updated!.blendedScore != nil)
        #expect(abs(updated!.blendedScore! - 73.0) < 0.01)

        // All records marked aggregated
        let records = try context.fetch(FetchDescriptor<OutcomeRecord>())
        #expect(records.allSatisfy { $0.isAggregated })
    }

    @Test func trackerSkipsAggregationForEmptyModelID() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: OutcomeRecord.self, CalibrationMatrix.self,
            configurations: config
        )
        let context = ModelContext(container)
        let tracker = OutcomeTracker(modelContext: context, auditLedger: nil)

        // Record with unknown modelID (passive detection fallback)
        await tracker.recordOutcome(
            taskID: UUID(),
            signal: .accepted,
            weight: 0.8,
            modelID: "",   // unknown
            roleSlug: "",
            pipelinePhase: "",
            projectScope: nil
        )

        await tracker.aggregateOutcomes()

        // No matrix created — can't attribute to a model
        let matrices = try context.fetch(FetchDescriptor<CalibrationMatrix>())
        #expect(matrices.isEmpty)
        // But record is still marked aggregated (so we don't retry indefinitely)
        let records = try context.fetch(FetchDescriptor<OutcomeRecord>())
        #expect(records[0].isAggregated == true)
    }

    @Test func trackerMixedSignalsProduceWeightedScore() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: OutcomeRecord.self, CalibrationMatrix.self,
            configurations: config
        )
        let context = ModelContext(container)
        let tracker = OutcomeTracker(modelContext: context, auditLedger: nil)

        // Record 5 accepted (100) + 5 corrected (30) = average 65
        for _ in 0..<5 {
            await tracker.recordOutcome(taskID: UUID(), signal: .accepted, weight: 1.0,
                                        modelID: "llama3.2:3b", roleSlug: "planner",
                                        pipelinePhase: "plan", projectScope: nil)
        }
        for _ in 0..<5 {
            await tracker.recordOutcome(taskID: UUID(), signal: .corrected, weight: 1.0,
                                        modelID: "llama3.2:3b", roleSlug: "planner",
                                        pipelinePhase: "plan", projectScope: nil)
        }

        await tracker.aggregateOutcomes()

        let matrices = try context.fetch(FetchDescriptor<CalibrationMatrix>())
        let entry = matrices.first { $0.modelID == "llama3.2:3b" }
        #expect(entry != nil)
        // (5*100 + 5*30) / 10 = 650/10 = 65.0
        #expect(abs(entry!.feedbackScore! - 65.0) < 0.01)
        // blendedScore nil because feedbackCount = 10 exactly, but still at threshold
        // feedbackWeight = min(0.6, 10/100) = 0.1
        // compositeMean = 0 (newly created matrix, no calibration run)
        // blended = 0.1 * 65 + 0.9 * 0 = 6.5
        #expect(entry!.blendedScore != nil)
    }
```

- [ ] **Step 2: Run tests to confirm they fail**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/OutcomeTrackerTests test 2>&1 | grep -E '(passed|failed|error:)'
```

Expected: FAIL — `OutcomeTracker` doesn't exist yet.

- [ ] **Step 3: Create OutcomeTracker.swift**

Create `Gus/Services/OutcomeTracker.swift`:

```swift
import Foundation
import SwiftData
import os

/// Records outcome signals from user interactions and aggregates them into CalibrationMatrix.
/// Signals blend with calibration scores so CalibratedModelSelector routes to empirically better models.
///
/// Thread safety: actor isolation. All callers must use `await`.
actor OutcomeTracker {
    private let modelContext: ModelContext
    private let auditLedger: AuditLedgerService?
    private let logger = Logger(subsystem: "com.gus", category: "OutcomeTracker")

    init(modelContext: ModelContext, auditLedger: AuditLedgerService?) {
        self.modelContext = modelContext
        self.auditLedger = auditLedger
    }

    // MARK: - Record

    /// Records a quality signal for a (modelID, roleSlug) pair.
    ///
    /// - Parameters:
    ///   - taskID: The task this outcome is associated with.
    ///   - signal: Quality signal type.
    ///   - weight: 1.0 for explicit user actions, 0.8 for passive 24h inferences.
    ///   - modelID: The Ollama model ID (e.g. "gemma3:12b"). Empty if unknown — will be stored but not aggregated.
    ///   - roleSlug: The AgentRole slug (e.g. "code-surgeon"). Empty if unknown.
    ///   - pipelinePhase: AgentPipeline.Phase rawValue (e.g. "implement"). Empty if unknown.
    ///   - projectScope: Optional project path for project-scoped matrix entries. nil = global.
    func recordOutcome(
        taskID: UUID,
        signal: OutcomeSignal,
        weight: Double,
        modelID: String,
        roleSlug: String,
        pipelinePhase: String,
        projectScope: String?
    ) {
        let record = OutcomeRecord()
        record.taskID = taskID
        record.signal = signal
        record.weight = max(0, min(1, weight))  // clamp to 0–1
        record.modelID = modelID
        record.roleSlug = roleSlug
        record.pipelinePhase = pipelinePhase
        record.projectScope = projectScope
        record.recordedAt = Date()
        record.isAggregated = false
        modelContext.insert(record)
        try? modelContext.save()

        logger.debug("Recorded \(signal.rawValue) w=\(weight) for \(modelID)/\(roleSlug) task=\(taskID)")
    }

    // MARK: - Aggregate

    /// Aggregates pending OutcomeRecords into CalibrationMatrix feedback scores.
    ///
    /// Called once daily from GusApp's maintenance timer. Groups records by
    /// (modelID, roleSlug, projectScope), computes weighted quality average,
    /// updates CalibrationMatrix.feedbackScore and recomputes blendedScore.
    /// Records with empty modelID are marked aggregated but skipped (can't attribute).
    func aggregateOutcomes() {
        let descriptor = FetchDescriptor<OutcomeRecord>(
            predicate: #Predicate<OutcomeRecord> { !$0.isAggregated }
        )
        let pending = (try? modelContext.fetch(descriptor)) ?? []

        guard !pending.isEmpty else {
            logger.debug("No pending outcome records to aggregate")
            return
        }

        // Group by (modelID, roleSlug, projectScope). Skip and mark records with empty modelID.
        var groups: [GroupKey: [OutcomeRecord]] = [:]
        for record in pending {
            guard !record.modelID.isEmpty else {
                record.isAggregated = true  // won't retry — can't attribute
                continue
            }
            let key = GroupKey(
                modelID: record.modelID,
                roleSlug: record.roleSlug,
                projectScope: record.projectScope
            )
            groups[key, default: []].append(record)
        }

        var matricesUpdated = 0
        for (key, records) in groups {
            // Compute weighted quality score for this batch
            let totalWeight = records.reduce(0.0) { $0 + $1.weight }
            guard totalWeight > 0 else { continue }
            let weightedQuality = records.reduce(0.0) { $0 + $1.weight * $1.signal.qualityScore }
            let batchScore = weightedQuality / totalWeight

            // Find or create matrix entry
            let matrix = findOrCreateMatrix(
                modelID: key.modelID,
                roleSlug: key.roleSlug,
                projectScope: key.projectScope
            )

            // Merge into running weighted average
            let existingCount = matrix.feedbackCount
            let newCount = existingCount + records.count
            if existingCount == 0 || matrix.feedbackScore == nil {
                matrix.feedbackScore = batchScore
            } else {
                // Running weighted average: existing * existingCount + batch * batch.count
                matrix.feedbackScore = (matrix.feedbackScore! * Double(existingCount) + batchScore * Double(records.count)) / Double(newCount)
            }
            matrix.feedbackCount = newCount
            matrix.recomputeBlendedScore()

            for record in records { record.isAggregated = true }
            matricesUpdated += 1
        }

        try? modelContext.save()

        let totalProcessed = pending.count
        auditLedger?.record(
            .feedbackAggregated(recordsProcessed: totalProcessed, matricesUpdated: matricesUpdated),
            taskID: nil, personalityID: nil, modelID: nil
        )
        logger.info("Aggregated \(totalProcessed) outcomes → \(matricesUpdated) matrices updated")
    }

    // MARK: - Private Helpers

    private struct GroupKey: Hashable {
        let modelID: String
        let roleSlug: String
        let projectScope: String?

        func hash(into hasher: inout Hasher) {
            hasher.combine(modelID)
            hasher.combine(roleSlug)
            hasher.combine(projectScope)
        }
    }

    private func findOrCreateMatrix(modelID: String, roleSlug: String, projectScope: String?) -> CalibrationMatrix {
        let all = (try? modelContext.fetch(FetchDescriptor<CalibrationMatrix>())) ?? []
        if let existing = all.first(where: {
            $0.modelID == modelID && $0.roleSlug == roleSlug && $0.projectScope == projectScope
        }) {
            return existing
        }
        let matrix = CalibrationMatrix()
        matrix.modelID = modelID
        matrix.roleSlug = roleSlug
        matrix.projectScope = projectScope
        modelContext.insert(matrix)
        return matrix
    }
}
```

- [ ] **Step 4: Run tests to confirm they pass**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/OutcomeTrackerTests test 2>&1 | grep -E '(passed|failed|error:)'
```

Expected: All OutcomeTrackerTests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/OutcomeTracker.swift GusTests/OutcomeTrackerTests.swift
git commit -m "feat(outcome): add OutcomeTracker actor with record and aggregate logic"
```

---

### Task 5: Wire OutcomeTracker into pipeline + GusApp maintenance

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Modify: `Gus/GusApp.swift`

**Context:** Two wiring jobs:
1. **AgentPipeline**: Needs to track which model it used last and write it to `task.lastPipelineModelID` on completion. Add `private(set) var lastUsedModelID: String? = nil` property; set it wherever model selection happens (near `calibratedModelSelector.selectModel()` calls or wherever `modelID` is determined for a step). On task completion, set `task.lastPipelineModelID = lastUsedModelID ?? ""`.
2. **GusApp**: Create `OutcomeTracker`, add it to the dmsTimer for daily aggregation (with a `shouldRunDailyAggregation()` guard so it only fires once per day).

**Note on CalibratedModelSelector:** No code change needed there. `CalibrationMatrix.effectiveScore` already uses `blendedScore ?? compositeMean` after Task 1, and `CalibratedModelSelector.selectModel()` already uses `entry.effectiveScore` in its utility calculation. The blending is transparent.

- [ ] **Step 1: Add lastUsedModelID tracking to AgentPipeline**

Edit `Gus/Services/AgentPipeline.swift`.

**a)** Add property near the other `private(set) var` declarations (around line 60):

```swift
    /// Model ID used in the most recent successful LLM call. Persisted to task.lastPipelineModelID on completion.
    private(set) var lastUsedModelID: String? = nil
```

**b)** Search for where `calibratedModelSelector.selectModel()` is called (or where `modelID` is determined for a step's LLM call). After a successful recommendation, add:

```swift
    lastUsedModelID = recommendation.modelID
```

If the pipeline uses `recommendation.modelID` in multiple places, set it each time a model call succeeds (last write wins — that's the final model used).

**c)** Search for where `task.isCompleted = true` or `task.progress = .done` is set (the task completion path). After that line, add:

```swift
    if let modelID = lastUsedModelID, !modelID.isEmpty {
        task.lastPipelineModelID = modelID
        try? modelContext.save()
    }
```

**Note:** AgentPipeline is large (~600+ lines). Use `grep -n "isCompleted = true\|progress = .done\|selectModel\|recommendation.modelID" Gus/Services/AgentPipeline.swift` to find exact lines before editing.

- [ ] **Step 2: Create OutcomeTracker in GusApp, add to dmsTimer**

Edit `Gus/GusApp.swift`.

**a)** Add the stored property near the other private vars (around line 38):

```swift
    private var outcomeTracker: OutcomeTracker?
```

**b)** After the `// Calibrated model selector` block (around line 271–275), create the tracker:

```swift
        // Outcome Tracker — records quality signals and aggregates into CalibrationMatrix daily
        let outcomeContext = ModelContext(container)
        let tracker = OutcomeTracker(modelContext: outcomeContext, auditLedger: auditLedger)
        self.outcomeTracker = tracker
```

**c)** Update the dmsTimer block. Find the timer closure (around line 279) and add the daily aggregation call. The full updated timer should look like:

```swift
        let trackerRef = tracker
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) {
            [weak dms, weak budgetService, weak auditLedger, weak scheduler, weak recruitment] _ in
            dms?.checkAndTrip()
            budgetService?.resetIfNewMonth()
            auditLedger?.archiveIfNeeded()
            scheduler?.checkScheduleUnblocks()
            recruitment?.archiveUnusedRoles()
            // Daily outcome aggregation — only fires once per calendar day
            if Self.shouldRunDailyAggregation() {
                UserDefaults.standard.set(Date(), forKey: "outcomeTracker.lastAggregationDate")
                Task { await trackerRef.aggregateOutcomes() }
            }
        }
```

**d)** Add the helper below `init()`:

```swift
    /// Returns true if daily outcome aggregation hasn't run yet today.
    private static func shouldRunDailyAggregation() -> Bool {
        guard let last = UserDefaults.standard.object(forKey: "outcomeTracker.lastAggregationDate") as? Date else {
            return true  // Never run
        }
        return !Calendar.current.isDateInToday(last)
    }
```

- [ ] **Step 3: Build check**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 4: Run full test suite to catch regressions**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 \
  | grep -E '(Test session|passed|failed)' | tail -5
```

Expected: All pre-existing tests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/GusApp.swift
git commit -m "feat(outcome): wire OutcomeTracker into GusApp daily timer; track lastUsedModelID in AgentPipeline"
```

---

## Chunk 3: Morning Review UI

### Task 6: MorningReviewViewModel

**Files:**
- Create: `Gus/ViewModels/MorningReviewViewModel.swift`
- Create: `GusTests/MorningReviewViewModelTests.swift`

**Context:** `MorningReviewViewModel` is `@Observable`. The `lastReviewedAt` timestamp is persisted in `UserDefaults` as a `TimeInterval` double (AppStorage doesn't support `Date` directly). The 6 sections are computed properties that do in-memory `fetch` + filter — this is acceptable because the task count is small (< 1000). `recordLooksGood(task:)` recovers `roleSlug` from `task.staffingPlan?.assignments.first(where: { $0.phase != "recruitment" })?.roleSlug`.

- [ ] **Step 1: Write the failing ViewModel tests**

Create `GusTests/MorningReviewViewModelTests.swift`:

```swift
import Testing
import Foundation
import SwiftData
@testable import Gus

struct MorningReviewViewModelTests {

    @Test func lastReviewedAtDefaultsToTwelveHoursAgo() {
        UserDefaults.standard.removeObject(forKey: "morningReview.lastReviewedAt")
        let vm = MorningReviewViewModel.__testMake()
        let twelveHoursAgo = Date().addingTimeInterval(-43200)
        // Allow 5 second variance
        #expect(abs(vm.lastReviewedAt.timeIntervalSince(twelveHoursAgo)) < 5)
    }

    @Test func markReviewedUpdatesTimestamp() {
        let vm = MorningReviewViewModel.__testMake()
        let before = Date()
        vm.markReviewed()
        #expect(vm.lastReviewedAt >= before)
    }

    @Test func needsAttentionIncludesUrgentAITasks() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, ProjectTask.self, configurations: config)
        let context = ModelContext(container)

        let project = Project(name: "Test", path: "/test")
        context.insert(project)
        let urgent = ProjectTask(title: "Critical bug", project: project)
        urgent.isAITask = true
        urgent.isUrgent = true
        context.insert(urgent)
        let normal = ProjectTask(title: "Normal task", project: project)
        normal.isAITask = true
        context.insert(normal)
        try context.save()

        let vm = MorningReviewViewModel(modelContext: context, outcomeTracker: nil, costTrendingService: nil)
        #expect(vm.needsAttention.contains { $0.id == urgent.id })
        #expect(!vm.needsAttention.contains { $0.id == normal.id })
    }

    @Test func completedOvernightFiltersToSinceLastReview() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, ProjectTask.self, configurations: config)
        let context = ModelContext(container)

        let project = Project(name: "Test", path: "/test")
        context.insert(project)

        // Completed 2h ago — should appear
        let recentTask = ProjectTask(title: "Recent", project: project)
        recentTask.isAITask = true
        recentTask.isCompleted = true
        recentTask.completedAt = Date().addingTimeInterval(-7200)
        context.insert(recentTask)

        // Completed 2 days ago — should NOT appear (before lastReviewedAt)
        let oldTask = ProjectTask(title: "Old", project: project)
        oldTask.isAITask = true
        oldTask.isCompleted = true
        oldTask.completedAt = Date().addingTimeInterval(-172800)
        context.insert(oldTask)

        try context.save()

        let vm = MorningReviewViewModel(modelContext: context, outcomeTracker: nil, costTrendingService: nil)
        // Set lastReviewedAt to 12h ago so recent (2h) shows but old (2d) doesn't
        vm.lastReviewedAt = Date().addingTimeInterval(-43200)

        #expect(vm.completedOvernight.contains { $0.id == recentTask.id })
        #expect(!vm.completedOvernight.contains { $0.id == oldTask.id })
    }

    @Test func inProgressExcludesCompletedTasks() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, ProjectTask.self, configurations: config)
        let context = ModelContext(container)

        let project = Project(name: "Test", path: "/test")
        context.insert(project)

        let running = ProjectTask(title: "Running", project: project)
        running.isAITask = true
        running.progress = .inProgress
        context.insert(running)

        let done = ProjectTask(title: "Done", project: project)
        done.isAITask = true
        done.progress = .done
        context.insert(done)

        try context.save()

        let vm = MorningReviewViewModel(modelContext: context, outcomeTracker: nil, costTrendingService: nil)
        #expect(vm.inProgress.contains { $0.id == running.id })
        #expect(!vm.inProgress.contains { $0.id == done.id })
    }

    @Test func upcomingOnlyShowsNotStartedWithEstimate() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Project.self, ProjectTask.self, configurations: config)
        let context = ModelContext(container)

        let project = Project(name: "Test", path: "/test")
        context.insert(project)

        let withEstimate = ProjectTask(title: "Has estimate", project: project)
        withEstimate.isAITask = true
        withEstimate.estimatedMinutes = 30
        context.insert(withEstimate)

        let withoutEstimate = ProjectTask(title: "No estimate", project: project)
        withoutEstimate.isAITask = true
        withoutEstimate.estimatedMinutes = 0
        context.insert(withoutEstimate)

        try context.save()

        let vm = MorningReviewViewModel(modelContext: context, outcomeTracker: nil, costTrendingService: nil)
        #expect(vm.upcoming.contains { $0.id == withEstimate.id })
        #expect(!vm.upcoming.contains { $0.id == withoutEstimate.id })
    }
}
```

- [ ] **Step 2: Run tests to confirm they fail**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/MorningReviewViewModelTests test 2>&1 | grep -E '(passed|failed|error:)'
```

Expected: FAIL — `MorningReviewViewModel` doesn't exist.

- [ ] **Step 3: Create MorningReviewViewModel.swift**

Create `Gus/ViewModels/MorningReviewViewModel.swift`:

```swift
import Foundation
import SwiftData
import Observation

@Observable
final class MorningReviewViewModel {
    private let modelContext: ModelContext
    private let outcomeTracker: OutcomeTracker?
    let costTrendingService: CostTrendingService?

    // MARK: - Last Reviewed Timestamp

    /// Persisted in UserDefaults as a TimeInterval double.
    /// Defaults to 12 hours ago on first launch so overnight work shows immediately.
    var lastReviewedAt: Date {
        get {
            let interval = UserDefaults.standard.double(forKey: "morningReview.lastReviewedAt")
            guard interval > 0 else { return Date().addingTimeInterval(-43200) }
            return Date(timeIntervalSince1970: interval)
        }
        set {
            UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "morningReview.lastReviewedAt")
        }
    }

    /// Alias — tasks/events after this date are "recent".
    var sinceDate: Date { lastReviewedAt }

    // MARK: - Section 1: Needs Attention

    /// AI tasks needing human attention: urgent, reminder due, or waiting > 48h.
    var needsAttention: [ProjectTask] {
        let all = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return all.filter { task in
            guard task.isAITask, !task.isCompleted else { return false }
            if task.isUrgent { return true }
            if task.isReminderDue { return true }
            if let since = task.waitingStateSince {
                return Date().timeIntervalSince(since) > 172800  // 48h
            }
            return false
        }.sorted { lhs, rhs in
            if lhs.isUrgent != rhs.isUrgent { return lhs.isUrgent }
            return lhs.createdAt < rhs.createdAt
        }
    }

    // MARK: - Section 2: Completed Overnight

    /// AI tasks completed since the last Morning Review.
    var completedOvernight: [ProjectTask] {
        let since = lastReviewedAt
        let all = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return all.filter { task in
            guard task.isAITask, task.isCompleted, let completedAt = task.completedAt else { return false }
            return completedAt > since
        }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    // MARK: - Section 3: In Progress

    /// AI tasks currently running or awaiting human input.
    var inProgress: [ProjectTask] {
        let all = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return all.filter { task in
            guard task.isAITask, !task.isCompleted else { return false }
            return task.progress == .inProgress || task.progress == .awaitingHuman
        }.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Section 4: Unblocked Today

    /// AI tasks auto-unblocked since the last review.
    var unblockedToday: [ProjectTask] {
        let since = lastReviewedAt
        let all = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return all.filter { task in
            guard let unblockedAt = task.unblockedAt else { return false }
            return unblockedAt > since
        }.sorted { ($0.unblockedAt ?? .distantPast) > ($1.unblockedAt ?? .distantPast) }
    }

    // MARK: - Section 6: Upcoming

    /// Not-yet-started AI tasks with an estimated duration. Capped at display of 5.
    var upcoming: [ProjectTask] {
        let all = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return all.filter { task in
            task.isAITask && !task.isCompleted &&
            task.progress == .notStarted &&
            task.estimatedMinutes > 0
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    // MARK: - Actions

    /// Mark the morning review complete — records the current time as lastReviewedAt.
    func markReviewed() {
        lastReviewedAt = Date()
    }

    /// Records explicit "Looks Good" outcome for a completed task.
    /// Requires `task.lastPipelineModelID` to be non-empty (set by AgentPipeline on completion).
    func recordLooksGood(task: ProjectTask) {
        guard !task.lastPipelineModelID.isEmpty else { return }
        let roleSlug = task.staffingPlan?.assignments
            .first { $0.phase != "recruitment" }?.roleSlug ?? ""
        let projectScope: String? = task.project?.path
        Task {
            await outcomeTracker?.recordOutcome(
                taskID: task.id,
                signal: .accepted,
                weight: 1.0,
                modelID: task.lastPipelineModelID,
                roleSlug: roleSlug,
                pipelinePhase: "completed",
                projectScope: projectScope
            )
        }
    }

    // MARK: - Init

    init(modelContext: ModelContext, outcomeTracker: OutcomeTracker?, costTrendingService: CostTrendingService?) {
        self.modelContext = modelContext
        self.outcomeTracker = outcomeTracker
        self.costTrendingService = costTrendingService
    }

    /// Test-only factory — isolated in-memory SwiftData container.
    static func __testMake() -> MorningReviewViewModel {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(
            for: Project.self, ProjectTask.self,
            configurations: config
        )
        return MorningReviewViewModel(
            modelContext: ModelContext(container),
            outcomeTracker: nil,
            costTrendingService: nil
        )
    }
}
```

- [ ] **Step 4: Run tests to confirm they pass**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/MorningReviewViewModelTests test 2>&1 | grep -E '(passed|failed|error:)'
```

Expected: All 5 MorningReviewViewModelTests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/ViewModels/MorningReviewViewModel.swift GusTests/MorningReviewViewModelTests.swift
git commit -m "feat(morning-review): add MorningReviewViewModel with 6-section task queries and outcome recording"
```

---

### Task 7: MorningReviewView + Navigation Tab

**Files:**
- Create: `Gus/Views/MorningReview/MorningReviewView.swift`
- Modify: `Gus/Views/MainWindow/MainWindowView.swift`
- Modify: `Gus/GusApp.swift`

**Context:** `MorningReviewView` is a scrollable view with 6 collapsible sections. `CostSummaryWidget` already exists in `Gus/Views/MorningReview/CostSummaryWidget.swift` and is used as-is for section 5. The Morning Review tab is inserted second (after Dashboard) in `MainWindowView`'s `TabView`. `MainWindowView` needs two new optional properties: `outcomeTracker: OutcomeTracker?` and `costTrendingService: CostTrendingService?`. In `GusApp`, these come from the already-created `outcomeTracker` and `costTrendingService` stored properties.

- [ ] **Step 1: Create MorningReviewView.swift**

Create `Gus/Views/MorningReview/MorningReviewView.swift`:

```swift
import SwiftUI
import SwiftData

struct MorningReviewView: View {
    @Bindable var viewModel: MorningReviewViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Morning Review")
                            .font(.title2.weight(.bold))
                        Text("Since \(viewModel.sinceDate.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Mark Reviewed") { viewModel.markReviewed() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                // Section 1: Needs Attention
                if !viewModel.needsAttention.isEmpty {
                    ReviewSection(
                        title: "Needs Attention",
                        icon: "exclamationmark.triangle.fill",
                        iconColor: .orange,
                        count: viewModel.needsAttention.count
                    ) {
                        ForEach(viewModel.needsAttention) { task in
                            NeedsAttentionRow(task: task)
                        }
                    }
                }

                // Section 2: Completed Overnight
                if !viewModel.completedOvernight.isEmpty {
                    ReviewSection(
                        title: "Completed Overnight",
                        icon: "checkmark.circle.fill",
                        iconColor: .green,
                        count: viewModel.completedOvernight.count
                    ) {
                        ForEach(viewModel.completedOvernight) { task in
                            CompletedTaskRow(task: task, onLooksGood: {
                                viewModel.recordLooksGood(task: task)
                            })
                        }
                    }
                }

                // Section 3: In Progress
                if !viewModel.inProgress.isEmpty {
                    ReviewSection(
                        title: "In Progress",
                        icon: "bolt.fill",
                        iconColor: .blue,
                        count: viewModel.inProgress.count
                    ) {
                        ForEach(viewModel.inProgress) { task in
                            ReviewTaskRow(task: task)
                        }
                    }
                }

                // Section 4: Unblocked Today
                if !viewModel.unblockedToday.isEmpty {
                    ReviewSection(
                        title: "Unblocked Today",
                        icon: "lock.open.fill",
                        iconColor: .purple,
                        count: viewModel.unblockedToday.count
                    ) {
                        ForEach(viewModel.unblockedToday) { task in
                            ReviewTaskRow(task: task)
                        }
                    }
                }

                // Section 5: Cost Summary (reuse existing widget)
                CostSummaryWidget(costTrendingService: viewModel.costTrendingService)
                    .padding(.horizontal, 16)

                // Section 6: Upcoming
                if !viewModel.upcoming.isEmpty {
                    ReviewSection(
                        title: "Upcoming",
                        icon: "calendar.badge.clock",
                        iconColor: .secondary,
                        count: viewModel.upcoming.count
                    ) {
                        ForEach(viewModel.upcoming.prefix(5)) { task in
                            ReviewTaskRow(task: task)
                        }
                        if viewModel.upcoming.count > 5 {
                            Text("+ \(viewModel.upcoming.count - 5) more")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 12)
                                .padding(.bottom, 4)
                        }
                    }
                }

                // Empty state — only shown when all sections are empty
                if viewModel.needsAttention.isEmpty &&
                   viewModel.completedOvernight.isEmpty &&
                   viewModel.inProgress.isEmpty &&
                   viewModel.unblockedToday.isEmpty &&
                   viewModel.upcoming.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.green)
                        Text("All clear!")
                            .font(.title3.weight(.semibold))
                        Text("No AI tasks need attention right now.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                }

                Spacer(minLength: 20)
            }
        }
    }
}

// MARK: - Section Container

private struct ReviewSection<Content: View>: View {
    let title: String
    let icon: String
    let iconColor: Color
    let count: Int
    @ViewBuilder let content: () -> Content

    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack {
                    Label(title, systemImage: icon)
                        .foregroundStyle(iconColor)
                        .font(.headline)
                    Spacer()
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary)
                        .clipShape(Capsule())
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
                .padding(.bottom, 8)
            }
        }
        .background(.quaternary.opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
    }
}

// MARK: - Row Views

private struct CompletedTaskRow: View {
    let task: ProjectTask
    let onLooksGood: () -> Void

    @State private var didTapLooksGood = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.body)
                    .lineLimit(2)
                if let completedAt = task.completedAt {
                    Text(completedAt.formatted(.relative(presentation: .named)))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if !didTapLooksGood && !task.lastPipelineModelID.isEmpty {
                Button("Looks Good") {
                    onLooksGood()
                    withAnimation { didTapLooksGood = true }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(.green)
            } else if didTapLooksGood {
                Label("Noted", systemImage: "hand.thumbsup.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct NeedsAttentionRow: View {
    let task: ProjectTask

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: task.isUrgent ? "exclamationmark.triangle.fill" : "bell.badge.fill")
                .foregroundStyle(task.isUrgent ? .orange : .yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.body)
                    .lineLimit(2)
                Text(reasonText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var reasonText: String {
        if task.isUrgent { return "Marked urgent" }
        if task.isReminderDue { return "Reminder due" }
        return "Waiting > 48h"
    }
}

private struct ReviewTaskRow: View {
    let task: ProjectTask

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.fill")
                .foregroundStyle(.tertiary)
                .font(.caption)
            Text(task.title)
                .font(.body)
                .lineLimit(2)
            Spacer()
            if task.estimatedMinutes > 0 {
                Text("\(task.estimatedMinutes)m")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
```

- [ ] **Step 2: Add Morning Review tab to MainWindowView**

Edit `Gus/Views/MainWindow/MainWindowView.swift`.

**a)** Add two optional properties after the existing declarations (around line 10):

```swift
    var outcomeTracker: OutcomeTracker?
    var costTrendingService: CostTrendingService?
```

**b)** After the Dashboard `TabView` item (the `.tag("dashboard")` block), insert the Morning Review tab:

```swift
            MorningReviewView(
                viewModel: MorningReviewViewModel(
                    modelContext: modelContext,
                    outcomeTracker: outcomeTracker,
                    costTrendingService: costTrendingService
                )
            )
            .tabItem { Label("Morning Review", systemImage: "sun.horizon.fill") }
            .tag("morningReview")
```

- [ ] **Step 3: Pass outcomeTracker and costTrendingService from GusApp**

Edit `Gus/GusApp.swift`. Find the `MainWindowView(...)` instantiation inside the `WindowGroup` body (around line 305+). Add the two new arguments:

```swift
            MainWindowView(
                modelContext: modelContext,
                menuBarVM: menuBarVM!,
                browserAutomationService: browserAutomationService,
                simulatorAutomationService: simulatorAutomationService,
                healthTracker: healthTracker,
                outcomeTracker: outcomeTracker,        // add this
                costTrendingService: costTrendingService  // add this
            )
```

**Note:** Read the actual `MainWindowView(...)` call in GusApp to see its exact argument labels before editing — the list may differ. Add only `outcomeTracker:` and `costTrendingService:` to whatever arguments are already there.

- [ ] **Step 4: Build check**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 5: Run full test suite**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 \
  | grep -E '(Test session|passed|failed)' | tail -5
```

Expected: All tests pass (OutcomeTrackerTests + MorningReviewViewModelTests + all pre-existing).

- [ ] **Step 6: Commit**

```bash
git add Gus/Views/MorningReview/MorningReviewView.swift \
  Gus/Views/MainWindow/MainWindowView.swift Gus/GusApp.swift
git commit -m "feat(morning-review): add MorningReviewView with 6 sections and navigation tab"
```

---

## Verification Checklist

1. **Schema migration**: Launch app on device with existing data → no crash. New `CalibrationMatrix` fields default to `nil`/`0`/`nil`. New `ProjectTask.lastPipelineModelID` defaults to `""`. `OutcomeRecord` table is created empty.

2. **Morning Review tab**: Open main window → "Morning Review" tab appears between Dashboard and Autopilot → view renders correctly with all 6 sections (or empty state if no AI tasks).

3. **Section filtering**: Complete an AI task → open Morning Review → it appears in "Completed Overnight" section. Wait until after `lastReviewedAt` window → click "Mark Reviewed" → task moves out of "Completed Overnight" on next view.

4. **Looks Good button**: Click "Looks Good" on a completed task that has `lastPipelineModelID` set → button shows "Noted" confirmation. Verify via Xcode debugger that `OutcomeRecord` was inserted in SwiftData.

5. **"Looks Good" hidden when no model**: For tasks completed without going through the pipeline (no `lastPipelineModelID`), "Looks Good" button should NOT appear — the row shows just the title and timestamp.

6. **Aggregation**: After 10+ outcomes recorded for the same (modelID, roleSlug), force `aggregateOutcomes()` (add a debug button to Morning Review or trigger via lldb). Verify `CalibrationMatrix.feedbackScore` and `blendedScore` are set. Verify `CalibratedModelSelector` now uses the blended score.

7. **Daily aggregation guard**: dmsTimer fires every 30 minutes. Check `shouldRunDailyAggregation()` prevents re-aggregation on the same calendar day.

8. **All tests pass**: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test` → 0 failures.

---

## Out of Scope (Deferred)

- **Apple Reminders sync** via EventKit — requires authorization entitlements and complex sync logic. Separate branch.
- **Calendar-aware scheduling** via EventKit — requires `EKEventStore` authorization, calendar query, and scheduling algorithm. Separate branch.
- **Correction language detection** — NLP to detect "that's wrong" / "try again" in task chat. Separate feature.
- **Passive 24h acceptance detection** — retroactive detection in `aggregateOutcomes()`. The infrastructure is ready (OutcomeRecord model supports `weight: 0.8` passive signals). Wire in a future pass when we have reliable modelID recovery.
- **Bradley-Terry pairwise rankings** — statistical model for ranking models from pairwise outcomes. Separate calibration feature.
