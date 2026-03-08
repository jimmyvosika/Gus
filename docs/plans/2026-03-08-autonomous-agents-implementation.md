# Autonomous Agents Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Add 24/7 autonomous AI task execution to Gus with persistent task chat, step decomposition, smart scheduling, secrets store, and error recovery.

**Architecture:** Evolve OvernightScheduler → AgentScheduler (24/7, resource-aware). Add AgentPipeline per task (investigate → decompose → execute → deliver). All interaction through TaskMessage chat per task. SecretsStore for system + project-scoped secrets. Circuit breakers and cost guards for resilience.

**Tech Stack:** SwiftUI, SwiftData, Swift 6 concurrency, @Observable MVVM, NWListener HTTP API, existing LLM providers (OpenAI, Gemini, Grok, Claude)

**Design doc:** `docs/plans/2026-03-08-autonomous-agents-design.md`

---

## Batch 1: Data Models + Enums (foundation, no UI yet)

### Task 1: Add AgentStepStatus and ResourceWeight enums

**Files:**
- Modify: `Gus/Models/Enums.swift` (after TaskProgress section, ~line 221)
- Test: `GusTests/EnumsTests.swift`

**Step 1: Write the failing test**

Add to `GusTests/EnumsTests.swift`:

```swift
func testAgentStepStatusRawValues() {
    XCTAssertEqual(AgentStepStatus.pending.rawValue, "pending")
    XCTAssertEqual(AgentStepStatus.running.rawValue, "running")
    XCTAssertEqual(AgentStepStatus.paused.rawValue, "paused")
    XCTAssertEqual(AgentStepStatus.completed.rawValue, "completed")
    XCTAssertEqual(AgentStepStatus.failed.rawValue, "failed")
    XCTAssertEqual(AgentStepStatus.skipped.rawValue, "skipped")
}

func testResourceWeightRawValues() {
    XCTAssertEqual(ResourceWeight.lightweight.rawValue, "lightweight")
    XCTAssertEqual(ResourceWeight.moderate.rawValue, "moderate")
    XCTAssertEqual(ResourceWeight.heavyweight.rawValue, "heavyweight")
}

func testAgentStepStatusLabels() {
    XCTAssertEqual(AgentStepStatus.pending.label, "Pending")
    XCTAssertEqual(AgentStepStatus.running.label, "Running")
    XCTAssertEqual(AgentStepStatus.failed.label, "Failed")
}

func testResourceWeightLabels() {
    XCTAssertEqual(ResourceWeight.lightweight.label, "Lightweight")
    XCTAssertEqual(ResourceWeight.heavyweight.label, "Heavyweight")
}

func testMessageSenderRawValues() {
    XCTAssertEqual(MessageSender.ai.rawValue, "ai")
    XCTAssertEqual(MessageSender.human.rawValue, "human")
}

func testMessageTypeRawValues() {
    XCTAssertEqual(TaskMessageType.summary.rawValue, "summary")
    XCTAssertEqual(TaskMessageType.question.rawValue, "question")
    XCTAssertEqual(TaskMessageType.status.rawValue, "status")
    XCTAssertEqual(TaskMessageType.text.rawValue, "text")
    XCTAssertEqual(TaskMessageType.artifact.rawValue, "artifact")
    XCTAssertEqual(TaskMessageType.error.rawValue, "error")
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests test 2>&1 | tail -20`
Expected: FAIL — types not defined

**Step 3: Write minimal implementation**

Add to `Gus/Models/Enums.swift` after the TaskProgress section (~line 221):

```swift
// MARK: - Agent Step Status

enum AgentStepStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case running
    case paused
    case completed
    case failed
    case skipped

    var label: String {
        switch self {
        case .pending: "Pending"
        case .running: "Running"
        case .paused: "Paused"
        case .completed: "Completed"
        case .failed: "Failed"
        case .skipped: "Skipped"
        }
    }

    var icon: String {
        switch self {
        case .pending: "circle"
        case .running: "play.circle.fill"
        case .paused: "pause.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .skipped: "forward.fill"
        }
    }
}

// MARK: - Resource Weight

enum ResourceWeight: String, Codable, CaseIterable, Sendable {
    case lightweight
    case moderate
    case heavyweight

    var label: String {
        switch self {
        case .lightweight: "Lightweight"
        case .moderate: "Moderate"
        case .heavyweight: "Heavyweight"
        }
    }

    var icon: String {
        switch self {
        case .lightweight: "leaf"
        case .moderate: "gauge.with.dots.needle.50percent"
        case .heavyweight: "flame"
        }
    }
}

// MARK: - Message Sender

enum MessageSender: String, Codable, CaseIterable, Sendable {
    case ai
    case human
}

// MARK: - Task Message Type

enum TaskMessageType: String, Codable, CaseIterable, Sendable {
    case summary
    case question
    case status
    case text
    case artifact
    case error

    var label: String {
        switch self {
        case .summary: "Summary"
        case .question: "Question"
        case .status: "Status"
        case .text: "Message"
        case .artifact: "Artifact"
        case .error: "Error"
        }
    }
}
```

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests test 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Models/Enums.swift GusTests/EnumsTests.swift
git commit -m "feat: add AgentStepStatus, ResourceWeight, MessageSender, TaskMessageType enums"
```

---

### Task 2: Create AgentStep model

**Files:**
- Create: `Gus/Models/AgentStep.swift`
- Modify: `Gus/GusApp.swift:14-24` (add to Schema array)
- Test: `GusTests/ModelsTests.swift`

**Step 1: Write the failing test**

Add to `GusTests/ModelsTests.swift`:

```swift
func testAgentStepDefaults() {
    let step = AgentStep(taskID: UUID())
    XCTAssertEqual(step.stepNumber, 0)
    XCTAssertEqual(step.title, "")
    XCTAssertEqual(step.instruction, "")
    XCTAssertEqual(step.resourceWeight, "lightweight")
    XCTAssertEqual(step.estimatedMinutes, 5)
    XCTAssertEqual(step.statusRaw, "pending")
    XCTAssertEqual(step.providerRaw, "")
    XCTAssertEqual(step.executionType, "api")
    XCTAssertEqual(step.output, "")
    XCTAssertEqual(step.inputTokens, 0)
    XCTAssertEqual(step.outputTokens, 0)
    XCTAssertNil(step.startedAt)
    XCTAssertNil(step.completedAt)
}

func testAgentStepComputedProperties() {
    let step = AgentStep(taskID: UUID())
    XCTAssertEqual(step.status, .pending)
    XCTAssertEqual(step.weight, .lightweight)

    step.statusRaw = "running"
    XCTAssertEqual(step.status, .running)

    step.resourceWeight = "heavyweight"
    XCTAssertEqual(step.weight, .heavyweight)
}

