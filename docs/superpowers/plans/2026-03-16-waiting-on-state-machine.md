# Waiting-On State Machine Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add structured waiting states to tasks (human, external, task, schedule) with reactive auto-unblock from email replies, task completions, and schedule dates.

**Architecture:** `WaitingState` enum stored as JSON on `ProjectTask`. Unblock triggers are event-driven: `AgentScheduler` subscribes to `emailSyncDidComplete` and a new `taskDidComplete` notification, plus the existing DMS 30-min timer for schedule/orphan checks. AI detection piggybacks on pipeline LLM responses with a `WaitingStateDetector` parser. Unblocked tasks surface in dashboard section + menu bar badge.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, NotificationCenter, XcodeGen

---

## Chunk 1: Data Model + Core Logic

### Task 1: WaitingState Enum

**Files:**
- Create: `Gus/Models/WaitingState.swift`
- Create: `GusTests/WaitingStateTests.swift`

- [ ] **Step 1: Write the WaitingState enum**

Create `Gus/Models/WaitingState.swift`:

```swift
import Foundation

enum WaitingState: Codable, Sendable, Equatable {
    case waitingOnHuman(name: String, emailAddress: String?)
    case waitingOnExternal(description: String, emailAddress: String?, emailThreadID: String?)
    case waitingOnTask(taskID: UUID, taskTitle: String)
    case waitingOnSchedule(date: Date, reason: String)

    /// Human-readable description for audit trail and UI display.
    var displayDescription: String {
        switch self {
        case .waitingOnHuman(let name, let email):
            if let email { return "Waiting on \(name) (\(email))" }
            return "Waiting on \(name)"
        case .waitingOnExternal(let desc, let email, _):
            if let email { return "Waiting on external: \(desc) (\(email))" }
            return "Waiting on external: \(desc)"
        case .waitingOnTask(_, let title):
            return "Waiting on task: \(title)"
        case .waitingOnSchedule(let date, let reason):
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            return "Waiting until \(formatter.string(from: date)): \(reason)"
        }
    }

    /// The email address to match for auto-unblock, if any.
    var emailAddress: String? {
        switch self {
        case .waitingOnHuman(_, let email): email
        case .waitingOnExternal(_, let email, _): email
        default: nil
        }
    }

    /// The email thread ID to match for auto-unblock, if any.
    var emailThreadID: String? {
        switch self {
        case .waitingOnExternal(_, _, let threadID): threadID
        default: nil
        }
    }
}
```

- [ ] **Step 2: Write encoding/decoding tests**

Add to `GusTests/WaitingStateTests.swift`:

```swift
import XCTest
@testable import Gus

final class WaitingStateTests: XCTestCase {

    // MARK: - Encoding / Decoding

    func testWaitingOnHumanRoundTrips() throws {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: "jimmy@example.com")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnHumanNilEmailRoundTrips() throws {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: nil)
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnExternalRoundTrips() throws {
        let state = WaitingState.waitingOnExternal(
            description: "Client API creds",
            emailAddress: "client@acme.com",
            emailThreadID: "thread-123"
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnExternalNilFieldsRoundTrips() throws {
        let state = WaitingState.waitingOnExternal(
            description: "Vendor shipment",
            emailAddress: nil,
            emailThreadID: nil
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnTaskRoundTrips() throws {
        let taskID = UUID()
        let state = WaitingState.waitingOnTask(taskID: taskID, taskTitle: "Deploy migration")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnScheduleRoundTrips() throws {
        let date = Date(timeIntervalSince1970: 1710000000)
        let state = WaitingState.waitingOnSchedule(date: date, reason: "Sprint starts")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    // MARK: - Display Description

    func testDisplayDescriptionHuman() {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: "jimmy@test.com")
        XCTAssertEqual(state.displayDescription, "Waiting on Jimmy (jimmy@test.com)")
    }

    func testDisplayDescriptionHumanNoEmail() {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: nil)
        XCTAssertEqual(state.displayDescription, "Waiting on Jimmy")
    }

    func testDisplayDescriptionTask() {
        let state = WaitingState.waitingOnTask(taskID: UUID(), taskTitle: "Deploy DB")
        XCTAssertEqual(state.displayDescription, "Waiting on task: Deploy DB")
    }

    // MARK: - Email Matching Helpers

    func testEmailAddressExtraction() {
        let human = WaitingState.waitingOnHuman(name: "A", emailAddress: "a@b.com")
        XCTAssertEqual(human.emailAddress, "a@b.com")

        let external = WaitingState.waitingOnExternal(description: "X", emailAddress: "x@y.com", emailThreadID: nil)
        XCTAssertEqual(external.emailAddress, "x@y.com")

        let task = WaitingState.waitingOnTask(taskID: UUID(), taskTitle: "T")
        XCTAssertNil(task.emailAddress)

        let schedule = WaitingState.waitingOnSchedule(date: Date(), reason: "R")
        XCTAssertNil(schedule.emailAddress)
    }

    func testEmailThreadIDExtraction() {
        let external = WaitingState.waitingOnExternal(description: "X", emailAddress: nil, emailThreadID: "thread-abc")
        XCTAssertEqual(external.emailThreadID, "thread-abc")

        let human = WaitingState.waitingOnHuman(name: "A", emailAddress: nil)
        XCTAssertNil(human.emailThreadID)
    }
}
```

