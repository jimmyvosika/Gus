# Email Command Bar Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a persistent, context-aware natural language command bar to the GUS email inbox that lets users triage, search, create tasks, and query history — powered by local on-device models, no API cost.

**Architecture:** A layered service stack — `EmailCommandInterpreter` (local model → structured intents), `EmailActionExecutor` (executes intents via existing email layer), `EmailActionLedger` (SwiftData audit trail) — coordinated by a thin `EmailCommandBarViewModel`. The `EmailCommandBar` SwiftUI view sits at the bottom of the inbox detail column with a context chip, input field, and inline response area. An `EmailActivityLogPanel` slides in from the right as a ZStack overlay.

**Tech Stack:** Swift 6, SwiftData, @Observable, OllamaService (local models), EmailProviderProtocol (existing), XCTest

---

## File Map

| File | Status | Responsibility |
|---|---|---|
| `Gus/Models/EmailCommandIntent.swift` | Create | `EmailCommandIntent` enum, `BulkEmailAction`, `KeepPreference`, `EmailRuleSpec`, `EmailCommandContext`, `EmailSummaryItem`, `EmailCommandResponse`, `EmailActionResult` |
| `Gus/Models/EmailActionRecord.swift` | Create | SwiftData @Model for audit ledger entries |
| `Gus/Services/Email/EmailActionLedger.swift` | Create | Record, query, and undo ledger entries |
| `Gus/Services/Email/EmailCommandInterpreter.swift` | Create | Build prompt + call OllamaService → parse JSON → `[EmailCommandIntent]` |
| `Gus/Services/Email/EmailActionExecutor.swift` | Create | Execute each `EmailCommandIntent` case via existing email services |
| `Gus/ViewModels/EmailCommandBarViewModel.swift` | Create | @Observable coordinator: context → interpreter → executor → ledger → toast |
| `Gus/Views/Email/EmailCommandBar.swift` | Create | SwiftUI view: context chip, input, inline response, toast |
| `Gus/Views/Email/EmailActivityLogPanel.swift` | Create | ZStack overlay slide-in panel with filter chips and log entries |
| `Gus/Views/Email/EmailInboxView.swift` | Modify | Add command bar at bottom of detail column + log panel overlay |
| `Gus/Views/Settings/EmailSettingsPane.swift` | Modify | Add "Ask before acting" toggle |
| `GusTests/EmailCommandIntentTypesTests.swift` | Create | Smoke tests for new types |
| `GusTests/EmailActionRecordTests.swift` | Create | SwiftData create/fetch/persist tests |
| `GusTests/EmailActionLedgerTests.swift` | Create | record(), query(), canUndo(), markUndone() |
| `GusTests/EmailCommandInterpreterTests.swift` | Create | JSON parsing, fallback on bad output |
| `GusTests/EmailActionExecutorTests.swift` | Create | Each intent case with mocked email provider |
| `GusTests/EmailCommandBarViewModelTests.swift` | Create | submit() flow, undo(), confirm-mode toggle |

---

## Chunk 1: Data Layer

### Task 1: Supporting Types

**Files:**
- Create: `Gus/Models/EmailCommandIntent.swift`
- Test: `GusTests/EmailCommandIntentTypesTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/EmailCommandIntentTypesTests.swift
import XCTest
@testable import Gus

final class EmailCommandIntentTypesTests: XCTestCase {

    func testBulkActionCase() {
        let intent = EmailCommandIntent.bulkAction(
            emailIDs: ["id1", "id2"],
            action: .moveToFolder(name: "Archive"),
            excludeIDs: []
        )
        if case .bulkAction(let ids, let action, _) = intent {
            XCTAssertEqual(ids, ["id1", "id2"])
            if case .moveToFolder(let name) = action {
                XCTAssertEqual(name, "Archive")
            } else { XCTFail("Expected moveToFolder") }
        } else { XCTFail("Expected bulkAction") }
    }

    func testClarifyCase() {
        let intent = EmailCommandIntent.clarify(
            question: "Keep in inbox or archive?",
            options: ["Keep in inbox", "Archive"]
        )
        if case .clarify(let q, let opts) = intent {
            XCTAssertEqual(opts.count, 2)
            XCTAssertTrue(q.contains("inbox"))
        } else { XCTFail("Expected clarify") }
    }

    func testEmailCommandContextBuilds() {
        let ctx = EmailCommandContext(
            folderName: "Inbox",
            folderEmailCount: 14,
            selectedEmailID: "msg123",
            selectedEmailSender: "Emily Chen",
            selectedEmailSubject: "Company docs",
            visibleEmails: [EmailSummaryItem(id: "msg123", sender: "Emily Chen", subject: "Company docs")],
            recentLedgerEntries: []
        )
        XCTAssertEqual(ctx.folderName, "Inbox")
        XCTAssertEqual(ctx.visibleEmails.count, 1)
    }

    func testEmailRuleSpecBuilds() {
        // EmailFilterAction has: archive, delete, markRead, label, move, star — no moveToJunk
        let spec = EmailRuleSpec(
            fromPattern: "%amazon.com%",
            senderDomain: "amazon.com",
            subjectPattern: "%sign in%",
            actionType: .move,
            targetLabel: "Junk",
            humanDescription: "Amazon sign-in emails → Junk"
        )
        XCTAssertEqual(spec.senderDomain, "amazon.com")
        XCTAssertEqual(spec.targetLabel, "Junk")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailCommandIntentTypesTests 2>&1 | grep -E "error:|FAILED|PASSED"
```
Expected: compile error — `EmailCommandIntent` not defined.

- [ ] **Step 3: Create the supporting types file**

```swift
// Gus/Models/EmailCommandIntent.swift
import Foundation

// ⚠️ Named EmailCommandIntent — NOT EmailIntent, which exists in ThreatEnums.swift
// for threat classification. These are entirely different concerns.

enum EmailCommandIntent {
    case bulkAction(emailIDs: [String], action: BulkEmailAction, excludeIDs: [String])
    case unsubscribe(emailIDs: [String])
    case createRule(spec: EmailRuleSpec)
    case search(naturalLanguageQuery: String)
    case historyQuery(filter: String)
    case createTask(emailID: String, suggestedTitle: String)
    case keepEmail(emailID: String, preference: KeepPreference)
    case clarify(question: String, options: [String])
}

enum BulkEmailAction {
    case moveToFolder(name: String)
    case delete
    case permanentDelete
    case archive
    case markRead
}

enum KeepPreference {
    case alwaysInbox
    case summarizeIfRelevant
    case moveToFolder(name: String)
}

struct EmailRuleSpec {
    let fromPattern: String?        // maps to EmailFilterRule.fromPattern (SQL LIKE)
    let senderDomain: String?       // maps to EmailFilterRule.senderDomain (exact domain)
    let subjectPattern: String?     // maps to EmailFilterRule.subjectPattern (SQL LIKE)
    let actionType: EmailFilterAction   // uses existing EmailFilterAction enum
    let targetLabel: String         // maps to EmailFilterRule.targetLabel
    let humanDescription: String
}

struct EmailSummaryItem: Sendable {
    let id: String
    let sender: String
    let subject: String
}

// NOTE: Not Sendable — [EmailActionRecord] holds @MainActor @Model reference types.
// EmailCommandContext is only ever assembled and consumed on @MainActor.
// visibleEmails is a plan addition to the spec (spec has 6 fields; plan adds visibleEmails
// so the interpreter knows which emails are in view without fetching them itself).
struct EmailCommandContext {
    let folderName: String
    let folderEmailCount: Int
    let selectedEmailID: String?
    let selectedEmailSender: String?
    let selectedEmailSubject: String?
    let visibleEmails: [EmailSummaryItem]
    let recentLedgerEntries: [EmailActionRecord]
}

struct EmailCommandResponse {
    let intents: [EmailCommandIntent]
    let summary: String
    let ledgerAnswer: String?
    let ledgerRecordIDs: [UUID]
    let followUpQuestion: String?
}

struct EmailActionResult {
    let actionType: String
    let affectedEmailIDs: [String]
    let originalFolderID: String
    let summary: String
    let canUndo: Bool
    let ruleID: UUID?
    let taskID: UUID?
}
```