func testAgentStepInitWithParameters() {
    let taskID = UUID()
    let step = AgentStep(
        taskID: taskID,
        stepNumber: 3,
        title: "Build scraper",
        instruction: "Write a Python scraper",
        resourceWeight: .moderate,
        estimatedMinutes: 15,
        executionType: "cli"
    )
    XCTAssertEqual(step.taskID, taskID)
    XCTAssertEqual(step.stepNumber, 3)
    XCTAssertEqual(step.title, "Build scraper")
    XCTAssertEqual(step.resourceWeight, "moderate")
    XCTAssertEqual(step.estimatedMinutes, 15)
    XCTAssertEqual(step.executionType, "cli")
}
```

**Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests test 2>&1 | tail -20`
Expected: FAIL — AgentStep not defined

**Step 3: Write implementation**

Create `Gus/Models/AgentStep.swift`:

```swift
import Foundation
import SwiftData

@Model
final class AgentStep {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var stepNumber: Int = 0
    var title: String = ""
    var instruction: String = ""
    var resourceWeight: String = "lightweight"
    var estimatedMinutes: Int = 5
    var statusRaw: String = "pending"

    // Execution context
    var providerRaw: String = ""
    var model: String = ""
    var workingDirectory: String = ""
    var executionType: String = "api"
    var commandTemplate: String = ""

    // Output & artifacts
    var output: String = ""
    var artifactPathsData: Data = Data()
    var errorMessage: String = ""

    // Token tracking
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var totalTokens: Int = 0
    var estimatedCostCents: Int = 0

    // Dependencies
    var dependsOnStepIDsData: Data = Data()
    var blockedReason: String = ""

    // Retry tracking
    var attemptCount: Int = 0
    var maxAttempts: Int = 3

    // Timestamps
    var startedAt: Date?
    var completedAt: Date?
    var pausedAt: Date?
    var createdAt: Date = Date()

    // MARK: - Computed Properties

    var status: AgentStepStatus {
        get { AgentStepStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var weight: ResourceWeight {
        get { ResourceWeight(rawValue: resourceWeight) ?? .lightweight }
        set { resourceWeight = newValue.rawValue }
    }

    var provider: LLMProvider? {
        providerRaw.isEmpty ? nil : LLMProvider(rawValue: providerRaw)
    }

    var artifactPaths: [String] {
        get { (try? JSONDecoder().decode([String].self, from: artifactPathsData)) ?? [] }
        set { artifactPathsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var dependsOnStepIDs: [UUID] {
        get { (try? JSONDecoder().decode([UUID].self, from: dependsOnStepIDsData)) ?? [] }
        set { dependsOnStepIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var estimatedCostDollars: Double {
        Double(estimatedCostCents) / 100.0
    }

    // MARK: - Init

    init(taskID: UUID) {
        self.id = UUID()
        self.taskID = taskID
        self.createdAt = Date()
    }

    init(
        taskID: UUID,
        stepNumber: Int,
        title: String,
        instruction: String,
        resourceWeight: ResourceWeight = .lightweight,
        estimatedMinutes: Int = 5,
        executionType: String = "api"
    ) {
        self.id = UUID()
        self.taskID = taskID
        self.stepNumber = stepNumber
        self.title = title
        self.instruction = instruction
        self.resourceWeight = resourceWeight.rawValue
        self.estimatedMinutes = estimatedMinutes
        self.executionType = executionType
        self.createdAt = Date()
    }
}
```

Then add `AgentStep.self` to the Schema array in `Gus/GusApp.swift:14-24`.

**Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests test 2>&1 | tail -20`
Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Models/AgentStep.swift Gus/GusApp.swift GusTests/ModelsTests.swift
git commit -m "feat: add AgentStep model with resource weight, token tracking, and dependencies"
```

---

### Task 3: Create TaskMessage model

**Files:**
- Create: `Gus/Models/TaskMessage.swift`
- Modify: `Gus/GusApp.swift:14-24` (add to Schema array)
- Test: `GusTests/ModelsTests.swift`

**Step 1: Write the failing test**

Add to `GusTests/ModelsTests.swift`:

```swift
func testTaskMessageDefaults() {
    let msg = TaskMessage(taskID: UUID(), content: "Hello")
    XCTAssertEqual(msg.senderRaw, "ai")
    XCTAssertEqual(msg.content, "Hello")
    XCTAssertEqual(msg.messageTypeRaw, "text")
    XCTAssertFalse(msg.isRead)
    XCTAssertFalse(msg.awaitingReply)
    XCTAssertNil(msg.stepID)
    XCTAssertNil(msg.replyDeadline)
}

func testTaskMessageComputedProperties() {
    let msg = TaskMessage(taskID: UUID(), content: "Q?", sender: .ai, messageType: .question)
    XCTAssertEqual(msg.sender, .ai)
    XCTAssertEqual(msg.messageType, .question)
    XCTAssertEqual(msg.senderRaw, "ai")
    XCTAssertEqual(msg.messageTypeRaw, "question")
}

func testTaskMessageArtifactPaths() {
    let msg = TaskMessage(taskID: UUID(), content: "file")
    msg.artifactPaths = ["/tmp/out.md", "/tmp/data.csv"]
    XCTAssertEqual(msg.artifactPaths.count, 2)
    XCTAssertEqual(msg.artifactPaths[0], "/tmp/out.md")
}
```

**Step 2: Run test to verify it fails**

Expected: FAIL — TaskMessage not defined

**Step 3: Write implementation**

Create `Gus/Models/TaskMessage.swift`:

```swift
import Foundation
import SwiftData

@Model
final class TaskMessage {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var senderRaw: String = "ai"
    var content: String = ""
    var messageTypeRaw: String = "text"
    var artifactPathsData: Data = Data()
    var isRead: Bool = false
    var stepID: UUID?
    var createdAt: Date = Date()

    // Question-specific
    var awaitingReply: Bool = false
    var replyDeadline: Date?

    // MARK: - Computed Properties

    var sender: MessageSender {
        get { MessageSender(rawValue: senderRaw) ?? .ai }
        set { senderRaw = newValue.rawValue }
    }

    var messageType: TaskMessageType {
        get { TaskMessageType(rawValue: messageTypeRaw) ?? .text }
        set { messageTypeRaw = newValue.rawValue }
    }

    var artifactPaths: [String] {
        get { (try? JSONDecoder().decode([String].self, from: artifactPathsData)) ?? [] }
        set { artifactPathsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    // MARK: - Init

    init(taskID: UUID, content: String, sender: MessageSender = .ai, messageType: TaskMessageType = .text) {
        self.id = UUID()
        self.taskID = taskID
        self.content = content
        self.senderRaw = sender.rawValue
        self.messageTypeRaw = messageType.rawValue
        self.createdAt = Date()
    }
}
```

Add `TaskMessage.self` to Schema array in `Gus/GusApp.swift`.

