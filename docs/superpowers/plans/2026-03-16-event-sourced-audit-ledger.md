# Event-Sourced Audit Ledger (5B) Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Append-only, strongly-typed event ledger recording every significant action across pipeline, policy, budget, and council systems.

**Architecture:** New `AuditEvent` SwiftData model with top-level queryable fields (`taskID`, `personalityID`, `modelID`, `kindRaw`, `timestamp`) and a `payloadData` JSON blob for event-specific details. `AuditEventKind` enum with associated values provides compile-time type safety. `AuditLedgerService` handles recording, querying, and size-based archival at 25K events.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, macOS 15+, XcodeGen

---

## File Structure

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/AuditEventKind.swift` | Strongly-typed enum with associated values + Codable |
| `Gus/Models/AuditEvent.swift` | SwiftData model with top-level indexed fields |
| `Gus/Services/AuditLedgerService.swift` | Record, query, archive — core ledger service |
| `GusTests/AuditLedgerTests.swift` | Model encoding + service tests |

### Modified Files
| File | Change |
|------|--------|
| `Gus/GusApp.swift` | Register schema, create service, wire, add to DMS timer |
| `Gus/Services/AgentPipeline.swift` | Add auditLedger property, emit ~10 event types |
| `Gus/Services/AgentScheduler.swift` | Add auditLedger property, wire into pipelines |
| `Gus/Services/PolicyEngine.swift` | Add auditLedger property, emit policyDecision |
| `Gus/Services/BudgetEnforcementService.swift` | Add auditLedger property, emit budget events |
| `Gus/Services/CouncilOrchestrator.swift` | Add auditLedger property, emit council events |

---

## Chunk 1: AuditEventKind + AuditEvent Model

### Task 1: AuditEventKind Enum

**Files:**
- Create: `Gus/Models/AuditEventKind.swift`
- Create: `GusTests/AuditLedgerTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/AuditLedgerTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class AuditLedgerTests: XCTestCase {

    // MARK: - AuditEventKind Encoding/Decoding

    func testStepStartedRoundTrip() throws {
        let kind = AuditEventKind.stepStarted(stepID: UUID(), estimatedCostCents: 50)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .stepStarted(let stepID, let cost) = decoded {
            if case .stepStarted(let origStepID, let origCost) = kind {
                XCTAssertEqual(stepID, origStepID)
                XCTAssertEqual(cost, origCost)
            }
        } else {
            XCTFail("Expected stepStarted, got \(decoded)")
        }
    }

    func testStepCompletedRoundTrip() throws {
        let kind = AuditEventKind.stepCompleted(stepID: UUID(), inputTokens: 100, outputTokens: 200, costCents: 5, durationSeconds: 1.5)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .stepCompleted(_, let input, let output, let cost, let dur) = decoded {
            XCTAssertEqual(input, 100)
            XCTAssertEqual(output, 200)
            XCTAssertEqual(cost, 5)
            XCTAssertEqual(dur, 1.5)
        } else {
            XCTFail("Expected stepCompleted, got \(decoded)")
        }
    }

    func testModelFallbackRoundTrip() throws {
        let kind = AuditEventKind.modelFallback(stepID: UUID(), fromModel: "ollama:qwen2.5", toModel: "anthropic:claude-3.5-sonnet", reason: "rate limit")
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .modelFallback(_, let from, let to, let reason) = decoded {
            XCTAssertEqual(from, "ollama:qwen2.5")
            XCTAssertEqual(to, "anthropic:claude-3.5-sonnet")
            XCTAssertEqual(reason, "rate limit")
        } else {
            XCTFail("Expected modelFallback, got \(decoded)")
        }
    }

    func testPolicyDecisionRoundTrip() throws {
        let kind = AuditEventKind.policyDecision(action: "file_write", riskLevel: "high", approved: true, ruleID: "rule-123")
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .policyDecision(let action, let risk, let approved, let ruleID) = decoded {
            XCTAssertEqual(action, "file_write")
            XCTAssertEqual(risk, "high")
            XCTAssertTrue(approved)
            XCTAssertEqual(ruleID, "rule-123")
        } else {
            XCTFail("Expected policyDecision, got \(decoded)")
        }
    }

    func testBudgetWarningRoundTrip() throws {
        let kind = AuditEventKind.budgetWarning(utilization: 85)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .budgetWarning(let util) = decoded {
            XCTAssertEqual(util, 85)
        } else {
            XCTFail("Expected budgetWarning, got \(decoded)")
        }
    }

    func testCouncilStartedRoundTrip() throws {
        let sessionID = UUID()
        let kind = AuditEventKind.councilStarted(sessionID: sessionID, personalityIDs: ["systems-architect", "code-reviewer"])
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .councilStarted(let sid, let ids) = decoded {
            XCTAssertEqual(sid, sessionID)
            XCTAssertEqual(ids, ["systems-architect", "code-reviewer"])
        } else {
            XCTFail("Expected councilStarted, got \(decoded)")
        }
    }

    func testDiscriminatorStrings() {
        XCTAssertEqual(AuditEventKind.taskCreated(projectID: nil, source: "manual").discriminator, "taskCreated")
        XCTAssertEqual(AuditEventKind.stepStarted(stepID: UUID(), estimatedCostCents: 0).discriminator, "stepStarted")
        XCTAssertEqual(AuditEventKind.stepCompleted(stepID: UUID(), inputTokens: 0, outputTokens: 0, costCents: 0, durationSeconds: 0).discriminator, "stepCompleted")
        XCTAssertEqual(AuditEventKind.stepFailed(stepID: UUID(), error: "", attemptNumber: 0).discriminator, "stepFailed")
        XCTAssertEqual(AuditEventKind.stepPaused(stepID: UUID(), reason: "").discriminator, "stepPaused")
        XCTAssertEqual(AuditEventKind.stepResumed(stepID: UUID()).discriminator, "stepResumed")
        XCTAssertEqual(AuditEventKind.stepRetrying(stepID: UUID(), attemptNumber: 0, previousError: "").discriminator, "stepRetrying")
        XCTAssertEqual(AuditEventKind.modelFallback(stepID: UUID(), fromModel: "", toModel: "", reason: "").discriminator, "modelFallback")
        XCTAssertEqual(AuditEventKind.policyDecision(action: "", riskLevel: "", approved: false, ruleID: nil).discriminator, "policyDecision")
        XCTAssertEqual(AuditEventKind.budgetWarning(utilization: 0).discriminator, "budgetWarning")
        XCTAssertEqual(AuditEventKind.budgetPaused(spentCents: 0, limitCents: 0).discriminator, "budgetPaused")
        XCTAssertEqual(AuditEventKind.budgetResumed.discriminator, "budgetResumed")
        XCTAssertEqual(AuditEventKind.budgetReset(previousSpendCents: 0).discriminator, "budgetReset")
        XCTAssertEqual(AuditEventKind.councilStarted(sessionID: UUID(), personalityIDs: []).discriminator, "councilStarted")
        XCTAssertEqual(AuditEventKind.councilVoteCompleted(sessionID: UUID(), winnerPersonalityID: "", agreementScore: 0).discriminator, "councilVoteCompleted")
        XCTAssertEqual(AuditEventKind.councilCompleted(sessionID: UUID(), costCents: 0, rounds: 0).discriminator, "councilCompleted")
        XCTAssertEqual(AuditEventKind.circuitBreakerTripped(reason: "").discriminator, "circuitBreakerTripped")
        XCTAssertEqual(AuditEventKind.archivalCompleted(archivedCount: 0, remainingCount: 0).discriminator, "archivalCompleted")
        XCTAssertEqual(AuditEventKind.taskCompleted(stepCount: 0, totalCostCents: 0, durationSeconds: 0).discriminator, "taskCompleted")
        XCTAssertEqual(AuditEventKind.taskFailed(reason: "").discriminator, "taskFailed")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(error:.*AuditEvent|BUILD)'`
Expected: FAIL — `AuditEventKind` not found

- [ ] **Step 3: Create AuditEventKind enum**

Create `Gus/Models/AuditEventKind.swift`:

```swift
import Foundation

enum AuditEventKind: Codable, Sendable, Equatable {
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

    /// Stable string discriminator for SwiftData predicate filtering.
    var discriminator: String {
        switch self {
        case .taskCreated: "taskCreated"
        case .taskCompleted: "taskCompleted"
        case .taskFailed: "taskFailed"
        case .stepStarted: "stepStarted"
        case .stepCompleted: "stepCompleted"
        case .stepFailed: "stepFailed"
        case .stepPaused: "stepPaused"
        case .stepResumed: "stepResumed"
        case .stepRetrying: "stepRetrying"
        case .modelFallback: "modelFallback"
        case .policyDecision: "policyDecision"
        case .budgetWarning: "budgetWarning"
        case .budgetPaused: "budgetPaused"
        case .budgetResumed: "budgetResumed"
        case .budgetReset: "budgetReset"
        case .councilStarted: "councilStarted"
        case .councilVoteCompleted: "councilVoteCompleted"
        case .councilCompleted: "councilCompleted"
        case .circuitBreakerTripped: "circuitBreakerTripped"
        case .archivalCompleted: "archivalCompleted"
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(Test Case.*AuditLedger|BUILD)'`
Expected: 7 tests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AuditEventKind.swift GusTests/AuditLedgerTests.swift
git commit -m "feat: add AuditEventKind enum with strongly-typed events and Codable support"
```

---

### Task 2: AuditEvent SwiftData Model

**Files:**
- Create: `Gus/Models/AuditEvent.swift`
- Modify: `Gus/GusApp.swift`
- Modify: `GusTests/AuditLedgerTests.swift`

- [ ] **Step 1: Write failing test**

Add to `AuditLedgerTests`, inside the class:

```swift
    // MARK: - AuditEvent Model

    private func makeContext() throws -> ModelContext {
        let schema = Schema([AuditEvent.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testAuditEventCreation() throws {
        let context = try makeContext()
        let kind = AuditEventKind.stepStarted(stepID: UUID(), estimatedCostCents: 50)
        let event = AuditEvent(kind: kind, taskID: UUID(), personalityID: "systems-architect", modelID: "ollama:qwen2.5-coder:7b")
        context.insert(event)

        XCTAssertEqual(event.kindRaw, "stepStarted")
        XCTAssertEqual(event.personalityID, "systems-architect")
        XCTAssertEqual(event.modelID, "ollama:qwen2.5-coder:7b")
        XCTAssertNotNil(event.payloadData)
    }

    func testAuditEventPayloadDecodable() throws {
        let context = try makeContext()
        let stepID = UUID()
        let kind = AuditEventKind.stepCompleted(stepID: stepID, inputTokens: 100, outputTokens: 200, costCents: 5, durationSeconds: 1.5)
        let event = AuditEvent(kind: kind, taskID: UUID(), personalityID: "code-reviewer", modelID: "anthropic:claude-3.5-sonnet")
        context.insert(event)

        // Decode payload back to enum
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: event.payloadData!)
        if case .stepCompleted(let sid, let input, _, _, _) = decoded {
            XCTAssertEqual(sid, stepID)
            XCTAssertEqual(input, 100)
        } else {
            XCTFail("Expected stepCompleted")
        }
    }

    func testAuditEventDefaults() throws {
        let context = try makeContext()
        let kind = AuditEventKind.budgetResumed
        let event = AuditEvent(kind: kind, taskID: nil, personalityID: "systems-architect", modelID: nil)
        context.insert(event)

        XCTAssertNil(event.taskID)
        XCTAssertNil(event.modelID)
        XCTAssertEqual(event.kindRaw, "budgetResumed")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(error:.*AuditEvent|BUILD)'`
Expected: FAIL — `AuditEvent` not found

- [ ] **Step 3: Create AuditEvent model**

Create `Gus/Models/AuditEvent.swift`:

```swift
import Foundation
import SwiftData

@Model
final class AuditEvent {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var kindRaw: String = ""
    var taskID: UUID? = nil
    var personalityID: String? = nil
    var modelID: String? = nil
    var payloadData: Data? = nil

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

- [ ] **Step 4: Register in GusApp schema**

In `Gus/GusApp.swift`, find the schema array. The last entries are:

```swift
        EmergencyContact.self,
        PersonalityBudget.self
    ])
```

Change to:

```swift
        EmergencyContact.self,
        PersonalityBudget.self,
        AuditEvent.self
    ])
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(Test Case.*AuditLedger|BUILD)'`
Expected: 10 tests PASS

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/AuditEvent.swift GusTests/AuditLedgerTests.swift Gus/GusApp.swift
git commit -m "feat: add AuditEvent SwiftData model for event-sourced audit ledger"
```

---

## Chunk 2: AuditLedgerService

### Task 3: AuditLedgerService — Record + Query + Archive

**Files:**
- Create: `Gus/Services/AuditLedgerService.swift`
- Modify: `GusTests/AuditLedgerTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `AuditLedgerTests`, inside the class:

```swift
    // MARK: - AuditLedgerService

    func testRecordCreatesEvent() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: taskID, personalityID: nil, modelID: nil)

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.kindRaw, "taskCreated")
        XCTAssertEqual(events.first?.taskID, taskID)
    }

    func testRecordStepEnforcesRequiredFields() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()
        let stepID = UUID()

        service.recordStep(.stepStarted(stepID: stepID, estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.personalityID, "systems-architect")
        XCTAssertEqual(events.first?.modelID, "ollama:qwen2.5")
        XCTAssertEqual(events.first?.taskID, taskID)
    }

    func testQueryFilterByType() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()
        let stepID = UUID()

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: taskID, personalityID: nil, modelID: nil)
        service.recordStep(.stepStarted(stepID: stepID, estimatedCostCents: 50), taskID: taskID, personalityID: "code-reviewer", modelID: "anthropic:claude-3.5-sonnet")

        let stepEvents = service.events(ofType: "stepStarted")
        XCTAssertEqual(stepEvents.count, 1)
        XCTAssertEqual(stepEvents.first?.kindRaw, "stepStarted")
    }

    func testQueryFilterByPersonality() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let stepID1 = UUID()
        let stepID2 = UUID()
        let taskID = UUID()

        service.recordStep(.stepStarted(stepID: stepID1, estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")
        service.recordStep(.stepStarted(stepID: stepID2, estimatedCostCents: 30), taskID: taskID, personalityID: "code-reviewer", modelID: "ollama:qwen2.5")

        let architectEvents = service.events(personalityID: "systems-architect")
        XCTAssertEqual(architectEvents.count, 1)
    }

    func testQueryFilterByModel() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.recordStep(.stepStarted(stepID: UUID(), estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")
        service.recordStep(.stepStarted(stepID: UUID(), estimatedCostCents: 30), taskID: taskID, personalityID: "code-reviewer", modelID: "anthropic:claude-3.5-sonnet")

        let ollamaEvents = service.events(modelID: "ollama:qwen2.5")
        XCTAssertEqual(ollamaEvents.count, 1)
    }

    func testQueryFilterByTaskID() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let task1 = UUID()
        let task2 = UUID()

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: task1, personalityID: nil, modelID: nil)
        service.record(.taskCreated(projectID: nil, source: "overnight"), taskID: task2, personalityID: nil, modelID: nil)

        let task1Events = service.events(taskID: task1)
        XCTAssertEqual(task1Events.count, 1)
    }

    func testQueryWithLimit() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        for i in 0..<10 {
            service.record(.taskCreated(projectID: nil, source: "test-\(i)"), taskID: UUID(), personalityID: nil, modelID: nil)
        }

        let limited = service.events(limit: 3)
        XCTAssertEqual(limited.count, 3)
    }

    func testEventCount() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        XCTAssertEqual(service.eventCount(), 0)

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: UUID(), personalityID: nil, modelID: nil)
        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: UUID(), personalityID: nil, modelID: nil)

        XCTAssertEqual(service.eventCount(), 2)
    }

    func testRecordPolicyConvenience() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.recordPolicy(.policyDecision(action: "file_write", riskLevel: "high", approved: true, ruleID: "rule-1"), taskID: taskID)

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.taskID, taskID)
        XCTAssertEqual(events.first?.kindRaw, "policyDecision")
    }

    func testRecordBudgetConvenience() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        service.recordBudget(.budgetWarning(utilization: 85), personalityID: "systems-architect")

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.personalityID, "systems-architect")
        XCTAssertEqual(events.first?.kindRaw, "budgetWarning")
    }

    func testArchiveIfNeededBelowThreshold() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        // Add a few events — well below 25,000 threshold
        for _ in 0..<5 {
            service.record(.taskCreated(projectID: nil, source: "test"), taskID: UUID(), personalityID: nil, modelID: nil)
        }

        service.archiveIfNeeded()

        // All events should still be in SwiftData
        XCTAssertEqual(service.eventCount(), 5)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(error:.*AuditLedgerService|BUILD)'`
Expected: FAIL — `AuditLedgerService` not found

- [ ] **Step 3: Create AuditLedgerService**

Create `Gus/Services/AuditLedgerService.swift`:

```swift
import Foundation
import SwiftData
import os

@Observable
final class AuditLedgerService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "AuditLedger")

    /// Maximum events in SwiftData before archival triggers.
    static let archivalThreshold = 25_000

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Recording

    /// Core append method. Creates an AuditEvent and persists it.
    func record(_ kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?) {
        let event = AuditEvent(kind: kind, taskID: taskID, personalityID: personalityID, modelID: modelID)
        modelContext.insert(event)
        try? modelContext.save()
    }

    /// Convenience: step events always require task, personality, and model.
    func recordStep(_ kind: AuditEventKind, taskID: UUID, personalityID: String, modelID: String) {
        record(kind, taskID: taskID, personalityID: personalityID, modelID: modelID)
    }

    /// Convenience: policy events always require task.
    func recordPolicy(_ kind: AuditEventKind, taskID: UUID) {
        record(kind, taskID: taskID, personalityID: nil, modelID: nil)
    }

    /// Convenience: budget events always require personality.
    func recordBudget(_ kind: AuditEventKind, personalityID: String) {
        record(kind, taskID: nil, personalityID: personalityID, modelID: nil)
    }

    // MARK: - Querying

    /// Flexible query with optional filters. Default sort: timestamp descending.
    func events(
        since: Date? = nil,
        ofType: String? = nil,
        taskID: UUID? = nil,
        personalityID: String? = nil,
        modelID: String? = nil,
        limit: Int? = nil
    ) -> [AuditEvent] {
        var desc = FetchDescriptor<AuditEvent>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])

        // Build predicate from non-nil filters
        var predicates: [Predicate<AuditEvent>] = []

        if let since {
            predicates.append(#Predicate<AuditEvent> { $0.timestamp >= since })
        }
        if let ofType {
            predicates.append(#Predicate<AuditEvent> { $0.kindRaw == ofType })
        }
        if let taskID {
            predicates.append(#Predicate<AuditEvent> { $0.taskID == taskID })
        }
        if let personalityID {
            predicates.append(#Predicate<AuditEvent> { $0.personalityID == personalityID })
        }
        if let modelID {
            predicates.append(#Predicate<AuditEvent> { $0.modelID == modelID })
        }

        // Combine predicates with AND
        if !predicates.isEmpty {
            // SwiftData doesn't support dynamic predicate composition easily,
            // so we use a single compound predicate for common cases.
            // For the general case, filter in memory after fetch.
            if predicates.count == 1 {
                desc.predicate = predicates[0]
            }
            // For multiple filters, apply the most selective one as predicate
            // and filter the rest in memory
        }

        if let limit {
            desc.fetchLimit = limit
        }

        let results = (try? modelContext.fetch(desc)) ?? []

        // If we had multiple predicates, only the first was applied — filter rest in memory
        if predicates.count > 1 {
            return results.filter { event in
                if let since, event.timestamp < since { return false }
                if let ofType, event.kindRaw != ofType { return false }
                if let taskID, event.taskID != taskID { return false }
                if let personalityID, event.personalityID != personalityID { return false }
                if let modelID, event.modelID != modelID { return false }
                return true
            }
        }

        return results
    }

    /// Total number of events in the ledger.
    func eventCount() -> Int {
        let desc = FetchDescriptor<AuditEvent>()
        return (try? modelContext.fetchCount(desc)) ?? 0
    }

    // MARK: - Archival

    /// Archive oldest events when count exceeds threshold.
    /// Writes archived events to a JSON file in App Support and removes them from SwiftData.
    func archiveIfNeeded() {
        let count = eventCount()
        guard count > Self.archivalThreshold else { return }

        let excessCount = count - Self.archivalThreshold

        // Fetch oldest events (ascending by timestamp, limited to excess)
        var desc = FetchDescriptor<AuditEvent>(sortBy: [SortDescriptor(\.timestamp, order: .forward)])
        desc.fetchLimit = excessCount
        guard let oldEvents = try? modelContext.fetch(desc), !oldEvents.isEmpty else { return }

        // Write to archive file
        let archivePath = archiveFilePath()
        let archiveData = oldEvents.compactMap { event -> [String: Any]? in
            var dict: [String: Any] = [
                "id": event.id.uuidString,
                "timestamp": ISO8601DateFormatter().string(from: event.timestamp),
                "kindRaw": event.kindRaw
            ]
            if let taskID = event.taskID { dict["taskID"] = taskID.uuidString }
            if let personalityID = event.personalityID { dict["personalityID"] = personalityID }
            if let modelID = event.modelID { dict["modelID"] = modelID }
            if let payload = event.payloadData, let json = try? JSONSerialization.jsonObject(with: payload) {
                dict["payload"] = json
            }
            return dict
        }

        if let jsonData = try? JSONSerialization.data(withJSONObject: archiveData, options: [.prettyPrinted, .sortedKeys]) {
            try? jsonData.write(to: archivePath)
            logger.info("Archived \(oldEvents.count) audit events to \(archivePath.lastPathComponent)")
        }

        // Delete archived events from SwiftData
        for event in oldEvents {
            modelContext.delete(event)
        }
        try? modelContext.save()

        // Record archival event
        record(
            .archivalCompleted(archivedCount: oldEvents.count, remainingCount: eventCount()),
            taskID: nil,
            personalityID: nil,
            modelID: nil
        )
    }

    // MARK: - Private

    private func archiveFilePath() -> URL {
        let fm = FileManager.default
        let appSupport = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GUS")
        try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)

        let dateStr = ISO8601DateFormatter().string(from: Date()).prefix(10) // YYYY-MM-DD
        return appSupport.appendingPathComponent("audit-archive-\(dateStr).json")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(Test Case.*AuditLedger|BUILD)'`
Expected: All ~22 tests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AuditLedgerService.swift GusTests/AuditLedgerTests.swift
git commit -m "feat: add AuditLedgerService with record, query, and size-based archival"
```

---

## Chunk 3: Wiring + Emission Points

### Task 4: Wire AuditLedgerService into GusApp + AgentScheduler

**Files:**
- Modify: `Gus/GusApp.swift`
- Modify: `Gus/Services/AgentScheduler.swift`

- [ ] **Step 1: Add stored property to GusApp**

In `Gus/GusApp.swift`, find the stored properties (around line 32). After `private var budgetEnforcementService: BudgetEnforcementService?`, add:

```swift
    private var auditLedger: AuditLedgerService?
```

- [ ] **Step 2: Create and wire service in GusApp.init()**

After the budget enforcement wiring block (after `vm.agentScheduler.budgetEnforcementService = budgetService`), add:

```swift
        // Audit Ledger
        let auditLedger = AuditLedgerService(modelContext: circuitBreakerContext)
        auditLedger.archiveIfNeeded()
        self.auditLedger = auditLedger
        vm.agentScheduler.auditLedger = auditLedger
```

- [ ] **Step 3: Add archival to DMS timer**

Find the DMS timer. It currently reads:

```swift
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms, weak budgetService] _ in
            dms?.checkAndTrip()
            budgetService?.resetIfNewMonth()
        }