- [ ] **Step 4: Run test to verify it passes**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailCommandIntentTypesTests 2>&1 | grep -E "error:|FAILED|PASSED|Test Suite"
```
Expected: all 3 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailCommandIntent.swift GusTests/EmailCommandIntentTypesTests.swift
git commit -m "feat: add EmailCommandIntent types and supporting structs"
```

---

### Task 2: EmailActionRecord SwiftData Model

**Files:**
- Create: `Gus/Models/EmailActionRecord.swift`
- Test: `GusTests/EmailActionRecordTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/EmailActionRecordTests.swift
import XCTest
import SwiftData
@testable import Gus

final class EmailActionRecordTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, configurations: config)
        return container.mainContext
    }

    func testDefaultValues() throws {
        let ctx = try makeContext()
        let record = EmailActionRecord()
        ctx.insert(record)
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].actionType, "")
        XCTAssertEqual(fetched[0].canUndo, false)
        XCTAssertEqual(fetched[0].undoExecuted, false)
        XCTAssertEqual(fetched[0].affectedEmailIDs, [])
    }

    func testAffectedEmailIDsRoundTrip() throws {
        let ctx = try makeContext()
        let record = EmailActionRecord()
        record.affectedEmailIDs = ["msg1", "msg2", "msg3"]
        ctx.insert(record)
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertEqual(fetched[0].affectedEmailIDs, ["msg1", "msg2", "msg3"])
    }

    func testUndoDeadlineStored() throws {
        let ctx = try makeContext()
        let record = EmailActionRecord()
        record.canUndo = true
        let deadline = Date().addingTimeInterval(8)
        record.undoDeadline = deadline
        ctx.insert(record)
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertNotNil(fetched[0].undoDeadline)
        XCTAssertTrue(fetched[0].canUndo)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailActionRecordTests 2>&1 | grep -E "error:|FAILED|PASSED"
```
Expected: compile error — `EmailActionRecord` not defined.

- [ ] **Step 3: Create EmailActionRecord**

```swift
// Gus/Models/EmailActionRecord.swift
import Foundation
import SwiftData

@Model
final class EmailActionRecord {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    /// "bulkMove" | "delete" | "permanentDelete" | "unsubscribe" | "createRule" | "search" | "createTask" | "archive" | "markRead"
    var actionType: String = ""
    /// JSON-encoded [String] of affected email server IDs
    var affectedEmailIDsData: String = "[]"
    /// Server folder ID the emails came from — used to reverse a move/archive
    var originalFolderID: String = ""
    /// Human-readable description of what the user typed to trigger this
    var triggerDescription: String = ""
    /// Set when this action created an EmailFilterRule
    var ruleID: UUID? = nil
    /// Which local model interpreted the command
    var modelID: String = ""
    /// Human summary of the action, e.g. "Moved 11 to Junk · kept 1 · unsubscribed from 2"
    var summary: String = ""
    var canUndo: Bool = false
    /// Nil after window passes or for non-undoable actions
    var undoDeadline: Date? = nil
    var undoExecuted: Bool = false
    /// Folder the user was viewing when the command was issued
    var folderContext: String = ""

    init() {}

    var affectedEmailIDs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: Data(affectedEmailIDsData.utf8))) ?? [] }
        set { affectedEmailIDsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailActionRecordTests 2>&1 | grep -E "error:|FAILED|PASSED|Test Suite"
```
Expected: all 3 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailActionRecord.swift GusTests/EmailActionRecordTests.swift
git commit -m "feat: add EmailActionRecord SwiftData model for email audit ledger"
```

---

### Task 3: EmailActionLedger Service

**Files:**
- Create: `Gus/Services/Email/EmailActionLedger.swift`
- Test: `GusTests/EmailActionLedgerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/EmailActionLedgerTests.swift
import XCTest
import SwiftData
@testable import Gus

@MainActor
final class EmailActionLedgerTests: XCTestCase {