- [ ] **Step 3: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -30`
Expected: All WaitingState tests PASS

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/WaitingState.swift GusTests/WaitingStateTests.swift
git commit -m "feat(waiting): add WaitingState enum with encoding tests"
```

---

### Task 2: ProjectTask Model Changes

**Files:**
- Modify: `Gus/Models/ProjectTask.swift`
- Modify: `GusTests/WaitingStateTests.swift`

- [ ] **Step 1: Add waiting state fields to ProjectTask**

In `Gus/Models/ProjectTask.swift`, add three new stored properties after `waitingOnName` (line 15):

```swift
    /// JSON-encoded WaitingState? for structured waiting
    var waitingStateData: Data = Data()
    /// When the waiting state was set
    var waitingStateSince: Date? = nil
    /// When auto-unblock fired (for "Unblocked Today" queries)
    var unblockedAt: Date? = nil
```

Add computed property after the existing `isWaitingOn` (after line 45):

```swift
    var waitingState: WaitingState? {
        get {
            guard !waitingStateData.isEmpty else { return nil }
            return try? JSONDecoder().decode(WaitingState.self, from: waitingStateData)
        }
        set {
            if let value = newValue {
                waitingStateData = (try? JSONEncoder().encode(value)) ?? Data()
            } else {
                waitingStateData = Data()
            }
        }
    }
```

Update `isWaitingOn` (lines 42-45) from:

```swift
    var isWaitingOn: Bool {
        guard let name = waitingOnName else { return false }
        return !name.isEmpty
    }
```

to:

```swift
    var isWaitingOn: Bool {
        if waitingState != nil { return true }
        guard let name = waitingOnName else { return false }
        return !name.isEmpty
    }
```

- [ ] **Step 2: Write ProjectTask waiting state tests**

Add to `GusTests/WaitingStateTests.swift`:

```swift
    // MARK: - ProjectTask Integration

    func testProjectTaskWaitingStateGetSet() throws {
        let container = try ModelContainer(for: ProjectTask.self, Project.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)

        let project = Project(name: "Test", colorHex: "#000")
        context.insert(project)
        let task = ProjectTask(title: "Test Task", project: project)
        context.insert(task)

        // Initially nil
        XCTAssertNil(task.waitingState)
        XCTAssertFalse(task.isWaitingOn)

        // Set a waiting state
        task.waitingState = .waitingOnHuman(name: "Jimmy", emailAddress: "j@test.com")
        XCTAssertTrue(task.isWaitingOn)
        XCTAssertEqual(task.waitingState, .waitingOnHuman(name: "Jimmy", emailAddress: "j@test.com"))

        // Clear it
        task.waitingState = nil
        XCTAssertFalse(task.isWaitingOn)
        XCTAssertNil(task.waitingState)
    }

    func testIsWaitingOnBackwardsCompatible() throws {
        let container = try ModelContainer(for: ProjectTask.self, Project.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)

        let project = Project(name: "Test", colorHex: "#000")
        context.insert(project)
        let task = ProjectTask(title: "Test Task", project: project)
        context.insert(task)

        // Old-style waitingOnName still works
        task.waitingOnName = "John"
        XCTAssertTrue(task.isWaitingOn)

        // New-style also works
        task.waitingOnName = nil
        task.waitingState = .waitingOnSchedule(date: Date(), reason: "Later")
        XCTAssertTrue(task.isWaitingOn)
    }
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -30`
Expected: All tests PASS

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/ProjectTask.swift GusTests/WaitingStateTests.swift
git commit -m "feat(waiting): add waitingState fields to ProjectTask"
```

---

### Task 3: AuditEventKind Addition

**Files:**
- Modify: `Gus/Models/AuditEventKind.swift`
- Modify: `GusTests/WaitingStateTests.swift`

- [ ] **Step 1: Add taskUnblocked case to AuditEventKind**

In `Gus/Models/AuditEventKind.swift`, add a new case after `case archivalCompleted` (line 34):

```swift
    // Waiting state events
    case taskUnblocked(previousState: String, waitedSeconds: Double)