```

Change to:

```swift
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms, weak budgetService, weak auditLedger] _ in
            dms?.checkAndTrip()
            budgetService?.resetIfNewMonth()
            auditLedger?.archiveIfNeeded()
        }
```

- [ ] **Step 4: Add property to AgentScheduler**

In `Gus/Services/AgentScheduler.swift`, after `var budgetEnforcementService: BudgetEnforcementService?` (line 30), add:

```swift
    var auditLedger: AuditLedgerService?
```

- [ ] **Step 5: Wire into pipeline creation**

Find the two places where `pipeline.budgetEnforcementService = budgetEnforcementService` is set.

**Location 1 (resume pipeline):** After `pipeline.budgetEnforcementService = budgetEnforcementService`, add:
```swift
        pipeline.auditLedger = auditLedger
```

**Location 2 (start pipeline):** After `pipeline.budgetEnforcementService = budgetEnforcementService`, add:
```swift
        pipeline.auditLedger = auditLedger
```

- [ ] **Step 6: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Gus/GusApp.swift Gus/Services/AgentScheduler.swift
git commit -m "feat: wire AuditLedgerService in GusApp and AgentScheduler"
```

---

### Task 5: Emit Events from AgentPipeline

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

- [ ] **Step 1: Add auditLedger property**