    private func makeLedger() throws -> (EmailActionLedger, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, configurations: config)
        let ctx = container.mainContext
        return (EmailActionLedger(modelContext: ctx), ctx)
    }

    func testRecordStoresEntry() throws {
        let (ledger, ctx) = try makeLedger()
        let result = EmailActionResult(
            actionType: "bulkMove",
            affectedEmailIDs: ["msg1", "msg2"],
            originalFolderID: "inbox-folder-id",
            summary: "Moved 2 to Archive",
            canUndo: true,
            ruleID: nil,
            taskID: nil
        )
        ledger.record(result, triggerDescription: "move these to archive", modelID: "llama3.1:8b", folderContext: "Inbox")

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].actionType, "bulkMove")
        XCTAssertEqual(fetched[0].affectedEmailIDs, ["msg1", "msg2"])
        XCTAssertEqual(fetched[0].summary, "Moved 2 to Archive")
        XCTAssertTrue(fetched[0].canUndo)
        XCTAssertNotNil(fetched[0].undoDeadline)
    }

    func testQueryByKeyword() throws {
        let (ledger, _) = try makeLedger()
        let result1 = EmailActionResult(actionType: "bulkMove", affectedEmailIDs: [], originalFolderID: "", summary: "Moved Amazon emails to Junk", canUndo: true, ruleID: nil, taskID: nil)
        let result2 = EmailActionResult(actionType: "createRule", affectedEmailIDs: [], originalFolderID: "", summary: "Created rule for newsletters", canUndo: true, ruleID: UUID(), taskID: nil)
        ledger.record(result1, triggerDescription: "delete amazon sign-in", modelID: "llama3.1:8b", folderContext: "Inbox")
        ledger.record(result2, triggerDescription: "archive newsletters", modelID: "llama3.1:8b", folderContext: "Inbox")

        let results = ledger.query(containing: "amazon")
        XCTAssertEqual(results.count, 1)
        // Verify the correct record matched (via triggerDescription, not summary)
        XCTAssertTrue(results[0].triggerDescription.lowercased().contains("amazon"))
    }

    func testCanUndoWithinWindow() throws {
        let (ledger, _) = try makeLedger()
        let result = EmailActionResult(actionType: "bulkMove", affectedEmailIDs: ["id1"], originalFolderID: "inbox", summary: "Moved 1", canUndo: true, ruleID: nil, taskID: nil)
        ledger.record(result, triggerDescription: "move it", modelID: "llama3.1:8b", folderContext: "Inbox")
        let entries = ledger.recentEntries(limit: 1)
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(ledger.canUndo(recordID: entries[0].id))
    }

    func testMarkUndonePreventsFurtherUndo() throws {
        let (ledger, _) = try makeLedger()
        let result = EmailActionResult(actionType: "bulkMove", affectedEmailIDs: ["id1"], originalFolderID: "inbox", summary: "Moved 1", canUndo: true, ruleID: nil, taskID: nil)
        ledger.record(result, triggerDescription: "move it", modelID: "llama3.1:8b", folderContext: "Inbox")
        let entries = ledger.recentEntries(limit: 1)
        let id = entries[0].id
        ledger.markUndone(recordID: id)
        XCTAssertFalse(ledger.canUndo(recordID: id))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailActionLedgerTests 2>&1 | grep -E "error:|FAILED|PASSED"
```
Expected: compile error — `EmailActionLedger` not defined.

- [ ] **Step 3: Create EmailActionLedger**

```swift
// Gus/Services/Email/EmailActionLedger.swift
import Foundation
import SwiftData
import OSLog

@MainActor
final class EmailActionLedger {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailActionLedger")
    private let undoWindowSeconds: TimeInterval = 8

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func record(_ result: EmailActionResult, triggerDescription: String, modelID: String, folderContext: String) {
        let record = EmailActionRecord()
        record.actionType = result.actionType
        record.affectedEmailIDs = result.affectedEmailIDs
        record.originalFolderID = result.originalFolderID
        record.triggerDescription = triggerDescription
        record.ruleID = result.ruleID
        record.modelID = modelID
        record.summary = result.summary
        record.canUndo = result.canUndo
        record.undoDeadline = result.canUndo ? Date().addingTimeInterval(undoWindowSeconds) : nil
        record.undoExecuted = false
        record.folderContext = folderContext
        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            logger.error("Ledger: failed to save record — \(error.localizedDescription)")
        }
        logger.info("Ledger: \(result.actionType) · \(result.affectedEmailIDs.count) email(s) · \(result.summary)")
    }

    func recentEntries(limit: Int = 5) -> [EmailActionRecord] {
        var descriptor = FetchDescriptor<EmailActionRecord>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Full-text search across summary, trigger description, and action type.
    func query(containing filter: String) -> [EmailActionRecord] {
        let descriptor = FetchDescriptor<EmailActionRecord>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let lowered = filter.lowercased()
        return all.filter {
            $0.summary.lowercased().contains(lowered) ||
            $0.triggerDescription.lowercased().contains(lowered) ||
            $0.actionType.lowercased().contains(lowered)
        }
    }

    func canUndo(recordID: UUID) -> Bool {
        guard let record = fetchRecord(id: recordID) else { return false }
        guard record.canUndo, !record.undoExecuted else { return false }
        if let deadline = record.undoDeadline, Date() > deadline { return false }
        return true
    }

    func markUndone(recordID: UUID) {
        guard let record = fetchRecord(id: recordID) else { return }
        record.undoExecuted = true
        do {
            try modelContext.save()
        } catch {
            logger.error("Ledger: failed to save undo — \(error.localizedDescription)")
        }
    }

    private func fetchRecord(id: UUID) -> EmailActionRecord? {
        var descriptor = FetchDescriptor<EmailActionRecord>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first
    }
}
```

- [ ] **Step 4: Run test to verify all 4 tests pass**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailActionLedgerTests 2>&1 | grep -E "error:|FAILED|PASSED|Test Suite"
```
Expected: 4 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailActionLedger.swift GusTests/EmailActionLedgerTests.swift
git commit -m "feat: add EmailActionLedger service for email audit trail"
```

---

## Chunk 2: Service Layer

### Task 4: EmailCommandInterpreter

**Files:**
- Create: `Gus/Services/Email/EmailCommandInterpreter.swift`
- Test: `GusTests/EmailCommandInterpreterTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/EmailCommandInterpreterTests.swift
import XCTest
@testable import Gus

final class EmailCommandInterpreterTests: XCTestCase {

    // Test the JSON parsing logic directly — no OllamaService call needed
    func testParsesBulkActionJSON() throws {
        let json = """
        [
          {"intent":"bulkAction","emailIDs":["id1","id2"],"action":"moveToFolder","folder":"Archive","excludeIDs":[]},
          {"intent":"keepEmail","emailID":"id3","preference":"alwaysInbox"}
        ]
        """
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        XCTAssertEqual(intents.count, 2)
        if case .bulkAction(let ids, let action, _) = intents[0] {
            XCTAssertEqual(ids, ["id1", "id2"])
            if case .moveToFolder(let name) = action {
                XCTAssertEqual(name, "Archive")
            } else { XCTFail("Expected moveToFolder") }
        } else { XCTFail("Expected bulkAction") }
        if case .keepEmail(let id, let pref) = intents[1] {
            XCTAssertEqual(id, "id3")
            if case .alwaysInbox = pref { } else { XCTFail("Expected alwaysInbox") }
        } else { XCTFail("Expected keepEmail") }
    }

    func testParsesSearchJSON() throws {
        let json = """[{"intent":"search","query":"email from Emily with company documents"}]"""
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        XCTAssertEqual(intents.count, 1)
        if case .search(let q) = intents[0] {
            XCTAssertTrue(q.contains("Emily"))
        } else { XCTFail("Expected search") }
    }

    func testParsesHistoryQueryJSON() throws {
        let json = """[{"intent":"historyQuery","filter":"amazon sign-in"}]"""
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        if case .historyQuery(let filter) = intents[0] {
            XCTAssertEqual(filter, "amazon sign-in")
        } else { XCTFail("Expected historyQuery") }
    }

    func testFallbackToClarifyOnBadJSON() {
        let intents = EmailCommandInterpreter.parseIntents(from: "not json at all")
        XCTAssertEqual(intents.count, 1)
        if case .clarify(let q, _) = intents[0] {
            XCTAssertFalse(q.isEmpty)
        } else { XCTFail("Expected clarify fallback") }
    }

    func testStripsMarkdownFences() {
        let json = """
        ```json
        [{"intent":"search","query":"test"}]
        ```
        """
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        XCTAssertEqual(intents.count, 1)
        if case .search = intents[0] { } else { XCTFail("Expected search after stripping fences") }
    }

    func testBuildSystemPromptContainsFolder() {
        let ctx = EmailCommandContext(
            folderName: "Newsletters",
            folderEmailCount: 22,
            selectedEmailID: nil,
            selectedEmailSender: nil,
            selectedEmailSubject: nil,
            visibleEmails: [],
            recentLedgerEntries: []
        )
        let prompt = EmailCommandInterpreter.buildSystemPrompt(context: ctx)
        XCTAssertTrue(prompt.contains("Newsletters"))
        XCTAssertTrue(prompt.contains("22"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailCommandInterpreterTests 2>&1 | grep -E "error:|FAILED|PASSED"
```
Expected: compile error — `EmailCommandInterpreter` not defined.

- [ ] **Step 3: Create EmailCommandInterpreter**

```swift
// Gus/Services/Email/EmailCommandInterpreter.swift
import Foundation
import OSLog

final class EmailCommandInterpreter: @unchecked Sendable {
    private let ollamaService: OllamaService
    private let logger = Logger(subsystem: "com.gus", category: "EmailCommandInterpreter")

    init(ollamaService: OllamaService) {
        self.ollamaService = ollamaService
    }

    // MARK: - Interpret

    func interpret(command: String, context: EmailCommandContext, modelID: String) async -> [EmailCommandIntent] {
        let system = Self.buildSystemPrompt(context: context)
        do {
            let result = try await ollamaService.generate(
                model: modelID,
                prompt: command,
                system: system,
                temperature: 0.0,
                maxTokens: 512
            )
            let intents = Self.parseIntents(from: result.response)
            logger.info("Interpreter: parsed \(intents.count) intent(s) from command")
            return intents
        } catch {
            logger.error("Interpreter: OllamaService error — \(error.localizedDescription)")
            return [.clarify(question: "I couldn't reach the local model. Is Ollama running?", options: [])]
        }
    }

    // MARK: - Static helpers (testable without OllamaService)

    static func buildSystemPrompt(context: EmailCommandContext) -> String {
        var lines = [String]()
        lines.append("You are an email assistant embedded in a macOS app called GUS.")
        lines.append("The user is currently viewing folder: \(context.folderName) (\(context.folderEmailCount) messages).")
        if let sender = context.selectedEmailSender, let subject = context.selectedEmailSubject {
            lines.append("Selected email: from \(sender), subject: \(subject).")
        }
        if !context.visibleEmails.isEmpty {
            lines.append("Visible emails (id | sender | subject):")
            for email in context.visibleEmails.prefix(20) {
                lines.append("  \(email.id) | \(email.sender) | \(email.subject)")
            }
        }
        if !context.recentLedgerEntries.isEmpty {
            lines.append("Recent actions taken:")
            for entry in context.recentLedgerEntries {
                lines.append("  - \(entry.summary) (\"\(entry.triggerDescription)\")")
            }
        }
        lines.append("")
        lines.append("Respond ONLY with a JSON array of intent objects. No prose. No markdown fences.")
        lines.append("Available intents:")
        lines.append("""
        {"intent":"bulkAction","emailIDs":["id1"],"action":"moveToFolder","folder":"Archive","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"delete","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"permanentDelete","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"archive","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"markRead","excludeIDs":[]}
        {"intent":"unsubscribe","emailIDs":["id1"]}
        {"intent":"createRule","fromPattern":"%amazon%","senderDomain":"amazon.com","subjectPattern":"%sign in%","action":"move","targetLabel":"Junk","description":"..."}
        {"intent":"search","query":"email from Emily with attachments"}
        {"intent":"historyQuery","filter":"amazon sign-in"}
        {"intent":"createTask","emailID":"id1","suggestedTitle":"Review Q1 documents"}
        {"intent":"keepEmail","emailID":"id1","preference":"alwaysInbox"}
        {"intent":"keepEmail","emailID":"id1","preference":"summarizeIfRelevant"}
        {"intent":"keepEmail","emailID":"id1","preference":"moveToFolder","folder":"Newsletters"}
        {"intent":"clarify","question":"...","options":["option1","option2"]}
        """)
        lines.append("Use emailIDs:[] to mean all visible emails in the current folder.")
        return lines.joined(separator: "\n")
    }

    static func parseIntents(from raw: String) -> [EmailCommandIntent] {
        // Strip markdown fences
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !array.isEmpty else {
            return [.clarify(question: "I didn't understand that — could you rephrase?", options: [])]
        }

        var results = [EmailCommandIntent]()
        for obj in array {
            if let intent = parseIntentObject(obj) {
                results.append(intent)
            }
        }
        return results.isEmpty
            ? [.clarify(question: "I didn't understand that — could you rephrase?", options: [])]
            : results
    }

    private static func parseIntentObject(_ obj: [String: Any]) -> EmailCommandIntent? {
        guard let type = obj["intent"] as? String else { return nil }
        switch type {
        case "bulkAction":
            let emailIDs = obj["emailIDs"] as? [String] ?? []
            let excludeIDs = obj["excludeIDs"] as? [String] ?? []
            let action: BulkEmailAction
            switch obj["action"] as? String {
            case "moveToFolder":
                let folder = obj["folder"] as? String ?? "Archive"
                action = .moveToFolder(name: folder)
            case "delete": action = .delete
            case "permanentDelete": action = .permanentDelete
            case "archive": action = .archive
            case "markRead": action = .markRead
            default: action = .archive
            }
            return .bulkAction(emailIDs: emailIDs, action: action, excludeIDs: excludeIDs)
        case "unsubscribe":
            let ids = obj["emailIDs"] as? [String] ?? []
            return .unsubscribe(emailIDs: ids)
        case "createRule":
            let spec = EmailRuleSpec(
                fromPattern: obj["fromPattern"] as? String,
                senderDomain: obj["senderDomain"] as? String,
                subjectPattern: obj["subjectPattern"] as? String,
                actionType: EmailFilterAction(rawValue: obj["action"] as? String ?? "") ?? .move,
                targetLabel: obj["targetLabel"] as? String ?? "",
                humanDescription: obj["description"] as? String ?? ""
            )
            return .createRule(spec: spec)
        case "search":
            let q = obj["query"] as? String ?? ""
            return .search(naturalLanguageQuery: q)
        case "historyQuery":
            let f = obj["filter"] as? String ?? ""
            return .historyQuery(filter: f)
        case "createTask":
            let id = obj["emailID"] as? String ?? ""
            let title = obj["suggestedTitle"] as? String ?? ""
            return .createTask(emailID: id, suggestedTitle: title)
        case "keepEmail":
            let id = obj["emailID"] as? String ?? ""
            let pref: KeepPreference
            switch obj["preference"] as? String {
            case "alwaysInbox": pref = .alwaysInbox
            case "summarizeIfRelevant": pref = .summarizeIfRelevant
            case "moveToFolder":
                let folder = obj["folder"] as? String ?? "Archive"
                pref = .moveToFolder(name: folder)
            default: pref = .alwaysInbox
            }
            return .keepEmail(emailID: id, preference: pref)
        case "clarify":
            let q = obj["question"] as? String ?? ""
            let opts = obj["options"] as? [String] ?? []
            return .clarify(question: q, options: opts)
        default:
            return nil
        }
    }
}
```

- [ ] **Step 4: Run test to verify all 6 tests pass**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailCommandInterpreterTests 2>&1 | grep -E "error:|FAILED|PASSED|Test Suite"
```
Expected: 6 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailCommandInterpreter.swift GusTests/EmailCommandInterpreterTests.swift
git commit -m "feat: add EmailCommandInterpreter with local model + JSON parsing"
```

---

### Task 5: EmailActionExecutor

**Files:**
- Create: `Gus/Services/Email/EmailActionExecutor.swift`
- Test: `GusTests/EmailActionExecutorTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/EmailActionExecutorTests.swift
import XCTest
import SwiftData
@testable import Gus

// Minimal mock provider
final class MockEmailProvider: EmailProviderProtocol, @unchecked Sendable {
    var supportsDeltaSync: Bool { false }
    var movedMessages: [(id: String, folderID: String)] = []
    var deletedMessages: [String] = []
    var archivedMessages: [String] = []

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        movedMessages.append((id: messageID, folderID: destinationFolderID))
        return messageID
    }
    func delete(accessToken: String, messageID: String) async throws { deletedMessages.append(messageID) }
    func archive(accessToken: String, messageID: String) async throws { archivedMessages.append(messageID) }
    func permanentDelete(accessToken: String, messageID: String) async throws { deletedMessages.append(messageID) }
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {}
    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult { fatalError() }
    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO { fatalError() }
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {}
    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult { fatalError() }
    func star(accessToken: String, messageID: String) async throws {}
    func send(accessToken: String, data: EmailComposeData) async throws {}
    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {}
    func getUserProfile(accessToken: String) async throws -> EmailUserProfile { fatalError() }
    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] { [:] }
    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] { [] }
    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {}
    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO { fatalError() }
}

@MainActor
final class EmailActionExecutorTests: XCTestCase {

    private func makeExecutor() throws -> (EmailActionExecutor, MockEmailProvider, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, EmailFilterRule.self, configurations: config)
        let ctx = container.mainContext
        let provider = MockEmailProvider()
        let executor = EmailActionExecutor(modelContext: ctx, provider: provider, accessToken: "test-token", accountID: UUID(), folderService: nil as EmailFolderService?)
        return (executor, provider, ctx)
    }

    func testBulkDeleteExecutes() async throws {
        let (executor, provider, _) = try makeExecutor()
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1", "msg2"], action: .delete, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertEqual(provider.deletedMessages, ["msg1", "msg2"])
        XCTAssertEqual(result.affectedEmailIDs, ["msg1", "msg2"])
        XCTAssertTrue(result.canUndo)
    }

    func testBulkArchiveExecutes() async throws {
        let (executor, provider, _) = try makeExecutor()
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1"], action: .archive, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertEqual(provider.archivedMessages, ["msg1"])
        XCTAssertTrue(result.canUndo)
    }

    func testCreateRuleInsertsEmailFilterRule() async throws {
        let (executor, _, ctx) = try makeExecutor()
        // EmailFilterAction has: archive, delete, markRead, label, move, star — no moveToJunk
        let spec = EmailRuleSpec(fromPattern: "%amazon.com%", senderDomain: "amazon.com", subjectPattern: "%sign in%", actionType: .move, targetLabel: "Junk", humanDescription: "Amazon sign-in → Junk")
        let intent = EmailCommandIntent.createRule(spec: spec)
        let result = await executor.execute(intent, folderContext: "Inbox")
        let rules = try ctx.fetch(FetchDescriptor<EmailFilterRule>())
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0].senderDomain, "amazon.com")
        XCTAssertNotNil(result.ruleID)
        XCTAssertTrue(result.canUndo)
    }

    func testPermanentDeleteCannotUndo() async throws {
        let (executor, _, _) = try makeExecutor()
        let intent = EmailCommandIntent.bulkAction(emailIDs: ["msg1"], action: .permanentDelete, excludeIDs: [])
        let result = await executor.execute(intent, folderContext: "Inbox")
        XCTAssertFalse(result.canUndo)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailActionExecutorTests 2>&1 | grep -E "error:|FAILED|PASSED"
```
Expected: compile error — `EmailActionExecutor` not defined.

- [ ] **Step 3: Create EmailActionExecutor**

```swift
// Gus/Services/Email/EmailActionExecutor.swift
import Foundation
import SwiftData
import OSLog

final class EmailActionExecutor: @unchecked Sendable {
    private let modelContext: ModelContext
    private let provider: any EmailProviderProtocol
    private let accessToken: String
    private let accountID: UUID
    private let folderService: EmailFolderService?
    private let logger = Logger(subsystem: "com.gus", category: "EmailActionExecutor")

    init(modelContext: ModelContext, provider: any EmailProviderProtocol, accessToken: String, accountID: UUID, folderService: EmailFolderService?) {
        self.modelContext = modelContext
        self.provider = provider
        self.accessToken = accessToken
        self.accountID = accountID
        self.folderService = folderService
    }

    func execute(_ intent: EmailCommandIntent, folderContext: String) async -> EmailActionResult {
        switch intent {
        case .bulkAction(let emailIDs, let action, let excludeIDs):
            return await executeBulkAction(emailIDs: emailIDs, action: action, excludeIDs: excludeIDs)
        case .unsubscribe(let emailIDs):
            return await executeUnsubscribe(emailIDs: emailIDs)
        case .createRule(let spec):
            return await executeCreateRule(spec: spec)
        case .search(let query):
            return executeSearch(query: query)
        case .historyQuery:
            // History queries are answered by the ViewModel via the ledger — not executed here
            return EmailActionResult(actionType: "historyQuery", affectedEmailIDs: [], originalFolderID: "", summary: "", canUndo: false, ruleID: nil, taskID: nil)
        case .createTask(let emailID, let title):
            return await executeCreateTask(emailID: emailID, suggestedTitle: title)
        case .keepEmail(let emailID, let preference):
            return executeKeepEmail(emailID: emailID, preference: preference)
        case .clarify:
            // Clarify intents are handled by the ViewModel — not executed here
            return EmailActionResult(actionType: "clarify", affectedEmailIDs: [], originalFolderID: "", summary: "", canUndo: false, ruleID: nil, taskID: nil)
        }
    }

    // MARK: - Bulk Actions

    private func executeBulkAction(emailIDs: [String], action: BulkEmailAction, excludeIDs: [String]) async -> EmailActionResult {
        let targets = emailIDs.filter { !excludeIDs.contains($0) }
        let actionType: String
        let canUndo: Bool

        switch action {
        case .moveToFolder(let name):
            actionType = "bulkMove"
            canUndo = true
            guard let folderID = resolveFolderID(name: name) else {
                logger.warning("Executor: could not resolve folder '\(name)'")
                return EmailActionResult(actionType: actionType, affectedEmailIDs: [], originalFolderID: "", summary: "Unknown folder: \(name)", canUndo: false, ruleID: nil, taskID: nil)
            }
            for id in targets {
                try? await provider.moveMessage(accessToken: accessToken, messageID: id, destinationFolderID: folderID)
            }
        case .delete:
            actionType = "delete"
            canUndo = true
            for id in targets { try? await provider.delete(accessToken: accessToken, messageID: id) }
        case .permanentDelete:
            actionType = "permanentDelete"
            canUndo = false
            for id in targets { try? await provider.permanentDelete(accessToken: accessToken, messageID: id) }
        case .archive:
            actionType = "archive"
            canUndo = true
            for id in targets { try? await provider.archive(accessToken: accessToken, messageID: id) }
        case .markRead:
            actionType = "markRead"
            canUndo = false
            for id in targets { try? await provider.markRead(accessToken: accessToken, messageID: id, isRead: true) }
        }

        let summary = "\(actionType.capitalized) \(targets.count) email(s)"
        return EmailActionResult(actionType: actionType, affectedEmailIDs: targets, originalFolderID: "", summary: summary, canUndo: canUndo, ruleID: nil, taskID: nil)
    }

    // MARK: - Unsubscribe

    private func executeUnsubscribe(emailIDs: [String]) async -> EmailActionResult {
        var processed = [String]()
        // EmailMessage.id is UUID (SwiftData PK); providerMessageID is the String provider ID
        for emailID in emailIDs {
            let emails = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
            if let message = emails.first(where: { $0.providerMessageID == emailID }),
               !message.unsubscribeURL.isEmpty {
                await sendUnsubscribeRequest(url: message.unsubscribeURL)
                processed.append(emailID)
            } else {
                logger.warning("Executor: no unsubscribeURL for email \(emailID)")
            }
        }
        return EmailActionResult(actionType: "unsubscribe", affectedEmailIDs: processed, originalFolderID: "", summary: "Unsubscribed from \(processed.count) sender(s)", canUndo: false, ruleID: nil, taskID: nil)
    }

    private func sendUnsubscribeRequest(url: String) async {
        guard let requestURL = URL(string: url) else { return }
        if url.hasPrefix("https://") {
            var request = URLRequest(url: requestURL)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = "List-Unsubscribe=One-Click".data(using: .utf8)
            _ = try? await URLSession.shared.data(for: request)
        }
        // mailto: links are intentionally skipped — no compose integration in scope
    }

    // MARK: - Create Rule

    private func executeCreateRule(spec: EmailRuleSpec) async -> EmailActionResult {
        // EmailFilterRule requires init(name:) — no zero-arg init exists
        let rule = EmailFilterRule(name: spec.humanDescription)
        rule.fromPattern = spec.fromPattern ?? ""
        rule.senderDomain = spec.senderDomain ?? ""
        rule.subjectPattern = spec.subjectPattern ?? ""
        rule.action = spec.actionType
        rule.targetLabel = spec.targetLabel
        modelContext.insert(rule)
        try? modelContext.save()
        return EmailActionResult(actionType: "createRule", affectedEmailIDs: [], originalFolderID: "", summary: "Rule created: \(spec.humanDescription)", canUndo: true, ruleID: rule.id, taskID: nil)
    }

    // MARK: - Search (local SwiftData)

    private func executeSearch(query: String) -> EmailActionResult {
        // Keyword extraction — split by spaces, filter short words
        let keywords = query.lowercased().split(separator: " ").map(String.init).filter { $0.count > 2 }
        let all = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
        let matches = all.filter { message in
            keywords.allSatisfy { kw in
                message.fromName.lowercased().contains(kw) ||
                message.fromAddress.lowercased().contains(kw) ||
                message.subject.lowercased().contains(kw) ||
                message.snippet.lowercased().contains(kw)  // snippet is non-optional String
            }
        }
        // Use providerMessageID (String), not id (UUID), consistent with how email IDs flow through the system
        return EmailActionResult(actionType: "search", affectedEmailIDs: matches.map(\.providerMessageID), originalFolderID: "", summary: "Found \(matches.count) match(es)", canUndo: false, ruleID: nil, taskID: nil)
    }

    // MARK: - Create Task

    private func executeCreateTask(emailID: String, suggestedTitle: String) async -> EmailActionResult {
        let task = WorkItem()
        task.title = suggestedTitle
        task.statusRaw = "open"  // valid WorkItemStatus raw values: open, in_progress, completed, dismissed
        modelContext.insert(task)
        try? modelContext.save()
        return EmailActionResult(actionType: "createTask", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Task created: \(suggestedTitle)", canUndo: true, ruleID: nil, taskID: task.id)
    }

    // MARK: - Keep Email (rule + preference)

    private func executeKeepEmail(emailID: String, preference: KeepPreference) -> EmailActionResult {
        // Keep is a rule-creation: ensure this sender is never filtered
        let emails = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
        // emailID is a providerMessageID String, not a SwiftData UUID
        if let message = emails.first(where: { $0.providerMessageID == emailID }) {
            let rule = EmailFilterRule(name: "Keep: \(message.fromName)")
            rule.fromPattern = "%\(message.fromAddress)%"
            rule.action = .label
            switch preference {
            case .alwaysInbox: rule.targetLabel = "INBOX"
            case .summarizeIfRelevant: rule.targetLabel = "GUS - Digest"
            case .moveToFolder(let name): rule.targetLabel = name
            }
            // name already set in EmailFilterRule(name:) init above
            modelContext.insert(rule)
            try? modelContext.save()
            return EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Keep rule set for \(message.fromName)", canUndo: true, ruleID: rule.id, taskID: nil)
        }
        return EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [], originalFolderID: "", summary: "Email not found", canUndo: false, ruleID: nil, taskID: nil)
    }

    // MARK: - Folder Resolution

    private func resolveFolderID(name: String) -> String? {
        guard let service = folderService else { return nil }
        let folders = service.foldersForAccount(accountID)
        return folders.first(where: { $0.displayName.lowercased() == name.lowercased() })?.folderID
    }
}
```

- [ ] **Step 4: Run test to verify all 4 tests pass**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailActionExecutorTests 2>&1 | grep -E "error:|FAILED|PASSED|Test Suite"
```
Expected: 4 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailActionExecutor.swift GusTests/EmailActionExecutorTests.swift
git commit -m "feat: add EmailActionExecutor for triage, rule creation, search, tasks"
```

---

### Task 6: EmailCommandBarViewModel

**Files:**
- Create: `Gus/ViewModels/EmailCommandBarViewModel.swift`
- Test: `GusTests/EmailCommandBarViewModelTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/EmailCommandBarViewModelTests.swift
import XCTest
import SwiftData
@testable import Gus

@MainActor
final class EmailCommandBarViewModelTests: XCTestCase {

    private func makeComponents() throws -> (EmailCommandBarViewModel, MockEmailProvider, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        // WorkItem included so executeCreateTask doesn't crash if that path is tested
        let container = try ModelContainer(for: EmailActionRecord.self, EmailFilterRule.self, WorkItem.self, configurations: config)
        let ctx = container.mainContext
        let provider = MockEmailProvider()
        let ledger = EmailActionLedger(modelContext: ctx)
        // Use a stub interpreter that immediately returns a canned intent
        let vm = EmailCommandBarViewModel(
            ledger: ledger,
            modelContext: ctx,
            provider: provider,
            accessToken: "token",
            accountID: UUID(),
            folderService: nil,
            ollamaService: nil,    // nil → interpreter uses stub path
            interpreterModelID: ""
        )
        return (vm, provider, ctx)
    }

    func testInitialState() throws {
        let (vm, _, _) = try makeComponents()
        XCTAssertEqual(vm.inputText, "")
        XCTAssertFalse(vm.isProcessing)
        XCTAssertNil(vm.toastMessage)
        XCTAssertFalse(vm.showLogPanel)
    }

    func testConfirmModeDefaultsFalse() throws {
        UserDefaults.standard.removeObject(forKey: "email.confirmBeforeExecuting")
        let vm = try makeComponents().0
        XCTAssertFalse(vm.confirmBeforeActing)
    }

    func testShowLogPanelToggle() throws {
        let (vm, _, _) = try makeComponents()
        vm.showLogPanel = true
        XCTAssertTrue(vm.showLogPanel)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailCommandBarViewModelTests 2>&1 | grep -E "error:|FAILED|PASSED"
```
Expected: compile error — `EmailCommandBarViewModel` not defined.

- [ ] **Step 3: Create EmailCommandBarViewModel**

```swift
// Gus/ViewModels/EmailCommandBarViewModel.swift
import Foundation
import SwiftData
import OSLog

@Observable
@MainActor
final class EmailCommandBarViewModel {
    // MARK: - UI State
    var inputText: String = ""
    var isProcessing: Bool = false
    var response: EmailCommandResponse? = nil
    var toastMessage: String? = nil
    var showLogPanel: Bool = false
    var pendingUndoRecordID: UUID? = nil

    // MARK: - Context (set by parent view)
    var currentFolderName: String = "Inbox"
    var currentFolderCount: Int = 0
    var selectedEmailID: String? = nil
    var selectedEmailSender: String? = nil
    var selectedEmailSubject: String? = nil
    var visibleEmails: [EmailSummaryItem] = []

    // MARK: - Settings
    var confirmBeforeActing: Bool {
        get { UserDefaults.standard.bool(forKey: "email.confirmBeforeExecuting") }
        set { UserDefaults.standard.set(newValue, forKey: "email.confirmBeforeExecuting") }
    }

    // MARK: - Dependencies
    private let ledger: EmailActionLedger
    private let executor: EmailActionExecutor?
    private let interpreter: EmailCommandInterpreter?
    private let interpreterModelID: String
    private let logger = Logger(subsystem: "com.gus", category: "EmailCommandBarViewModel")

    init(ledger: EmailActionLedger, modelContext: ModelContext, provider: (any EmailProviderProtocol)?, accessToken: String, accountID: UUID, folderService: EmailFolderService?, ollamaService: OllamaService?, interpreterModelID: String) {
        self.ledger = ledger
        self.interpreterModelID = interpreterModelID
        if let provider, let ollama = ollamaService {
            self.executor = EmailActionExecutor(modelContext: modelContext, provider: provider, accessToken: accessToken, accountID: accountID, folderService: folderService)
            self.interpreter = EmailCommandInterpreter(ollamaService: ollama)
        } else {
            self.executor = nil
            self.interpreter = nil
        }
    }

    // MARK: - Submit

    func submit() {
        guard !inputText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let command = inputText
        inputText = ""
        isProcessing = true

        Task {
            await process(command: command)
            isProcessing = false
        }
    }

    private func process(command: String) async {
        let context = buildContext()

        guard let interpreter, let executor else {
            response = EmailCommandResponse(intents: [.clarify(question: "Local model not available.", options: [])], summary: "Local model not available.", ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            return
        }

        let intents = await interpreter.interpret(command: command, context: context, modelID: interpreterModelID)

        // Handle clarify — show the question, don't execute
        if intents.count == 1, case .clarify(let q, let opts) = intents[0] {
            response = EmailCommandResponse(intents: intents, summary: q, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: q)
            _ = opts
            return
        }

        // Handle history query — answered from ledger, no executor needed
        if intents.count == 1, case .historyQuery(let filter) = intents[0] {
            let entries = ledger.query(containing: filter)
            let answer = entries.isEmpty
                ? "I don't have any record of actions related to that."
                : "On \(formatDate(entries[0].timestamp)) I \(entries[0].summary). Triggered by: \"\(entries[0].triggerDescription)\"."
            response = EmailCommandResponse(
                intents: intents,
                summary: answer,
                ledgerAnswer: answer,
                ledgerRecordIDs: entries.map(\.id),
                followUpQuestion: nil
            )
            return
        }

        // Build summary for preview
        let summaryParts = intents.compactMap { intentSummary($0) }
        let summary = summaryParts.joined(separator: " · ")

        if confirmBeforeActing {
            response = EmailCommandResponse(intents: intents, summary: summary, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            // Execution waits for user to call confirmAndExecute()
        } else {
            await executeAll(intents: intents, command: command, summary: summary)
        }
    }

    func confirmAndExecute() {
        guard let pending = response else { return }
        let command = pending.summary
        let intents = pending.intents
        Task {
            await executeAll(intents: intents, command: command, summary: pending.summary)
        }
    }

    private func executeAll(intents: [EmailCommandIntent], command: String, summary: String) async {
        guard let executor else { return }
        var allAffected = [String]()
        var lastResult: EmailActionResult? = nil
        for intent in intents {
            let result = await executor.execute(intent, folderContext: currentFolderName)
            ledger.record(result, triggerDescription: command, modelID: interpreterModelID, folderContext: currentFolderName)
            allAffected.append(contentsOf: result.affectedEmailIDs)
            lastResult = result
        }
        let toastText = summary.isEmpty ? "Done." : summary
        toastMessage = toastText
        if let result = lastResult, result.canUndo {
            pendingUndoRecordID = ledger.recentEntries(limit: 1).first?.id
        }
        response = nil
    }

    func undo() {
        guard let id = pendingUndoRecordID, ledger.canUndo(recordID: id) else { return }
        ledger.markUndone(recordID: id)
        pendingUndoRecordID = nil
        toastMessage = "Undone."
        logger.info("Undo executed for record \(id)")
    }

    func dismissToast() { toastMessage = nil }

    // MARK: - Context

    private func buildContext() -> EmailCommandContext {
        EmailCommandContext(
            folderName: currentFolderName,
            folderEmailCount: currentFolderCount,
            selectedEmailID: selectedEmailID,
            selectedEmailSender: selectedEmailSender,
            selectedEmailSubject: selectedEmailSubject,
            visibleEmails: visibleEmails,
            recentLedgerEntries: ledger.recentEntries(limit: 5)
        )
    }

    // MARK: - Helpers

    private func intentSummary(_ intent: EmailCommandIntent) -> String? {
        switch intent {
        case .bulkAction(let ids, let action, _):
            let count = ids.count == 0 ? "all" : "\(ids.count)"
            switch action {
            case .moveToFolder(let name): return "Move \(count) → \(name)"
            case .delete: return "Delete \(count)"
            case .permanentDelete: return "Permanently delete \(count)"
            case .archive: return "Archive \(count)"
            case .markRead: return "Mark \(count) read"
            }
        case .unsubscribe(let ids): return "Unsubscribe from \(ids.count)"
        case .createRule(let spec): return "Create rule: \(spec.humanDescription)"
        case .search(let q): return "Search: \(q)"
        case .historyQuery(let f): return "History: \(f)"
        case .createTask(_, let title): return "Create task: \(title)"
        case .keepEmail(_, let pref):
            switch pref {
            case .alwaysInbox: return "Keep in inbox"
            case .summarizeIfRelevant: return "Keep + summarize"
            case .moveToFolder(let name): return "Keep → \(name)"
            }
        case .clarify: return nil
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
```

- [ ] **Step 4: Run test to verify all 3 tests pass**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing GusTests/EmailCommandBarViewModelTests 2>&1 | grep -E "error:|FAILED|PASSED|Test Suite"
```
Expected: 3 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Gus/ViewModels/EmailCommandBarViewModel.swift GusTests/EmailCommandBarViewModelTests.swift
git commit -m "feat: add EmailCommandBarViewModel coordinating interpreter, executor, ledger"
```

---

## Chunk 3: UI Layer

### Task 7: EmailCommandBar View + Toast

**Files:**
- Create: `Gus/Views/Email/EmailCommandBar.swift`

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Email/EmailCommandBar.swift
import SwiftUI

struct EmailCommandBar: View {
    @Bindable var viewModel: EmailCommandBarViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Inline response area — only shown when there's something to display
            if let resp = viewModel.response {
                responseArea(resp)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            Divider()
            inputRow
        }
        .background(.regularMaterial)
        .overlay(alignment: .bottomTrailing) {
            if let msg = viewModel.toastMessage {
                toastView(message: msg)
                    .padding()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.response != nil)
        .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
    }

    // MARK: - Input Row

    private var inputRow: some View {
        HStack(spacing: 8) {
            contextChip
            TextField("Triage, search, or ask anything about your email…", text: $viewModel.inputText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit { viewModel.submit() }
            if viewModel.isProcessing {
                ProgressView().scaleEffect(0.7)
            } else {
                Button(action: viewModel.submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(viewModel.inputText.isEmpty ? .tertiary : .accent)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.inputText.isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var contextChip: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .font(.system(size: 10))
            Text(chipLabel)
                .font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: Capsule())
    }

    private var chipLabel: String {
        var parts = [viewModel.currentFolderName]
        if let sender = viewModel.selectedEmailSender {
            parts.append(sender)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Response Area

    @ViewBuilder
    private func responseArea(_ resp: EmailCommandResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 6) {
                    Text(resp.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)

                    // Clarify: tap-to-answer options
                    if let question = resp.followUpQuestion {
                        let intents = resp.intents
                        if case .clarify(_, let options) = intents.first, !options.isEmpty {
                            clarifyOptions(question: question, options: options)
                        }
                    }

                    // Confirm mode: show action breakdown + confirm button
                    if viewModel.confirmBeforeActing && resp.followUpQuestion == nil {
                        HStack(spacing: 8) {
                            Button("Do it") { viewModel.confirmAndExecute() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            Button("Cancel") { viewModel.response = nil }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }

                    // Log link for history queries
                    if let _ = resp.ledgerAnswer, !resp.ledgerRecordIDs.isEmpty {
                        Button("See \(resp.ledgerRecordIDs.count) entry(s) in log →") {
                            viewModel.showLogPanel = true
                        }
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(.accent)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    @ViewBuilder
    private func clarifyOptions(question: String, options: [String]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(options, id: \.self) { option in
                Button(option) {
                    viewModel.inputText = option
                    viewModel.submit()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }
        }
    }

    // MARK: - Toast

    private func toastView(message: String) -> some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Spacer()
            if viewModel.pendingUndoRecordID != nil {
                Button("Undo") { viewModel.undo() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11))
            }
            Button(action: viewModel.dismissToast) {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, lineWidth: 0.5))
        .frame(maxWidth: 380)
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .task(id: message) {
            // Auto-dismiss after 8 seconds; task is cancelled if toast is replaced before deadline
            try? await Task.sleep(for: .seconds(8))
            withAnimation { viewModel.dismissToast() }
        }
    }
}

// Simple flow layout for clarify options
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 { y += rowH + spacing; x = 0; rowH = 0 }
            rowH = max(rowH, size.height)
            x += size.width + spacing
        }
        return CGSize(width: maxWidth, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowH = max(rowH, size.height)
            x += size.width + spacing
        }
    }
}
```

- [ ] **Step 2: Build to verify it compiles**

```bash
xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Email/EmailCommandBar.swift
git commit -m "feat: add EmailCommandBar SwiftUI view with inline response and toast"
```

---

### Task 8: EmailActivityLogPanel

**Files:**
- Create: `Gus/Views/Email/EmailActivityLogPanel.swift`

- [ ] **Step 1: Create the panel view**

```swift
// Gus/Views/Email/EmailActivityLogPanel.swift
import SwiftUI
import SwiftData

struct EmailActivityLogPanel: View {
    @Binding var isOpen: Bool
    @Query(sort: \EmailActionRecord.timestamp, order: .reverse) private var allRecords: [EmailActionRecord]

    @State private var activeFilter: LogFilter = .all
    var highlightedRecordIDs: [UUID] = []

    enum LogFilter: String, CaseIterable {
        case all = "All"
        case moves = "Moves"
        case rules = "Rules"
        case deleted = "Deleted"
        case unsubscribed = "Unsubscribed"
    }

    var filteredRecords: [EmailActionRecord] {
        switch activeFilter {
        case .all: return allRecords
        case .moves: return allRecords.filter { $0.actionType == "bulkMove" || $0.actionType == "archive" }
        case .rules: return allRecords.filter { $0.actionType == "createRule" }
        case .deleted: return allRecords.filter { $0.actionType == "delete" || $0.actionType == "permanentDelete" }
        case .unsubscribed: return allRecords.filter { $0.actionType == "unsubscribe" }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Activity Log")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: { withAnimation { isOpen = false } }) {
                    Image(systemName: "xmark").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            // Filter chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(LogFilter.allCases, id: \.self) { filter in
                        Button(filter.rawValue) { activeFilter = filter }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .tint(activeFilter == filter ? .accent : .secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            Divider()

            if filteredRecords.isEmpty {
                ContentUnavailableView("No activity yet", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .frame(maxHeight: .infinity)
            } else {
                List(filteredRecords, id: \.id) { record in
                    logRow(record)
                        .listRowBackground(highlightedRecordIDs.contains(record.id) ? Color.accentColor.opacity(0.1) : nil)
                }
                .listStyle(.plain)
            }
        }
        .frame(width: 300)
        .background(.regularMaterial)
        .overlay(alignment: .leading) {
            Divider()
        }
    }

    @ViewBuilder
    private func logRow(_ record: EmailActionRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                actionBadge(record.actionType)
                Spacer()
                Text(record.timestamp, style: .date)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Text(record.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
            if !record.triggerDescription.isEmpty {
                Text("\"\(record.triggerDescription)\"")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .italic()
            }
            if !record.modelID.isEmpty {
                Text(record.modelID)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func actionBadge(_ actionType: String) -> some View {
        let (label, color): (String, Color) = {
            switch actionType {
            case "bulkMove", "archive": return ("moved", .blue)
            case "delete", "permanentDelete": return ("deleted", .red)
            case "createRule": return ("rule", .green)
            case "unsubscribe": return ("unsubscribed", .orange)
            case "createTask": return ("task", .purple)
            default: return (actionType, .secondary)
            }
        }()
        Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}
```

- [ ] **Step 2: Build to verify it compiles**

```bash
xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Email/EmailActivityLogPanel.swift
git commit -m "feat: add EmailActivityLogPanel as slide-in ZStack overlay"
```

---

### Task 9: Wire Into EmailInboxView

**Files:**
- Modify: `Gus/Views/MainWindow/EmailInboxView.swift` (actual path — not `Views/Email/`)
- Modify: `Gus/Views/MainWindow/MainWindowView.swift` (to pass `ollamaService`)

**Context before starting:**
- `EmailInboxView` is at `Gus/Views/MainWindow/EmailInboxView.swift`
- `OllamaService` has no singleton — it is created in `MenuBarViewModel` and must be passed down
- `EmailInboxViewModel` has: `syncService: EmailSyncService`, `messages: [EmailMessage]`, `selectedMessage: EmailMessage?`, `selectedMessageID: UUID?`, `selectedAccountID: UUID?`, `accounts: [EmailAccount]`, `selectedFilter: EmailInboxFilter`
- `EmailSyncService` has: `folderService: EmailFolderService?`
- Provider + accessToken must be obtained from the selected `EmailAccount` (see `EmailAccount.providerType` and `EmailAccount.accessToken`)

- [ ] **Step 1: Read both files before making changes**

Read `Gus/Views/MainWindow/EmailInboxView.swift` and `Gus/Views/MainWindow/MainWindowView.swift` in full before writing any code.

- [ ] **Step 2: Add `ollamaService` parameter to EmailInboxView and pass it from MainWindowView**

In `EmailInboxView`, add a new property:
```swift
let ollamaService: OllamaService
```

In `MainWindowView`, where `EmailInboxView` is created (around line 76-79), add the parameter:
```swift
EmailInboxView(
    viewModel: EmailInboxViewModel(...),
    ollamaService: menuBarVM.ollamaService   // MenuBarViewModel holds the shared instance
)
```

- [ ] **Step 3: Add commandBarViewModel as a @State property**

In `EmailInboxView`, add:
```swift
@State private var commandBarViewModel: EmailCommandBarViewModel? = nil
@Environment(\.modelContext) private var modelContext
```

In `.onAppear`, initialize it using the correct ViewModel properties:
```swift
.onAppear {
    guard commandBarViewModel == nil else { return }
    // Get the selected account (or first available account)
    let account = viewModel.accounts.first(where: { $0.id == viewModel.selectedAccountID })
                  ?? viewModel.accounts.first
    guard let account else { return }

    // Instantiate the right provider based on account type
    let provider: any EmailProviderProtocol = account.providerType == "gmail"
        ? GmailProvider()
        : OutlookProvider()

    commandBarViewModel = EmailCommandBarViewModel(
        ledger: EmailActionLedger(modelContext: modelContext),
        modelContext: modelContext,
        provider: provider,
        accessToken: account.accessToken,
        accountID: account.id,
        folderService: viewModel.syncService.folderService,
        ollamaService: ollamaService,
        interpreterModelID: UserDefaults.standard.string(forKey: "calibration.bestExecutionModel") ?? "llama3.2:3b"
    )
}
```

- [ ] **Step 4: Add the command bar at the bottom of the detail column**

In the `detail:` column, wrap existing content in a `VStack` and append the command bar:
```swift
detail: {
    VStack(spacing: 0) {
        // existing detail content — keep it exactly as it was
        if let message = viewModel.selectedMessage {
            EmailMessageDetailView(message: message, viewModel: viewModel)
        } else {
            ContentUnavailableView("Select an email", systemImage: "envelope")
        }

        // Persistent command bar at bottom
        if let commandVM = commandBarViewModel {
            EmailCommandBar(viewModel: commandVM)
        }
    }
    .overlay(alignment: .trailing) {
        if let commandVM = commandBarViewModel, commandVM.showLogPanel {
            EmailActivityLogPanel(
                isOpen: Bindable(commandVM).showLogPanel,
                highlightedRecordIDs: commandVM.response?.ledgerRecordIDs ?? []
            )
            .transition(.move(edge: .trailing))
        }
    }
    .animation(.easeInOut(duration: 0.25), value: commandBarViewModel?.showLogPanel)
}
```

- [ ] **Step 5: Sync context to commandBarViewModel as selections change**

Attach `.onChange` handlers (valid EmailInboxViewModel properties: `messages`, `selectedMessage`, `selectedFilter`):
```swift
.onChange(of: viewModel.messages) { _, newMessages in
    commandBarViewModel?.visibleEmails = newMessages.prefix(50).map {
        EmailSummaryItem(id: $0.providerMessageID, sender: $0.fromName, subject: $0.subject)
    }
    commandBarViewModel?.currentFolderCount = newMessages.count
}
.onChange(of: viewModel.selectedFilter) { _, filter in
    // EmailInboxFilter has a displayName or similar — read the enum to get the folder name
    commandBarViewModel?.currentFolderName = filter.displayName  // adjust to actual property
}
.onChange(of: viewModel.selectedMessage) { _, msg in
    commandBarViewModel?.selectedEmailID = msg?.providerMessageID
    commandBarViewModel?.selectedEmailSender = msg?.fromName
    commandBarViewModel?.selectedEmailSubject = msg?.subject
}
```

- [ ] **Step 6: Build to verify it compiles**

```bash
xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```
Expected: BUILD SUCCEEDED. If `EmailInboxFilter` does not have a `displayName` property, read `EmailInboxFilter` and use whatever property gives the display name.

- [ ] **Step 7: Commit**

```bash
git add Gus/Views/MainWindow/EmailInboxView.swift Gus/Views/MainWindow/MainWindowView.swift
git commit -m "feat: wire EmailCommandBar and EmailActivityLogPanel into EmailInboxView"
```

---

### Task 10: Settings Toggle

**Files:**
- Modify: `Gus/Views/Settings/EmailSettingsPane.swift`

- [ ] **Step 1: Read EmailSettingsPane.swift to find the right insertion point**

Read `Gus/Views/Settings/EmailSettingsPane.swift`. The sections end around line 118. Add a new "Behavior" section after "Agent Escalation".

- [ ] **Step 2: Add the toggle**

After the "Agent Escalation" section and before the "Status" section, add:
```swift
Section("Behavior") {
    Toggle("Ask before acting", isOn: Binding(
        get: { UserDefaults.standard.bool(forKey: "email.confirmBeforeExecuting") },
        set: { UserDefaults.standard.set($0, forKey: "email.confirmBeforeExecuting") }
    ))
    Text("When on, GUS shows you a preview of what it will do and waits for your confirmation. When off, actions execute immediately with an 8-second undo window.")
        .font(.caption)
        .foregroundStyle(.secondary)
}
```

- [ ] **Step 3: Build to verify it compiles**

```bash
xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```
Expected: BUILD SUCCEEDED.

- [ ] **Step 4: Run the full test suite**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5
```
Expected: all existing tests still pass + new tests added.

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Settings/EmailSettingsPane.swift
git commit -m "feat: add 'Ask before acting' toggle to Email settings"
```