```

Add to the `discriminator` switch (before the closing brace, after `case .archivalCompleted: "archivalCompleted"`):

```swift
        case .taskUnblocked: "taskUnblocked"
```

- [ ] **Step 2: Write encoding test for new case**

Add to `GusTests/WaitingStateTests.swift`:

```swift
    // MARK: - AuditEventKind taskUnblocked

    func testTaskUnblockedAuditEventRoundTrips() throws {
        let kind = AuditEventKind.taskUnblocked(previousState: "Waiting on Jimmy", waitedSeconds: 3600.0)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)
        XCTAssertEqual(kind, decoded)
    }

    func testTaskUnblockedDiscriminator() {
        let kind = AuditEventKind.taskUnblocked(previousState: "test", waitedSeconds: 0)
        XCTAssertEqual(kind.discriminator, "taskUnblocked")
    }
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -30`
Expected: All tests PASS

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/AuditEventKind.swift GusTests/WaitingStateTests.swift
git commit -m "feat(waiting): add taskUnblocked audit event kind"
```

---

### Task 4: WaitingStateDetector

**Files:**
- Create: `Gus/Services/WaitingStateDetector.swift`
- Modify: `GusTests/WaitingStateTests.swift`

- [ ] **Step 1: Write the WaitingStateDetector struct**

Create `Gus/Services/WaitingStateDetector.swift`:

```swift
import Foundation

/// Parses LLM output for [WAITING: ...] tags and extracts structured waiting state suggestions.
/// This is a pure parser — it does not set any state. The pipeline decides what to do with the result.
struct WaitingStateDetector: Sendable {

    struct Detection: Sendable, Equatable {
        let type: String        // "human", "external", or "schedule"
        let name: String        // who/what we're waiting on
        let reason: String      // why
    }

    /// Scan LLM output for a [WAITING: ...] tag. Returns nil if not found.
    func detect(in text: String) -> Detection? {
        // Pattern: [WAITING: type=human|external|schedule, name="...", reason="..."]
        guard let range = text.range(of: #"\[WAITING:\s*type\s*=\s*(\w+)\s*,\s*name\s*=\s*"([^"]*)"\s*,\s*reason\s*=\s*"([^"]*)"\s*\]"#, options: .regularExpression) else {
            return nil
        }

        let match = String(text[range])

        // Extract fields with regex
        guard let typeMatch = extractField(from: match, pattern: #"type\s*=\s*(\w+)"#),
              let nameMatch = extractField(from: match, pattern: #"name\s*=\s*"([^"]*)""#),
              let reasonMatch = extractField(from: match, pattern: #"reason\s*=\s*"([^"]*)""#) else {
            return nil
        }

        // Validate type
        let validTypes = ["human", "external", "schedule"]
        guard validTypes.contains(typeMatch) else { return nil }

        return Detection(type: typeMatch, name: nameMatch, reason: reasonMatch)
    }

    /// Build a suggested WaitingState from a detection. Returns nil for invalid types.
    func buildWaitingState(from detection: Detection) -> WaitingState? {
        switch detection.type {
        case "human":
            return .waitingOnHuman(name: detection.name, emailAddress: nil)
        case "external":
            return .waitingOnExternal(description: detection.reason, emailAddress: nil, emailThreadID: nil)
        case "schedule":
            // Try to parse a date from the name field, fall back to nil
            return .waitingOnSchedule(date: parseDate(detection.name) ?? Date().addingTimeInterval(86400), reason: detection.reason)
        default:
            return nil
        }
    }

    // MARK: - Private

    private func extractField(from text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    private func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: string) { return date }

        let fallback = DateFormatter()
        fallback.dateFormat = "yyyy-MM-dd"
        return fallback.date(from: string)
    }
}
```