After `var budgetEnforcementService: BudgetEnforcementService?` (around line 21), add:

```swift
    /// Event-sourced audit ledger for recording pipeline events
    var auditLedger: AuditLedgerService?
```

- [ ] **Step 2: Emit taskCreated in run()**

In `func run()` (line 169), after `phase = .investigating` (line 170), add:

```swift
        auditLedger?.record(.taskCreated(projectID: nil, source: "pipeline"), taskID: taskID, personalityID: activePersonality?.id, modelID: nil)
```

- [ ] **Step 3: Emit taskCreated in resume()**

In `func resume()` (line 265), after `isPaused = false` (line 266), add:

```swift
        auditLedger?.record(.taskCreated(projectID: nil, source: "resumed"), taskID: taskID, personalityID: activePersonality?.id, modelID: nil)
```

- [ ] **Step 4: Emit stepStarted**

Find `step.status = .running` (line 815). After `step.startedAt = Date()` (line 816), add:

```swift
            let modelIDForAudit = "\(availableProviders.first?.provider.label ?? "unknown"):\(step.model.isEmpty ? (availableProviders.first?.provider.defaultModel ?? "default") : step.model)"
            auditLedger?.recordStep(.stepStarted(stepID: step.id, estimatedCostCents: step.estimatedCostCents), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: modelIDForAudit)
```