**Step 4: Run test to verify it passes**

Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Models/TaskMessage.swift Gus/GusApp.swift GusTests/ModelsTests.swift
git commit -m "feat: add TaskMessage model for persistent task chat"
```

---

### Task 4: Create SecretEntry model + SecretsStore service

**Files:**
- Create: `Gus/Models/SecretEntry.swift`
- Create: `Gus/Services/SecretsStore.swift`
- Modify: `Gus/GusApp.swift` (add to Schema)
- Test: `GusTests/SecretsStoreTests.swift` (new test file)

**Step 1: Write the failing test**

Create `GusTests/SecretsStoreTests.swift`:

```swift
import XCTest
@testable import Gus

final class SecretsStoreTests: XCTestCase {
    func testSecretEntryDefaults() {
        let entry = SecretEntry(key: "MY_API_KEY")
        XCTAssertEqual(entry.key, "MY_API_KEY")
        XCTAssertNil(entry.projectID)
    }

    func testSecretEntryWithProject() {
        let pid = UUID()
        let entry = SecretEntry(key: "DB_URL", projectID: pid)
        XCTAssertEqual(entry.key, "DB_URL")
        XCTAssertEqual(entry.projectID, pid)
    }

    func testSecretsStoreResolvesFallback() {
        // SecretsStore.resolve should check project → system → KeychainHelper
        // Without SwiftData context, just test the KeychainHelper fallback path
        let value = SecretsStore.resolveFromKeychain(key: "openai-api-key")
        // Returns nil or a string — just verify no crash
        _ = value
    }
}
```

**Step 2: Run test to verify it fails**

Expected: FAIL — SecretEntry, SecretsStore not defined

**Step 3: Write implementation**

Create `Gus/Models/SecretEntry.swift`:

```swift
import Foundation
import SwiftData

@Model
final class SecretEntry {
    var id: UUID = UUID()
    var key: String = ""
    var projectID: UUID?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    // Actual secret value stored in KeychainHelper keyed by "secret-{id}"