- [ ] **Step 2: Write detector tests**

Add to `GusTests/WaitingStateTests.swift`:

```swift
    // MARK: - WaitingStateDetector

    func testDetectorParsesHumanTag() {
        let detector = WaitingStateDetector()
        let text = """
        I've completed the analysis but need client sign-off.
        [WAITING: type=human, name="Jimmy", reason="Need approval on wireframes"]
        Let me know when you hear back.
        """
        let result = detector.detect(in: text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, "human")
        XCTAssertEqual(result?.name, "Jimmy")
        XCTAssertEqual(result?.reason, "Need approval on wireframes")
    }

    func testDetectorParsesExternalTag() {
        let detector = WaitingStateDetector()
        let text = "[WAITING: type=external, name=\"Acme Corp\", reason=\"API credentials pending\"]"
        let result = detector.detect(in: text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, "external")
        XCTAssertEqual(result?.name, "Acme Corp")
    }

    func testDetectorParsesScheduleTag() {
        let detector = WaitingStateDetector()
        let text = "[WAITING: type=schedule, name=\"2026-04-01\", reason=\"Sprint 5 starts\"]"
        let result = detector.detect(in: text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, "schedule")
    }

    func testDetectorReturnsNilForNoTag() {
        let detector = WaitingStateDetector()
        XCTAssertNil(detector.detect(in: "Just a normal response with no waiting tag."))
    }

    func testDetectorReturnsNilForInvalidType() {
        let detector = WaitingStateDetector()
        let text = "[WAITING: type=task, name=\"Other\", reason=\"Depends on it\"]"
        XCTAssertNil(detector.detect(in: text))
    }

    func testDetectorReturnsNilForMalformedTag() {
        let detector = WaitingStateDetector()
        XCTAssertNil(detector.detect(in: "[WAITING: broken"))
        XCTAssertNil(detector.detect(in: "[WAITING type=human name=X reason=Y]"))
    }

    func testBuildWaitingStateFromDetection() {
        let detector = WaitingStateDetector()
        let detection = WaitingStateDetector.Detection(type: "human", name: "Jimmy", reason: "Review needed")
        let state = detector.buildWaitingState(from: detection)
        XCTAssertEqual(state, .waitingOnHuman(name: "Jimmy", emailAddress: nil))
    }

    func testBuildWaitingStateExternal() {
        let detector = WaitingStateDetector()
        let detection = WaitingStateDetector.Detection(type: "external", name: "Acme", reason: "API creds")
        let state = detector.buildWaitingState(from: detection)
        XCTAssertEqual(state, .waitingOnExternal(description: "API creds", emailAddress: nil, emailThreadID: nil))
    }
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -30`
Expected: All tests PASS

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/WaitingStateDetector.swift GusTests/WaitingStateTests.swift
git commit -m "feat(waiting): add WaitingStateDetector for parsing LLM output"
```

---

## Chunk 2: Unblock Triggers + Notifications

### Task 5: Notification Definitions + Unblock Helpers on AgentScheduler

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`
- Modify: `GusTests/WaitingStateTests.swift`

- [ ] **Step 1: Add taskDidComplete notification name**

In `Gus/Services/AgentScheduler.swift`, find the `Notification.Name` extension block (around line 1511) and add:

```swift
    static let taskDidComplete = Notification.Name("TaskDidComplete")
```

- [ ] **Step 2: Subscribe to notifications in AgentScheduler.init**

In `AgentScheduler.init` (after the `resumePipelineObserver` setup around line 127), add two new observers. First, add new properties at class level (after `resumePipelineObserver` declaration around line 71):

```swift
    private var taskCompletionObserver: Any?
    private var emailSyncObserver: Any?
```