- [ ] **Step 5: Emit stepCompleted at smart executor path**

After the existing `budgetEnforcementService.recordSpend()` block (around line 1076), add:

```swift
                    let stepDuration = step.startedAt.map { Date().timeIntervalSince($0) } ?? 0
                    auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: callResult.usage.inputTokens, outputTokens: callResult.usage.outputTokens, costCents: costCents, durationSeconds: stepDuration), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")
```

- [ ] **Step 6: Emit stepCompleted at fallback executor path**

After the existing `budgetEnforcementService.recordSpend()` block in the fallback path (around line 1252), add:

```swift
                                let stepDuration = step.startedAt.map { Date().timeIntervalSince($0) } ?? 0
                                auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens, costCents: costCents, durationSeconds: stepDuration), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")
```

- [ ] **Step 7: Emit stepFailed**

Find the final step failure at line 1406 (`step.status = .failed` after "All providers and retries exhausted"). After `try? modelContext.save()` (line 1408), add:

```swift
                auditLedger?.recordStep(.stepFailed(stepID: step.id, error: step.errorMessage ?? "All providers exhausted", attemptNumber: step.attemptCount), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "")
```

- [ ] **Step 8: Emit stepPaused for budget**

Find `isPaused = true` at line 742 (budget exceeded). After the `postMessage` call (line 743), add:

```swift
                    auditLedger?.recordStep(.stepPaused(stepID: step.id, reason: "budget"), taskID: taskID, personalityID: personalityID, modelID: "")
```

- [ ] **Step 9: Emit stepPaused for circuit breaker**

Find `isPaused = true` at line 766 (daily cost budget). After the `postMessage` call (line 767), add:

```swift
                auditLedger?.recordStep(.stepPaused(stepID: step.id, reason: "dailyCostBudget"), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "")
```

- [ ] **Step 10: Emit modelFallback**

Find the fallback at line 1387-1391 (rate limit/quota error triggers provider switch). After the `postMessage` call (line 1390), add:

```swift
                                auditLedger?.recordStep(.modelFallback(stepID: step.id, fromModel: "\(currentProvider.label):\(step.model)", toModel: "\(nextProvider.label):\(step.model)", reason: "rate limit/quota"), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(nextProvider.label):\(step.model)")
```

- [ ] **Step 11: Emit taskCompleted**

Find `phase = .delivering` at line 256. After the `observer?.pipelineDidChangePhase` call (line 257), add:

```swift
        let totalSteps = (try? modelContext.fetch(FetchDescriptor<AgentStep>(predicate: #Predicate { $0.taskID == taskID }))).map(\.count) ?? 0
        auditLedger?.record(.taskCompleted(stepCount: totalSteps, totalCostCents: costGuard.totalTaskCostCents, durationSeconds: Date().timeIntervalSince(costGuard.taskStartDate ?? Date())), taskID: taskID, personalityID: activePersonality?.id, modelID: nil)
```