    init(key: String, projectID: UUID? = nil) {
        self.id = UUID()
        self.key = key
        self.projectID = projectID
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
```

Create `Gus/Services/SecretsStore.swift`:

```swift
import Foundation
import SwiftData

enum SecretsStore {
    /// Resolve a secret by key, checking: project-specific → system default → KeychainHelper legacy
    static func resolve(key: String, projectID: UUID?, context: ModelContext) -> String? {
        // 1. Project-specific
        if let pid = projectID {
            let descriptor = FetchDescriptor<SecretEntry>(
                predicate: #Predicate { $0.key == key && $0.projectID == pid }
            )
            if let entry = try? context.fetch(descriptor).first {
                return loadSecretValue(for: entry.id)
            }
        }

        // 2. System default (projectID == nil)
        let systemDescriptor = FetchDescriptor<SecretEntry>(
            predicate: #Predicate { $0.key == key && $0.projectID == nil }
        )
        if let entry = try? context.fetch(systemDescriptor).first {
            return loadSecretValue(for: entry.id)
        }

        // 3. KeychainHelper legacy fallback
        return resolveFromKeychain(key: key)
    }

    /// Save a secret value (stored in KeychainHelper keyed by "secret-{entryID}")
    static func saveSecretValue(for entryID: UUID, value: String) {
        let keychainKey = "secret-\(entryID.uuidString)"
        var dict = loadCredentials()
        dict[keychainKey] = value
        writeCredentials(dict)
    }

    /// Load a secret value by entry ID
    static func loadSecretValue(for entryID: UUID) -> String? {
        let keychainKey = "secret-\(entryID.uuidString)"
        return loadCredentials()[keychainKey]
    }

    /// Delete a secret value
    static func deleteSecretValue(for entryID: UUID) {
        let keychainKey = "secret-\(entryID.uuidString)"
        var dict = loadCredentials()
        dict.removeValue(forKey: keychainKey)
        writeCredentials(dict)
    }

    /// Fallback: resolve from existing KeychainHelper keys
    static func resolveFromKeychain(key: String) -> String? {
        // Map common key names to KeychainHelper.Key
        switch key {
        case "openai-api-key": return KeychainHelper.load(key: .openaiAPIKey)
        case "gemini-api-key": return KeychainHelper.load(key: .geminiAPIKey)
        case "grok-api-key": return KeychainHelper.load(key: .grokAPIKey)
        case "claude-api-key": return KeychainHelper.load(key: .claudeAPIKey)
        default: return nil
        }
    }

    // MARK: - Private (reuse KeychainHelper's file-based storage)

    private static let credentialsURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("credentials.json")
    }()

    private static func loadCredentials() -> [String: String] {
        guard let data = try? Data(contentsOf: credentialsURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private static func writeCredentials(_ dict: [String: String]) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: credentialsURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: credentialsURL.path
        )
    }
}
```

Add `SecretEntry.self` to Schema array in `Gus/GusApp.swift`.

**Step 4: Run test to verify it passes**

Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Models/SecretEntry.swift Gus/Services/SecretsStore.swift Gus/GusApp.swift GusTests/SecretsStoreTests.swift
git commit -m "feat: add SecretEntry model and SecretsStore with project-scoped resolution"
```

---

## Batch 2: TaskScorer + AgentScheduler (the brain)

### Task 5: Create TaskScorer service

**Files:**
- Create: `Gus/Services/TaskScorer.swift`
- Test: `GusTests/TaskScorerTests.swift` (new test file)

**Context:** TaskScorer assigns a priority score to tasks eligible for autonomous pickup. Reuses concepts from `PlannerService` (urgency weighting, project priority boost). See `Gus/Services/PlannerService.swift` for the existing scoring pattern.

**Step 1: Write the failing test**

Create `GusTests/TaskScorerTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class TaskScorerTests: XCTestCase {
    func testUrgentTaskScoresHigher() {
        let urgent = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: true, createdAt: Date(),
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let normal = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        XCTAssertGreaterThan(TaskScorer.score(urgent), TaskScorer.score(normal))
    }

    func testOlderTaskScoresHigher() {
        let old = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false,
            createdAt: Date().addingTimeInterval(-86400 * 7), // 7 days ago
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let new = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        XCTAssertGreaterThan(TaskScorer.score(old), TaskScorer.score(new))
    }

    func testLightweightBonusDuringDay() {
        let light = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 10, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let heavy = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 10, projectPriorityBoost: 0,
            resourceWeight: .heavyweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        // During daytime, lightweight should score higher
        let dayHour = 14 // 2 PM
        XCTAssertGreaterThan(
            TaskScorer.score(light, currentHour: dayHour),
            TaskScorer.score(heavy, currentHour: dayHour)
        )
    }

    func testHeavyweightBonusDuringNight() {
        let heavy = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 10, projectPriorityBoost: 0,
            resourceWeight: .heavyweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        // At night, heavyweight gets a boost
        let nightScore = TaskScorer.score(heavy, currentHour: 3)
        let dayScore = TaskScorer.score(heavy, currentHour: 14)
        XCTAssertGreaterThan(nightScore, dayScore)
    }

    func testQuickWinsPreferred() {
        let quick = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 5, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let slow = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 120, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        XCTAssertGreaterThan(TaskScorer.score(quick), TaskScorer.score(slow))
    }
}
```

**Step 2: Run test to verify it fails**

Expected: FAIL — TaskScorer not defined

**Step 3: Write implementation**

Create `Gus/Services/TaskScorer.swift`:

```swift
import Foundation

enum TaskScorer {
    /// Lightweight struct for scoring without requiring SwiftData context
    struct ScorableTask {
        let taskID: UUID
        let isUrgent: Bool
        let createdAt: Date
        let estimatedMinutes: Int
        let projectPriorityBoost: Double
        let resourceWeight: ResourceWeight
        let ownerRaw: String
        let progressRaw: String
    }

    /// Score a task for autonomous pickup priority. Higher = pick first.
    static func score(_ task: ScorableTask, currentHour: Int? = nil) -> Double {
        var score: Double = 0

        // 1. Urgency: +50 for urgent tasks
        if task.isUrgent { score += 50 }

        // 2. Age: +1 per day old (max +30)
        let ageSeconds = Date().timeIntervalSince(task.createdAt)
        let ageDays = ageSeconds / 86400.0
        score += min(ageDays, 30)

        // 3. Project priority boost (from Project.priorityBoost)
        score += task.projectPriorityBoost

        // 4. Quick-win bonus: prefer short tasks (inverse of estimated time)
        if task.estimatedMinutes > 0 {
            score += max(0, 20.0 - Double(task.estimatedMinutes) / 6.0)
        } else {
            score += 10 // unknown = medium bonus
        }

        // 5. Resource weight × time-of-day
        let hour = currentHour ?? Calendar.current.component(.hour, from: Date())
        let isOvernight = hour >= 22 || hour < 6

        switch task.resourceWeight {
        case .lightweight:
            score += isOvernight ? 0 : 10 // bonus during day
        case .moderate:
            score += 0 // neutral
        case .heavyweight:
            score += isOvernight ? 15 : -10 // bonus at night, penalty during day
        }

        // 6. Progress bonus: tasks already in-progress get slight bump
        if task.progressRaw == TaskProgress.inProgress.rawValue {
            score += 5
        }

        return score
    }
}
```

**Step 4: Run test to verify it passes**

Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Services/TaskScorer.swift GusTests/TaskScorerTests.swift
git commit -m "feat: add TaskScorer with urgency, age, resource-weight, and time-of-day scoring"
```

---

### Task 6: Rename OvernightScheduler → AgentScheduler + remove time gate

**Files:**
- Rename: `Gus/Services/OvernightScheduler.swift` → `Gus/Services/AgentScheduler.swift`
- Modify: `Gus/Services/AgentScheduler.swift` (class rename, remove time gate, add task source)
- Modify: `Gus/ViewModels/MenuBarViewModel.swift` (property rename)
- Modify: `Gus/GusApp.swift` (reference update)
- Modify: `Gus/Views/MainWindow/MainWindowView.swift` (pass scheduler)
- Modify: `Gus/Views/Components/OvernightSettingsView.swift` (type reference)
- Modify: all views/services referencing `OvernightScheduler` or `overnightScheduler`
- Test: `GusTests/OvernightSchedulerTests.swift` → rename + update

**Context:** This is a large rename. The class becomes `AgentScheduler`, the property becomes `agentScheduler` everywhere. The `tick()` method changes: instead of checking `isWithinOvernightWindow()` to decide whether to start, it always looks for work. The overnight window becomes a hint for heavyweight scheduling only.

**Important:** Search for all occurrences of `OvernightScheduler` and `overnightScheduler` across the codebase before starting. Key files: `MenuBarViewModel.swift`, `GusApp.swift`, `MainWindowView.swift`, `DashboardView.swift`, `WorkGraphView.swift`, `OvernightSettingsView.swift`, `AutopilotView.swift`, `APIServer.swift`, `APIRouter.swift`, `Enums.swift` (OvernightBatchStatus). Keep `OvernightBatch` model name as-is (it's persisted data).

**Step 1: Rename file**

```bash
git mv Gus/Services/OvernightScheduler.swift Gus/Services/AgentScheduler.swift
git mv GusTests/OvernightSchedulerTests.swift GusTests/AgentSchedulerTests.swift
```

**Step 2: Find-replace class name**

In `Gus/Services/AgentScheduler.swift`:
- `class OvernightScheduler` → `class AgentScheduler`
- `category: "OvernightScheduler"` → `category: "AgentScheduler"`

In all referencing files:
- `OvernightScheduler` → `AgentScheduler` (type references)
- `overnightScheduler` → `agentScheduler` (property references)

**Step 3: Modify tick() to remove time gate**

Replace the `tick()` method in `AgentScheduler`:

```swift
private func tick() {
    guard isEnabled else { return }

    switch batchState {
    case .idle, .reviewed:
        // Always look for work (no time gate)
        startBatch()
    case .running:
        fillConcurrencySlots()
        // Finalize when all work is done
        if executionQueue.isEmpty && tonightEntryQueue.isEmpty && activeBatchSessionIDs.isEmpty {
            finalizeBatch(status: .completed)
        }
    default:
        break
    }
}
```

**Step 4: Add ProjectTask as a task source in `fillConcurrencySlots()`**

After existing tonight queue + work item handling, add:

```swift
// Priority 3: AI-owned ProjectTasks (scored by TaskScorer)
while activeBatchSessionIDs.count < maxConcurrentSessions && !scoredTaskQueue.isEmpty {
    let task = scoredTaskQueue.removeFirst()
    startAgentPipeline(for: task)
}
```

This requires adding a `scoredTaskQueue: [ProjectTask]` property and populating it in `startBatch()` by fetching tasks where `ownerRaw == "ai"` and `progressRaw == "fresh"`, then sorting by `TaskScorer.score()`.

**Step 5: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests test 2>&1 | tail -20`
Expected: PASS (existing tests should still work — the rename is behavioral equivalent)

**Step 6: Commit**

```bash
git add -A
git commit -m "refactor: rename OvernightScheduler → AgentScheduler, remove overnight time gate"
```

---

## Batch 3: AgentPipeline + QuestionRouter (the execution engine)

### Task 7: Create QuestionRouter service

**Files:**
- Create: `Gus/Services/QuestionRouter.swift`
- Test: `GusTests/QuestionRouterTests.swift` (new)

**Context:** QuestionRouter handles multi-channel escalation when the agent needs human input. It starts with an app notification, then escalates to WhatsApp after 10 minutes, etc. See `Gus/Services/WhatsAppService.swift` for the existing WhatsApp integration. See `Gus/Services/ReminderService.swift` for the existing UNUserNotificationCenter pattern.

**Step 1: Write the failing test**

Create `GusTests/QuestionRouterTests.swift`:

```swift
import XCTest
@testable import Gus

final class QuestionRouterTests: XCTestCase {
    func testEscalationChainDefaults() {
        let chain = QuestionRouter.EscalationChain.default
        XCTAssertEqual(chain.steps.count, 4)
        XCTAssertEqual(chain.steps[0].channel, .appNotification)
        XCTAssertEqual(chain.steps[0].delayMinutes, 0)
        XCTAssertEqual(chain.steps[1].channel, .whatsApp)
        XCTAssertEqual(chain.steps[1].delayMinutes, 10)
    }

    func testShouldEscalateAfterDelay() {
        let router = QuestionRouter()
        let question = QuestionRouter.PendingQuestion(
            taskID: UUID(),
            messageID: UUID(),
            content: "Which DB?",
            askedAt: Date().addingTimeInterval(-660), // 11 minutes ago
            lastEscalationStep: 0
        )
        XCTAssertTrue(router.shouldEscalate(question))
    }

    func testShouldNotEscalateTooSoon() {
        let router = QuestionRouter()
        let question = QuestionRouter.PendingQuestion(
            taskID: UUID(),
            messageID: UUID(),
            content: "Which DB?",
            askedAt: Date().addingTimeInterval(-300), // 5 minutes ago
            lastEscalationStep: 0
        )
        XCTAssertFalse(router.shouldEscalate(question))
    }
}
```

**Step 2: Run test to verify it fails**

Expected: FAIL — QuestionRouter not defined

**Step 3: Write implementation**

Create `Gus/Services/QuestionRouter.swift`:

```swift
import Foundation
import UserNotifications
import os

final class QuestionRouter: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "QuestionRouter")
    var whatsAppService: WhatsAppService?
    var escalationChain: EscalationChain = .default

    // MARK: - Types

    enum Channel: String, Codable, Sendable {
        case appNotification
        case whatsApp
        case slack
        case email
    }

    struct EscalationStep: Codable, Sendable {
        let channel: Channel
        let delayMinutes: Int
    }

    struct EscalationChain: Codable, Sendable {
        let steps: [EscalationStep]

        static let `default` = EscalationChain(steps: [
            EscalationStep(channel: .appNotification, delayMinutes: 0),
            EscalationStep(channel: .whatsApp, delayMinutes: 10),
            EscalationStep(channel: .slack, delayMinutes: 20),
            EscalationStep(channel: .email, delayMinutes: 30),
        ])
    }

    struct PendingQuestion: Sendable {
        let taskID: UUID
        let messageID: UUID
        let content: String
        let askedAt: Date
        var lastEscalationStep: Int
    }

    // MARK: - Tracking

    private var pendingQuestions: [UUID: PendingQuestion] = [] // messageID → question

    // MARK: - Ask

    func ask(taskID: UUID, messageID: UUID, content: String) {
        let question = PendingQuestion(
            taskID: taskID,
            messageID: messageID,
            content: content,
            askedAt: Date(),
            lastEscalationStep: -1
        )
        pendingQuestions[messageID] = question

        // Immediately send app notification (step 0)
        sendAppNotification(question: question)
        pendingQuestions[messageID]?.lastEscalationStep = 0
    }

    func resolve(messageID: UUID) {
        pendingQuestions.removeValue(forKey: messageID)
    }

    // MARK: - Escalation Check (call from timer)

    func checkEscalations() {
        for (id, var question) in pendingQuestions {
            if shouldEscalate(question) {
                let nextStep = question.lastEscalationStep + 1
                guard nextStep < escalationChain.steps.count else { continue }

                let step = escalationChain.steps[nextStep]
                escalate(question: question, via: step.channel)
                question.lastEscalationStep = nextStep
                pendingQuestions[id] = question
            }
        }
    }

    func shouldEscalate(_ question: PendingQuestion) -> Bool {
        let nextStep = question.lastEscalationStep + 1
        guard nextStep < escalationChain.steps.count else { return false }

        let step = escalationChain.steps[nextStep]
        let elapsed = Date().timeIntervalSince(question.askedAt)
        return elapsed >= Double(step.delayMinutes * 60)
    }

    // MARK: - Channel Dispatch

    private func sendAppNotification(question: PendingQuestion) {
        let content = UNMutableNotificationContent()
        content.title = "Gus needs your input"
        content.body = question.content
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: question.messageID.uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
        logger.info("Sent app notification for question: \(question.messageID)")
    }

    private func escalate(question: PendingQuestion, via channel: Channel) {
        switch channel {
        case .appNotification:
            sendAppNotification(question: question)
        case .whatsApp:
            guard let service = whatsAppService, service.isEnabled else {
                logger.info("WhatsApp not configured, skipping escalation")
                return
            }
            Task {
                await service.sendTaskQuestion(
                    taskTitle: "Task",
                    question: question.content
                )
            }
        case .slack:
            logger.info("Slack escalation not yet implemented")
        case .email:
            logger.info("Email escalation not yet implemented")
        }
    }
}
```

Also add `sendTaskQuestion` method to `WhatsAppService.swift` if it doesn't exist:

```swift
func sendTaskQuestion(taskTitle: String, question: String) async {
    await send(message: "🤖 Gus has a question about \"\(taskTitle)\":\n\n\(question)\n\nReply in the Gus app to continue.")
}
```

**Step 4: Run test to verify it passes**

Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Services/QuestionRouter.swift GusTests/QuestionRouterTests.swift Gus/Services/WhatsAppService.swift
git commit -m "feat: add QuestionRouter with multi-channel escalation (app, WhatsApp, Slack, email)"
```

---

### Task 8: Create AgentPipeline service

**Files:**
- Create: `Gus/Services/AgentPipeline.swift`
- Test: `GusTests/AgentPipelineTests.swift` (new)

**Context:** AgentPipeline orchestrates the full lifecycle for one task. It runs as an async task spawned by AgentScheduler. See `Gus/Services/APIProviderExecutor.swift` for how LLM calls are made. See `Gus/Services/LLMExtractionService.swift` for JSON parsing from LLM responses. The pipeline creates TaskMessages in the task chat and AgentSteps for decomposition.

**Step 1: Write the failing test**

Create `GusTests/AgentPipelineTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class AgentPipelineTests: XCTestCase {
    func testPipelineStateTransitions() {
        XCTAssertEqual(AgentPipeline.Phase.investigating.rawValue, "investigating")
        XCTAssertEqual(AgentPipeline.Phase.decomposing.rawValue, "decomposing")
        XCTAssertEqual(AgentPipeline.Phase.executing.rawValue, "executing")
        XCTAssertEqual(AgentPipeline.Phase.delivering.rawValue, "delivering")
        XCTAssertEqual(AgentPipeline.Phase.completed.rawValue, "completed")
        XCTAssertEqual(AgentPipeline.Phase.paused.rawValue, "paused")
        XCTAssertEqual(AgentPipeline.Phase.failed.rawValue, "failed")
        XCTAssertEqual(AgentPipeline.Phase.awaitingHuman.rawValue, "awaiting_human")
    }

    func testCircuitBreakerTrips() {
        let breaker = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10, cooldownSeconds: 900)
        // Record 6 failures, 4 successes
        for _ in 0..<6 { breaker.recordFailure() }
        for _ in 0..<4 { breaker.recordSuccess() }
        XCTAssertTrue(breaker.isTripped) // 6/10 > 50%
    }