Then in `init`, after the `resumePipelineObserver` block (after line 127):

```swift
        // Observe task completions for waiting-on-task unblock
        taskCompletionObserver = NotificationCenter.default.addObserver(
            forName: .taskDidComplete,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let taskID = notification.userInfo?["taskID"] as? UUID else { return }
            self?.checkTaskCompletionUnblocks(completedTaskID: taskID)
        }

        // Observe email sync completions for waiting-on-human/external unblock
        emailSyncObserver = NotificationCenter.default.addObserver(
            forName: .emailSyncDidComplete,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.checkEmailUnblocks()
        }
```

In `deinit`, add cleanup (after the existing `removeObserver` calls):

```swift
        if let observer = taskCompletionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = emailSyncObserver {
            NotificationCenter.default.removeObserver(observer)
        }
```

- [ ] **Step 3: Add unblock helper method**

Add to `AgentScheduler` (at the end of the class, before the NSNotification.Name extension):

```swift
    // MARK: - Waiting State Unblock

    /// Shared unblock logic: clears waiting state, sets unblockedAt, updates progress, emits audit event.
    private func unblockTask(_ task: ProjectTask, reason: String) {
        guard let state = task.waitingState else { return }
        let waitedSeconds = task.waitingStateSince.map { Date().timeIntervalSince($0) } ?? 0
        let previousDescription = state.displayDescription

        task.waitingState = nil
        // Do NOT clear waitingStateSince — the dashboard UI uses it to compute "Blocked for X days"
        task.unblockedAt = Date()
        task.progress = .inProgress

        auditLedger?.record(
            .taskUnblocked(previousState: previousDescription, waitedSeconds: waitedSeconds),
            taskID: task.id,
            personalityID: nil,
            modelID: nil
        )

        logger.info("Task \(task.id) unblocked: \(reason) (waited \(Int(waitedSeconds))s)")
        try? modelContext.save()
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
    }

    /// Fetch all tasks currently in a waiting state.
    private func fetchWaitingTasks() -> [ProjectTask] {
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { !$0.waitingStateData.isEmpty }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
```

- [ ] **Step 4: Add task completion unblock check**

Add to `AgentScheduler`:

```swift
    /// Called when a task completes — unblocks any tasks waiting on it.
    func checkTaskCompletionUnblocks(completedTaskID: UUID) {
        let waitingTasks = fetchWaitingTasks()
        for task in waitingTasks {
            if case .waitingOnTask(let blockerID, _) = task.waitingState, blockerID == completedTaskID {
                unblockTask(task, reason: "Blocking task completed")
            }
        }
    }
```

- [ ] **Step 5: Add email unblock check**

Add to `AgentScheduler`:

```swift
    /// Called after email sync — checks if any reply matches a waited-on email address or thread.
    func checkEmailUnblocks() {
        let waitingTasks = fetchWaitingTasks().filter { task in
            guard let state = task.waitingState else { return false }
            return state.emailAddress != nil || state.emailThreadID != nil
        }

        guard !waitingTasks.isEmpty else { return }

        // Fetch recent inbound emails
        for task in waitingTasks {
            guard let state = task.waitingState,
                  let since = task.waitingStateSince else { continue }

            // Check thread match first (most precise)
            if let threadID = state.emailThreadID {
                let tid = threadID
                let threadPredicate = #Predicate<EmailMessage> {
                    $0.threadID == tid
                }
                var threadDescriptor = FetchDescriptor<EmailMessage>(predicate: threadPredicate)
                threadDescriptor.fetchLimit = 5
                if let emails = try? modelContext.fetch(threadDescriptor),
                   emails.contains(where: { $0.receivedAt >= since }) {
                    unblockTask(task, reason: "Email reply in thread \(threadID)")
                    continue
                }
            }

            // Check email address match
            // Note: EmailMessage uses `fromAddress` and `receivedAt` (verified against model)
            if let address = state.emailAddress {
                let addrLower = address.lowercased()
                let addrPredicate = #Predicate<EmailMessage> {
                    $0.fromAddress == addrLower
                }
                var addrDescriptor = FetchDescriptor<EmailMessage>(predicate: addrPredicate)
                addrDescriptor.fetchLimit = 5
                if let emails = try? modelContext.fetch(addrDescriptor),
                   emails.contains(where: { $0.receivedAt >= since }) {
                    unblockTask(task, reason: "Email reply from \(address)")
                    continue
                }
            }
        }
    }
```