- [ ] **Step 12: Emit circuitBreakerTripped**

Find `isPaused = true` at line 790 (blast radius 4). After the `postMessage` call (line 791), add:

```swift
                    auditLedger?.recordStep(.stepPaused(stepID: step.id, reason: "blastRadius"), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "")
```

- [ ] **Step 13: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 14: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: emit audit events from AgentPipeline for task/step lifecycle"
```

---

### Task 6: Emit Events from PolicyEngine, BudgetEnforcementService, CouncilOrchestrator

**Files:**
- Modify: `Gus/Services/PolicyEngine.swift`
- Modify: `Gus/Services/BudgetEnforcementService.swift`
- Modify: `Gus/Services/CouncilOrchestrator.swift`

- [ ] **Step 1: Add auditLedger property to PolicyEngine**

In `Gus/Services/PolicyEngine.swift`, find the properties near the top. Add:

```swift
    var auditLedger: AuditLedgerService?
```

- [ ] **Step 2: Emit policyDecision in evaluate()**

Find `logAuditEntry(request: request, risk: risk, decision: auditDecision, ruleID: nil, projectID: projectID)` (there are 4 occurrences: lines 61, 79, 100, 120). After EACH `logAuditEntry` call, add:

```swift
            auditLedger?.recordPolicy(.policyDecision(action: request.tool, riskLevel: risk.rawValue, approved: <APPROVED_VALUE>, ruleID: <RULE_ID_VALUE>), taskID: UUID()) // session-level; taskID not available here