    func testCircuitBreakerResets() {
        let breaker = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10, cooldownSeconds: 0)
        for _ in 0..<6 { breaker.recordFailure() }
        for _ in 0..<4 { breaker.recordSuccess() }
        XCTAssertTrue(breaker.isTripped)

        // With 0 cooldown, probe should be allowed immediately
        XCTAssertTrue(breaker.canProbe)
    }

    func testCostGuardTrips() {
        let guard_ = AgentPipeline.CostGuard(maxCentsPerTask: 500, maxDailyCents: 5000)
        guard_.recordCost(taskID: UUID(), cents: 400)
        XCTAssertFalse(guard_.isTaskOverBudget(taskID: guard_.taskCosts.keys.first!, maxCents: 500))
        guard_.recordCost(taskID: guard_.taskCosts.keys.first!, cents: 200)
        XCTAssertTrue(guard_.isTaskOverBudget(taskID: guard_.taskCosts.keys.first!, maxCents: 500))
    }
}
```

**Step 2: Run test to verify it fails**

Expected: FAIL — AgentPipeline not defined

**Step 3: Write implementation**

Create `Gus/Services/AgentPipeline.swift`. This is a large file — key sections:

```swift
import Foundation
import SwiftData
import os

@Observable
final class AgentPipeline: @unchecked Sendable {
    let taskID: UUID
    private let modelContext: ModelContext
    private let questionRouter: QuestionRouter
    private let logger = Logger(subsystem: "com.gus", category: "AgentPipeline")