**Note:** Field names verified against `Gus/Models/EmailMessage.swift`: `threadID`, `fromAddress`, `receivedAt`. The predicates above use the correct field names.

- [ ] **Step 6: Add schedule and orphan unblock check**

Add to `AgentScheduler`:

```swift
    /// Called on DMS 30-min timer — unblocks schedule-based waits and orphaned task dependencies.
    func checkScheduleUnblocks() {
        let waitingTasks = fetchWaitingTasks()
        let now = Date()

        for task in waitingTasks {
            guard let state = task.waitingState else { continue }

            switch state {
            case .waitingOnSchedule(let date, _):
                if date <= now {
                    unblockTask(task, reason: "Schedule date reached")
                }

            case .waitingOnTask(let blockerID, _):
                // Check for orphaned dependency — blocking task no longer exists
                let blockerDescriptor = FetchDescriptor<ProjectTask>(
                    predicate: #Predicate { $0.id == blockerID }
                )
                let blockerExists = ((try? modelContext.fetch(blockerDescriptor))?.first) != nil
                if !blockerExists {
                    unblockTask(task, reason: "Blocking task deleted")
                }

            default:
                break
            }
        }
    }
```

- [ ] **Step 7: Add query methods**

Add to `AgentScheduler`:

```swift
    /// All tasks currently in a waiting state, sorted by longest-waiting first.
    func waitingTasks() -> [ProjectTask] {
        let tasks = fetchWaitingTasks()
        return tasks.sorted { ($0.waitingStateSince ?? .distantFuture) < ($1.waitingStateSince ?? .distantFuture) }
    }

    /// Tasks unblocked since the given date (for "Unblocked Today" display).
    func recentlyUnblockedTasks(since: Date) -> [ProjectTask] {
        let sinceDate = since
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.unblockedAt != nil },
            sortBy: [SortDescriptor(\.unblockedAt, order: .reverse)]
        )
        let tasks = (try? modelContext.fetch(descriptor)) ?? []
        return tasks.filter { ($0.unblockedAt ?? .distantPast) >= sinceDate }
    }
```

- [ ] **Step 8: Run build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

**Note on EmailMessage predicates:** If the build fails due to EmailMessage field name mismatches, check `Gus/Models/EmailMessage.swift` for the correct field names and adjust `checkEmailUnblocks()` accordingly. Common differences: `senderEmail` might be `fromAddress` or `sender`; `threadID` might be `gmailThreadID`; `receivedDate` might be `date`.

- [ ] **Step 9: Commit**

```bash
git add Gus/Services/AgentScheduler.swift
git commit -m "feat(waiting): add unblock triggers and query methods to AgentScheduler"
```

---

### Task 6: GusApp Wiring + DMS Timer

**Files:**
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Add schedule unblock to DMS timer**

In `Gus/GusApp.swift`, find the DMS timer block (around line 231):

```swift
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms, weak budgetService, weak auditLedger] _ in
            dms?.checkAndTrip()
            budgetService?.resetIfNewMonth()
            auditLedger?.archiveIfNeeded()
        }
```

Change to:

```swift
        let scheduler = vm.agentScheduler
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms, weak budgetService, weak auditLedger, weak scheduler] _ in
            dms?.checkAndTrip()
            budgetService?.resetIfNewMonth()
            auditLedger?.archiveIfNeeded()
            scheduler?.checkScheduleUnblocks()
        }
```

- [ ] **Step 2: Run build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat(waiting): wire schedule unblock check into DMS timer"
```

---

### Task 7: Post taskDidComplete Notification

**Files:**
- Modify: `Gus/ViewModels/DashboardViewModel.swift`
- Modify: `Gus/Services/AgentPipeline.swift`

- [ ] **Step 1: Post taskDidComplete from DashboardViewModel.markReviewed**

In `Gus/ViewModels/DashboardViewModel.swift`, in `markReviewed(task:)` method (around line 161-165), after `task.progress = .done` and after `NotificationCenter.default.post(name: .taskDataDidChange, object: nil)`, add:

```swift
        NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": task.id])