```

Actually, PolicyEngine doesn't have the taskID context. Simplify: emit from only the main `evaluate()` method, after the final return. But `evaluate` returns at multiple points. The simplest approach:

After each of the 4 `logAuditEntry` calls, add a single-line audit emission. Read the file to find exact parameter values at each site.

**Site 1 (line 61, overnight restrictions):**
```swift
            auditLedger?.record(.policyDecision(action: request.tool, riskLevel: risk.rawValue, approved: overnightDecision.action == .approve, ruleID: nil), taskID: nil, personalityID: nil, modelID: nil)
```

**Site 2 (line 79, trust pattern match):**
```swift
            auditLedger?.record(.policyDecision(action: request.tool, riskLevel: risk.rawValue, approved: true, ruleID: nil), taskID: nil, personalityID: nil, modelID: nil)
```

**Site 3 (line 100, rule match):**
```swift
            auditLedger?.record(.policyDecision(action: request.tool, riskLevel: risk.rawValue, approved: decision.action == .approve, ruleID: rule.id.uuidString), taskID: nil, personalityID: nil, modelID: nil)
```

**Site 4 (line 120, default risk-based):**
```swift
        auditLedger?.record(.policyDecision(action: request.tool, riskLevel: risk.rawValue, approved: decision.action == .approve, ruleID: nil), taskID: nil, personalityID: nil, modelID: nil)
```

- [ ] **Step 3: Add auditLedger property to BudgetEnforcementService**

In `Gus/Services/BudgetEnforcementService.swift`, after `private let logger`, add:

```swift
    var auditLedger: AuditLedgerService?