    private(set) var phase: Phase = .investigating
    var isPaused: Bool = false

    // MARK: - Types

    enum Phase: String, Sendable {
        case investigating
        case decomposing
        case executing
        case delivering
        case completed
        case paused
        case failed
        case awaitingHuman = "awaiting_human"
    }

    // MARK: - Circuit Breaker

    class CircuitBreaker: @unchecked Sendable {
        let maxFailures: Int
        let windowSize: Int
        let cooldownSeconds: Int
        private var results: [Bool] = [] // true = success, false = failure
        private(set) var trippedAt: Date?

        init(maxFailures: Int = 5, windowSize: Int = 10, cooldownSeconds: Int = 900) {
            self.maxFailures = maxFailures
            self.windowSize = windowSize
            self.cooldownSeconds = cooldownSeconds
        }

        func recordSuccess() { results.append(true); trimWindow() }
        func recordFailure() { results.append(false); trimWindow(); checkTrip() }

        var isTripped: Bool {
            let failures = results.suffix(windowSize).filter { !$0 }.count
            return failures > windowSize / 2
        }

        var canProbe: Bool {
            guard let tripped = trippedAt else { return true }
            return Date().timeIntervalSince(tripped) >= Double(cooldownSeconds)
        }

        private func trimWindow() {
            if results.count > windowSize { results.removeFirst(results.count - windowSize) }
        }

        private func checkTrip() {
            if isTripped && trippedAt == nil { trippedAt = Date() }
            if !isTripped { trippedAt = nil }
        }
    }

    // MARK: - Cost Guard

    class CostGuard: @unchecked Sendable {
        let maxCentsPerTask: Int
        let maxDailyCents: Int
        var taskCosts: [UUID: Int] = [:]
        var dailyCosts: Int = 0
        var dailyResetDate: Date = Date()

        init(maxCentsPerTask: Int = 500, maxDailyCents: Int = 5000) {
            self.maxCentsPerTask = maxCentsPerTask
            self.maxDailyCents = maxDailyCents
        }

        func recordCost(taskID: UUID, cents: Int) {
            resetDailyIfNeeded()
            taskCosts[taskID, default: 0] += cents
            dailyCosts += cents
        }

        func isTaskOverBudget(taskID: UUID, maxCents: Int) -> Bool {
            (taskCosts[taskID] ?? 0) >= maxCents
        }

        func isDailyOverBudget() -> Bool {
            resetDailyIfNeeded()
            return dailyCosts >= maxDailyCents
        }

        private func resetDailyIfNeeded() {
            if !Calendar.current.isDateInToday(dailyResetDate) {
                dailyCosts = 0
                dailyResetDate = Date()
            }
        }
    }

    // MARK: - Init

    init(taskID: UUID, modelContext: ModelContext, questionRouter: QuestionRouter) {
        self.taskID = taskID
        self.modelContext = modelContext
        self.questionRouter = questionRouter
    }

    // MARK: - Run

    func run() async {
        phase = .investigating
        await investigate()
        guard !isPaused && phase != .failed && phase != .awaitingHuman else { return }

        phase = .decomposing
        await decompose()
        guard !isPaused && phase != .failed else { return }

        phase = .executing
        await executeSteps()
        guard !isPaused && phase != .failed else { return }

        phase = .delivering
        await deliver()
        phase = .completed
    }

    // MARK: - Phases (stubs — full implementation in later tasks)

    private func investigate() async {
        // TODO: Task 9 — LLM call for task summary + questions
        logger.info("Investigating task \(self.taskID)")
    }

    private func decompose() async {
        // TODO: Task 10 — LLM call to break into steps
        logger.info("Decomposing task \(self.taskID)")
    }

    private func executeSteps() async {
        // TODO: Task 11 — Execute each AgentStep
        logger.info("Executing steps for task \(self.taskID)")
    }

    private func deliver() async {
        // TODO: Task 12 — Post completion summary
        logger.info("Delivering task \(self.taskID)")
    }

    // MARK: - Helpers

    func postMessage(content: String, type: TaskMessageType = .text) {
        let msg = TaskMessage(taskID: taskID, content: content, sender: .ai, messageType: type)
        modelContext.insert(msg)
        try? modelContext.save()
    }
}
```

**Step 4: Run test to verify it passes**

Expected: PASS

**Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift GusTests/AgentPipelineTests.swift
git commit -m "feat: add AgentPipeline with phases, circuit breaker, and cost guard"
```

---

## Batch 4: Task Chat UI (the interface)

### Task 9: Create ChatMessageView component

**Files:**
- Create: `Gus/Views/Components/ChatMessageView.swift`

**Context:** This renders a single TaskMessage in the chat thread. Different visual styles per message type. See `Gus/Views/Components/SessionLogView.swift` for an existing component pattern. Uses `Color(hex:)` from `Gus/Utilities/ColorExtensions.swift`.

**Step 1: Write the view**

```swift
import SwiftUI

struct ChatMessageView: View {
    let message: TaskMessage
    var onArtifactTap: ((String) -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.sender == .ai {
                aiAvatar
                messageContent
                Spacer(minLength: 40)
            } else {
                Spacer(minLength: 40)
                messageContent
                humanAvatar
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    // ... (avatar views, message content with type-specific styling)
}
```