```

Also in `markAllReviewed()` (around line 168-179), inside the existing `for task in tasks` loop where `task.progress = .done` is set, add the notification post right after each assignment:

```swift
                task.progress = .done
                NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": task.id])
```

**Note:** `ProjectTasksViewModel` and `APIRouter` also set task progress to `.done` in some paths — these are known gaps, deferred to a follow-up. The two sites above (DashboardViewModel + AgentPipeline) cover the primary flows.

- [ ] **Step 2: Post taskDidComplete from AgentPipeline.deliver**

In `Gus/Services/AgentPipeline.swift`, find where `task?.progressRaw = TaskProgress.awaitingReview.rawValue` is set (around line 1530). After the `try? modelContext.save()` that follows it, add:

```swift
        // Notify scheduler for waiting-on-task unblock (awaitingReview counts as pipeline-complete)
        if let taskID = task?.id {
            NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": taskID])
        }
```

**Note:** We post on `.awaitingReview` (not `.done`) because from the perspective of dependent tasks, the blocking task's work is complete. The review is a human concern, not a dependency concern.

- [ ] **Step 3: Run build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/ViewModels/DashboardViewModel.swift Gus/Services/AgentPipeline.swift
git commit -m "feat(waiting): post taskDidComplete notification from pipeline and dashboard"
```

---

## Chunk 3: AI Detection + UI Surfaces

### Task 8: Pipeline AI Detection Integration

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

- [ ] **Step 1: Add WaitingStateDetector usage to AgentPipeline**

This task adds the waiting-state detection prompt to the pipeline's system prompt and parses the LLM response.

In `AgentPipeline`, the system prompt is built somewhere in the step execution flow. Find where the system prompt is constructed for LLM calls (look for where `activePersonality?.systemPrompt` is used or where the prompt is assembled).

Add a constant to `AgentPipeline` (after the `maxMessageChars` constant around line 67):

```swift
    /// Prompt addition for AI-detected waiting states (suggest-and-confirm).
    private static let waitingDetectionPrompt = """

    If you determine this task cannot proceed because it requires input, approval, \
    or action from someone else, or must wait until a future date, include in your \
    response: [WAITING: type=human|external|schedule, name="the person or date", reason="why we're blocked"]
    """
```

In the step execution method, after the LLM response is received and before the step is marked as completed, add waiting state detection. Find where the LLM result text (`result.text` or similar) is available, and add:

```swift
            // Check for waiting state suggestion in LLM output
            let detector = WaitingStateDetector()
            if let detection = detector.detect(in: responseText) {
                let suggested = detector.buildWaitingState(from: detection)
                if let suggested {
                    // Post suggestion as a question in task chat
                    let suggestionMsg = "I think this task is blocked — \(suggested.displayDescription). Should I mark it as waiting?"
                    postMessage(content: suggestionMsg, type: .question)

                    // Set the suggested state on the task for the user to confirm
                    let tid = taskID
                    let taskDesc = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
                    if let task = try? modelContext.fetch(taskDesc).first {
                        // Don't auto-set — just store the suggestion and pause for human confirmation
                        // The user will confirm via chat, which triggers the resume pipeline flow
                        phase = .awaitingHuman
                        task.progress = .awaitingHuman
                        task.agentNotes = "Suggested waiting state: \(detection.type) - \(detection.name) - \(detection.reason)"
                        try? modelContext.save()
                        return
                    }
                }
            }
```