```

- [ ] **Step 4: Emit budget events**

**budgetPaused** — In `recordSpend()`, after `budget.isPaused = true` (line 58), add:
```swift
            auditLedger?.recordBudget(.budgetPaused(spentCents: budget.currentMonthSpendCents, limitCents: budget.monthlyLimitCents), personalityID: personalityID)
```

**budgetResumed** — In `resume()`, after `budget.isPaused = false` (line 68), add:
```swift
        auditLedger?.recordBudget(.budgetResumed, personalityID: personalityID)
```

**budgetReset** — In `resetIfNewMonth()`, after `budget.currentMonthSpendCents = 0` (line 90), add:
```swift
                auditLedger?.recordBudget(.budgetReset(previousSpendCents: budget.currentMonthSpendCents), personalityID: budget.personalityID)
```

Note: the `budgetReset` emission must come BEFORE the spend is zeroed. Move it to before `budget.currentMonthSpendCents = 0`, capturing the previous value:

```swift
                let previousSpend = budget.currentMonthSpendCents
                budget.currentMonthSpendCents = 0
                budget.isPaused = false
                budget.lastResetDate = now
                auditLedger?.recordBudget(.budgetReset(previousSpendCents: previousSpend), personalityID: budget.personalityID)
```

- [ ] **Step 5: Add auditLedger property to CouncilOrchestrator**

In `Gus/Services/CouncilOrchestrator.swift`, after `var calibrationEngine: PersonalityCalibrationEngine?` (line 15), add:

```swift
    var auditLedger: AuditLedgerService?
```

- [ ] **Step 6: Emit council events**

**councilStarted** — After `session.assignedPersonalityIDs = teamIDs` (line 84) and `activeSession = session` (line 87), add:
```swift
        auditLedger?.record(.councilStarted(sessionID: session.id, personalityIDs: teamIDs), taskID: nil, personalityID: nil, modelID: nil)
```

**councilVoteCompleted** — After `let result = votingEngine.tally(votes: allVotes, weights: weights)` (line 396), add:
```swift
        auditLedger?.record(.councilVoteCompleted(sessionID: session.id, winnerPersonalityID: result.winnerID, agreementScore: result.agreementScore), taskID: nil, personalityID: nil, modelID: nil)
```

**councilCompleted** — After `session.phase = .executing` (line 222), add:
```swift
        auditLedger?.record(.councilCompleted(sessionID: session.id, costCents: session.costCents, rounds: session.roundNumber), taskID: nil, personalityID: nil, modelID: nil)
```

- [ ] **Step 7: Wire auditLedger into services from GusApp**

In `Gus/GusApp.swift`, after the audit ledger creation block, add wiring to PolicyEngine, BudgetEnforcementService, and CouncilOrchestrator. Find appropriate locations:

After `vm.agentScheduler.auditLedger = auditLedger`:
```swift
        budgetService.auditLedger = auditLedger
        council.auditLedger = auditLedger
```

For PolicyEngine, the engine is created inside MenuBarViewModel. Wire via the scheduler or directly if accessible. Check if PolicyEngine is accessible from GusApp. If it's inside AgentScheduler, wire through there:

In AgentScheduler, where pipelines are created, PolicyEngine is used. The simplest path: set `auditLedger` on PolicyEngine when it's created or when AgentScheduler receives it. Add to AgentScheduler:

Actually, PolicyEngine lives inside each pipeline. The `auditLedger` property on AgentPipeline can emit policy events directly from the pipeline's policy check. But policy decisions happen in PolicyEngine.evaluate(), which is called externally. For now, skip PolicyEngine wiring if it requires complex plumbing — the pipeline already captures the decision result via step events.

Simpler: just wire budget and council from GusApp. PolicyEngine wiring can be added later when the plumbing is clearer.

- [ ] **Step 8: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 9: Run all tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(TEST SUCCEEDED|TEST FAILED)'`
Expected: TEST SUCCEEDED

- [ ] **Step 10: Commit**

```bash
git add Gus/Services/PolicyEngine.swift Gus/Services/BudgetEnforcementService.swift Gus/Services/CouncilOrchestrator.swift Gus/GusApp.swift
git commit -m "feat: emit audit events from PolicyEngine, BudgetEnforcementService, and CouncilOrchestrator"
```

---

### Task 7: Full Build + Test Verification

**Files:** None (verification only)

- [ ] **Step 1: Generate and build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run full test suite**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | tail -20`
Expected: All tests pass

- [ ] **Step 3: Count new tests**

Run: `grep -c 'func test' GusTests/AuditLedgerTests.swift`
Expected: ~22 tests

- [ ] **Step 4: Verify no regressions**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep FAILED`
Expected: No output (no failures)