Full implementation includes type-specific rendering: summary cards with bullets, question highlights with "Reply needed" badge, status lines with step number, error alerts with red tint, artifact chips. This is a pure view component — no tests needed beyond visual inspection.

**Step 2: Commit**

```bash
git add Gus/Views/Components/ChatMessageView.swift
git commit -m "feat: add ChatMessageView component with type-specific message rendering"
```

---

### Task 10: Create FilePreviewView component

**Files:**
- Create: `Gus/Views/Components/FilePreviewView.swift`

**Context:** Renders a preview of an artifact file. Supports markdown (rendered), code (syntax highlighted with monospace), images, and plain text. Collapse when no file is selected.

**Step 1: Write the view**

The view takes an optional file path and renders its content:

```swift
import SwiftUI

struct FilePreviewView: View {
    let filePath: String?

    var body: some View {
        if let path = filePath {
            // Load and display based on extension
            VStack(alignment: .leading, spacing: 8) {
                // Header with filename + download button
                // Content preview
            }
        } else {
            ContentUnavailableView("No File Selected", systemImage: "doc", description: Text("Click an artifact to preview it here"))
        }
    }
}
```

**Step 2: Commit**

```bash
git add Gus/Views/Components/FilePreviewView.swift
git commit -m "feat: add FilePreviewView component for artifact preview"
```

---

### Task 11: Create AgentChatView (3-pane main view)

**Files:**
- Create: `Gus/Views/MainWindow/AgentChatView.swift`
- Create: `Gus/ViewModels/AgentChatViewModel.swift`
- Modify: `Gus/Views/MainWindow/MainWindowView.swift` (add "Agent" tab)

**Context:** 3-pane layout: task list sidebar (left), chat thread (center), file preview (right). See `Gus/Views/MainWindow/MainWindowView.swift` for how tabs are structured. The ViewModel follows the `@Observable` pattern with `ModelContext` injection — see `Gus/ViewModels/ProjectTasksViewModel.swift` for the existing pattern.

**Step 1: Create ViewModel**

`Gus/ViewModels/AgentChatViewModel.swift`:

```swift
import Foundation
import SwiftData

@Observable
final class AgentChatViewModel {
    private let modelContext: ModelContext
    var selectedTaskID: UUID?
    var selectedArtifactPath: String?
    var replyText: String = ""
    var aiTasks: [ProjectTask] = []
    var messages: [TaskMessage] = []
    var unreadCounts: [UUID: Int] = [:]

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        refresh()
    }

    func refresh() {
        // Fetch all tasks with owner == .ai
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.ownerRaw == "ai" },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        aiTasks = (try? modelContext.fetch(descriptor)) ?? []
    }

    func loadMessages(for taskID: UUID) {
        selectedTaskID = taskID
        let descriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        messages = (try? modelContext.fetch(descriptor)) ?? []

        // Mark as read
        for msg in messages where !msg.isRead {
            msg.isRead = true
        }
        try? modelContext.save()
    }

    func sendReply() {
        guard let taskID = selectedTaskID, !replyText.isEmpty else { return }
        let msg = TaskMessage(taskID: taskID, content: replyText, sender: .human, messageType: .text)
        modelContext.insert(msg)

        // Resolve any pending questions
        for m in messages where m.awaitingReply {
            m.awaitingReply = false
        }

        try? modelContext.save()
        replyText = ""
        loadMessages(for: taskID)
    }
}
```

**Step 2: Create View**

`Gus/Views/MainWindow/AgentChatView.swift` — 3-pane layout using `HSplitView`:

```swift
import SwiftUI
import SwiftData

struct AgentChatView: View {
    @State private var viewModel: AgentChatViewModel

    init(modelContext: ModelContext) {
        _viewModel = State(initialValue: AgentChatViewModel(modelContext: modelContext))
    }

    var body: some View {
        HSplitView {
            // Left: Task list
            taskListSidebar
                .frame(minWidth: 200, maxWidth: 250)

            // Center: Chat thread
            chatThread
                .frame(minWidth: 350)

            // Right: File preview
            FilePreviewView(filePath: viewModel.selectedArtifactPath)
                .frame(minWidth: 200, maxWidth: 300)
        }
    }

    // ... (taskListSidebar, chatThread, inputBar subviews)
}
```

**Step 3: Add "Agent" tab to MainWindowView**

In `Gus/Views/MainWindow/MainWindowView.swift`, add after the WorkGraph tab:

```swift
AgentChatView(modelContext: modelContext)
    .tabItem { Label("Agent", systemImage: "sparkle") }
```

**Step 4: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

**Step 5: Commit**

```bash
git add Gus/Views/MainWindow/AgentChatView.swift Gus/ViewModels/AgentChatViewModel.swift Gus/Views/MainWindow/MainWindowView.swift
git commit -m "feat: add AgentChatView with 3-pane layout and Agent tab in main window"
```

---

## Batch 5: Pipeline Implementation (investigate, decompose, execute, deliver)

### Task 12: Implement AgentPipeline.investigate()

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

**Context:** The investigate phase reads the task, calls LLM for a summary, and posts questions if needed. Uses `APIProviderExecutor.execute()` for the LLM call. The prompt asks the AI to return JSON with `summary` (string) and `questions` (array of strings).

**Implementation:** Replace the `investigate()` stub with:
1. Fetch the ProjectTask by taskID
2. Set task.progress = .investigating
3. Build prompt: "You are Gus. Here is a task: [title]. Project: [name]. Write a JSON response with 'summary' (your understanding as bullet points) and 'questions' (array of clarifying questions, empty if none needed)."
4. Call the cheapest available API provider (Gemini Flash preferred for investigation)
5. Parse JSON response
6. Post `summary` message to chat
7. If questions → post `question` messages with `awaitingReply = true`
8. If questions → set phase to `.awaitingHuman`, wait for reply via polling loop
9. When reply received → feed back to LLM for follow-up or proceed

**Commit:** `feat: implement AgentPipeline.investigate() with LLM summary and question flow`

---

### Task 13: Implement AgentPipeline.decompose()

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

**Implementation:** Replace the `decompose()` stub with:
1. Build prompt: "Break this task into executable steps. Return JSON array: [{title, instruction, resourceWeight, estimatedMinutes, executionType, preferredProvider}]"
2. Call LLM
3. Parse response → create AgentStep records
4. Post `status` message: "Here's my plan: [numbered steps]. Starting now."
5. Set task.progress = .inProgress

**Commit:** `feat: implement AgentPipeline.decompose() with LLM step generation`

---

### Task 14: Implement AgentPipeline.executeSteps() with retry and error recovery

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