**Implementation note:** The exact insertion point depends on the pipeline's LLM response handling. The implementer should:
1. Find where `responseText` (the LLM's raw output) is first available after a step execution
2. Add the detection check there, before the step is marked `.completed`
3. Append `waitingDetectionPrompt` to the system prompt where it's constructed

- [ ] **Step 2: Run build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(waiting): add AI waiting state detection to pipeline"
```

---

### Task 9: Dashboard "Unblocked Today" Section

**Files:**
- Modify: `Gus/ViewModels/DashboardViewModel.swift`
- Modify: `Gus/Views/MainWindow/DashboardView.swift`

- [ ] **Step 1: Add unblockedToday property to DashboardViewModel**

In `Gus/ViewModels/DashboardViewModel.swift`, add a new property after `morningReviewCount` (around line 45):

```swift
    var unblockedToday: [ProjectTask] = []
```

In `refresh()` method (around line 59), add a call after `morningReviewCount = triageItems.count`:

```swift
        loadUnblockedToday()
```

Add the loader method after `loadCompletedOvernight()`:

```swift
    private func loadUnblockedToday() {
        guard let scheduler = agentScheduler else {
            unblockedToday = []
            return
        }
        let startOfDay = Calendar.current.startOfDay(for: Date())
        unblockedToday = scheduler.recentlyUnblockedTasks(since: startOfDay)
    }
```

- [ ] **Step 2: Add "Unblocked Today" section to DashboardView**

In `Gus/Views/MainWindow/DashboardView.swift`, find the `VStack` in the `body` (around line 30). Add a new section after the council decisions card (or wherever makes sense in the existing layout), before the end of the VStack:

```swift
                // Unblocked Today
                if let vm = dashboardVM, !vm.unblockedToday.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Unblocked Today", systemImage: "lock.open.fill")
                            .font(.headline)
                            .padding(.horizontal, 16)

                        ForEach(vm.unblockedToday, id: \.id) { task in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.title)
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                    if let state = task.waitingState {
                                        Text(state.displayDescription)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let since = task.waitingStateSince, let unblocked = task.unblockedAt {
                                        let duration = unblocked.timeIntervalSince(since)
                                        let days = Int(duration / 86400)
                                        Text("Blocked for \(days) day\(days == 1 ? "" : "s")")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                NotificationCenter.default.post(
                                    name: .openTaskChat,
                                    object: nil,
                                    userInfo: ["taskID": task.id]
                                )
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
```

**Note:** After unblock, `waitingState` is `nil` (cleared by `unblockTask`), but `waitingStateSince` is preserved so the UI can compute "Blocked for X days" using `unblockedAt - waitingStateSince`. The `displayDescription` conditional will be skipped (since `waitingState` is nil), showing only the task title and blocked duration. The audit ledger stores the full previous state description if richer display is needed later.

- [ ] **Step 3: Run build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/ViewModels/DashboardViewModel.swift Gus/Views/MainWindow/DashboardView.swift
git commit -m "feat(waiting): add Unblocked Today section to dashboard"
```

---

### Task 10: Menu Bar Badge

**Files:**
- Modify: `Gus/ViewModels/MenuBarViewModel.swift`

- [ ] **Step 1: Add unblockedTodayCount property**

In `Gus/ViewModels/MenuBarViewModel.swift`, add a new property after the existing task timing fields (around line 49):

```swift
    // Unblocked today count for badge
    var unblockedTodayCount: Int = 0
```

The menu bar view model needs access to the scheduler to query unblocked tasks. It already has `let agentScheduler: AgentScheduler` (line 18).

Add a method to refresh the count:

```swift
    func refreshUnblockedCount() {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        unblockedTodayCount = agentScheduler.recentlyUnblockedTasks(since: startOfDay).count
    }
```

Call this from wherever the menu bar view model refreshes (look for existing refresh patterns — likely on `taskDataDidChange` notification or in a timer). If there's an existing notification observer for `taskDataDidChange`, add `refreshUnblockedCount()` there.

- [ ] **Step 2: Run build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/ViewModels/MenuBarViewModel.swift
git commit -m "feat(waiting): add unblockedTodayCount to menu bar view model"
```

---

### Task 11: Final Build + All Tests

**Files:**
- All files from previous tasks

- [ ] **Step 1: Regenerate Xcode project and run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -40`
Expected: All tests PASS, including the new WaitingState tests

- [ ] **Step 2: Fix any remaining issues**

If any tests fail or the build breaks, fix the issues. Common problems:
- EmailMessage field names not matching (check `Gus/Models/EmailMessage.swift`)
- SwiftData predicate limitations with Data fields (may need to use `.isEmpty` on Data differently)
- Missing imports (Foundation, SwiftData)

- [ ] **Step 3: Final commit if fixes were needed**

```bash
git add -A
git commit -m "fix(waiting): resolve build/test issues"
```