**Implementation:** Replace the `executeSteps()` stub with:
1. Fetch all AgentSteps for this task, sorted by stepNumber
2. For each step (respecting isPaused between steps):
   - Check resource weight vs time-of-day
   - Execute via appropriate path (APIProviderExecutor for API, WorkbenchManager for CLI/shell)
   - On success: mark step completed, post `status` message, record token usage
   - On failure: classify error, retry up to 3 times with backoff
   - After 3 failures: post `question` to human, pause pipeline
3. Check cost guards between steps
4. Check circuit breakers before LLM calls

**Commit:** `feat: implement AgentPipeline.executeSteps() with retry, error classification, and cost guards`

---

### Task 15: Implement AgentPipeline.deliver()

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

**Implementation:**
1. Collect all artifacts from completed steps
2. Build completion summary
3. Post `summary` message with artifact links
4. Set task.progress = .awaitingReview
5. Notify via QuestionRouter (app notification: "Task X is ready for review")

**Commit:** `feat: implement AgentPipeline.deliver() with completion summary and notification`

---

## Batch 6: Wire it all together + Secrets UI

### Task 16: Wire AgentPipeline into AgentScheduler

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`
- Modify: `Gus/ViewModels/MenuBarViewModel.swift`

**Implementation:**
1. Add `questionRouter` property to AgentScheduler
2. Add `activePipelines: [UUID: AgentPipeline]` dictionary
3. Implement `startAgentPipeline(for task:)` method that creates and runs an AgentPipeline
4. Add pipeline cleanup when tasks complete
5. Wire QuestionRouter.checkEscalations() into the 60-second tick
6. Update MenuBarViewModel to create QuestionRouter and pass to AgentScheduler

**Commit:** `feat: wire AgentPipeline into AgentScheduler with pipeline lifecycle management`

---

### Task 17: Create SecretsSettingsPane

**Files:**
- Create: `Gus/Views/Settings/SecretsSettingsPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift` (add Secrets tab)

**Context:** See `Gus/Views/Settings/AIProvidersSettingsPane.swift` for the existing Settings pane pattern. Uses `SecureField` for secret values. See `Gus/Views/Settings/SettingsView.swift` for how tabs are structured.

**Implementation:**
- List all SecretEntry records, grouped by project (system defaults first)
- Add/edit/delete secrets
- Masked values with reveal toggle
- Per-project override section in Project Settings

**Commit:** `feat: add SecretsSettingsPane with system and project-scoped secret management`

---

### Task 18: Add "Open Chat" button to ProjectTasksView + menu bar badge

**Files:**
- Modify: `Gus/Views/MainWindow/ProjectTasksView.swift`
- Modify: `Gus/Views/MenuBar/MenuBarView.swift`

**Implementation:**
1. In ProjectTasksView: add "Open Chat" button on rows where `task.owner == .ai`
2. Opens the main window with Agent tab focused + that task selected
3. In MenuBarView: add badge count for tasks with unread `awaitingReply` messages

**Commit:** `feat: add Open Chat button on AI tasks and menu bar badge for pending questions`

---

### Task 19: Crash recovery on app launch

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`
- Modify: `Gus/GusApp.swift`

**Implementation:**
1. On app launch (in AgentScheduler init or a recovery method):
   - Fetch all AgentSteps with `statusRaw == "running"` → mark as `failed`
   - Fetch all tasks with `progressRaw == "in_progress"` or `"investigating"` that have incomplete steps → resume pipeline from last completed step
   - Post `status` message: "I was interrupted. Resuming from step N."
2. Call recovery from GusApp.init after creating the scheduler

**Commit:** `feat: add crash recovery — resume interrupted pipelines on app launch`

---

## Batch 7: Final integration + comprehensive tests

### Task 20: Integration tests

**Files:**
- Create: `GusTests/AgentIntegrationTests.swift`

**Tests:**
1. Create a ProjectTask with owner=AI → verify AgentScheduler picks it up
2. Verify TaskMessage records are created during investigation
3. Verify AgentStep records are created during decomposition
4. Verify cost guard pauses pipeline when budget exceeded
5. Verify circuit breaker disables provider after repeated failures
6. Verify crash recovery resumes from correct step
7. Verify QuestionRouter escalation timing

**Commit:** `test: add integration tests for autonomous agent system`

---

### Task 21: Full build + test verification

**Step 1:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus build`
**Step 2:** `xcodebuild -project Gus.xcodeproj -scheme GusTests test`
**Step 3:** Verify all 309+ existing tests still pass + new tests pass

**Commit (if any fixes needed):** `fix: resolve integration issues from full test run`

---

## Files Summary

| # | File | Action | Batch |
|---|------|--------|-------|
| 1 | `Gus/Models/Enums.swift` | Modify (add 4 enums) | 1 |
| 2 | `Gus/Models/AgentStep.swift` | Create | 1 |
| 3 | `Gus/Models/TaskMessage.swift` | Create | 1 |
| 4 | `Gus/Models/SecretEntry.swift` | Create | 1 |
| 5 | `Gus/Services/SecretsStore.swift` | Create | 1 |
| 6 | `Gus/Services/TaskScorer.swift` | Create | 2 |
| 7 | `Gus/Services/AgentScheduler.swift` | Rename + modify | 2 |
| 8 | `Gus/Services/QuestionRouter.swift` | Create | 3 |
| 9 | `Gus/Services/AgentPipeline.swift` | Create | 3-5 |
| 10 | `Gus/Views/Components/ChatMessageView.swift` | Create | 4 |
| 11 | `Gus/Views/Components/FilePreviewView.swift` | Create | 4 |
| 12 | `Gus/Views/MainWindow/AgentChatView.swift` | Create | 4 |
| 13 | `Gus/ViewModels/AgentChatViewModel.swift` | Create | 4 |
| 14 | `Gus/Views/Settings/SecretsSettingsPane.swift` | Create | 6 |
| 15 | `Gus/GusApp.swift` | Modify (schema, init) | 1, 6 |
| 16 | `Gus/Views/MainWindow/MainWindowView.swift` | Modify (Agent tab) | 4 |
| 17 | `Gus/Views/MainWindow/ProjectTasksView.swift` | Modify (Open Chat) | 6 |
| 18 | `Gus/Views/MenuBar/MenuBarView.swift` | Modify (badge) | 6 |
| 19 | `Gus/ViewModels/MenuBarViewModel.swift` | Modify (wiring) | 2, 6 |
| 20 | `GusTests/EnumsTests.swift` | Modify | 1 |
| 21 | `GusTests/ModelsTests.swift` | Modify | 1 |
| 22 | `GusTests/SecretsStoreTests.swift` | Create | 1 |
| 23 | `GusTests/TaskScorerTests.swift` | Create | 2 |
| 24 | `GusTests/AgentSchedulerTests.swift` | Rename + modify | 2 |
| 25 | `GusTests/QuestionRouterTests.swift` | Create | 3 |
| 26 | `GusTests/AgentPipelineTests.swift` | Create | 3 |
| 27 | `GusTests/AgentIntegrationTests.swift` | Create | 7 |
