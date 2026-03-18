# Email Command Bar — Design Spec
**Date:** 2026-03-18
**Status:** Approved (v2 — post spec review)

---

## Overview

A persistent natural language command bar at the bottom of the GUS email inbox. Context-aware (knows which folder and email are selected), multi-purpose (triage, search, task creation, history queries), and powered entirely by on-device local models — no API cost.

Default behavior: execute immediately and show a toast with an 8-second undo window. A Settings toggle lets cautious users flip to "ask before acting."

---

## Architecture

Seven focused components:

| Component | Role |
|---|---|
| `EmailCommandContext` | Struct capturing current state: folder name, email count, selected email ID/sender/subject, last 5 ledger entries. Assembled by the ViewModel before every interpreter call. |
| `EmailCommandIntent` | Enum with cases for every action type. The single return type from the interpreter. ⚠️ Named `EmailCommandIntent` — not `EmailIntent`, which already exists in `ThreatEnums.swift` as a threat-classification type. |
| `EmailCommandInterpreter` | Service. Takes context + raw command → calls `OllamaService` with an execution-category agent role → parses structured JSON response → returns `[EmailCommandIntent]`. No Claude API involved. |
| `EmailActionExecutor` | Service. Takes `[EmailCommandIntent]` → executes via existing email sync/IMAP layer → returns `EmailActionResult`. |
| `EmailActionLedger` | SwiftData `@Model` + service. Records every action GUS takes on email. Queryable — the command bar reads from it for inline "why did this happen?" answers. |
| `EmailCommandBarViewModel` | Thin `@Observable` coordinator. Builds context → calls interpreter → optionally shows clarify question or confirm preview → calls executor → writes to ledger → fires toast. |
| `EmailCommandBar` | SwiftUI view. Persistent at the bottom of the inbox. Context chip + input field + inline response area above it. |

---

## Data Model

### `EmailActionRecord` (@Model)
All properties have defaults for SwiftData lightweight migration compatibility.
```swift
var id: UUID = UUID()
var timestamp: Date = Date()
var actionType: String = ""             // "bulkMove" | "delete" | "unsubscribe" | "createRule" | "search" | "createTask"
var affectedEmailIDsData: String = "[]" // JSON [String]
var originalFolderID: String = ""       // stored for move undo; empty if not applicable
var triggerDescription: String = ""     // "You said: 'delete all newsletters'"
var ruleID: UUID? = nil                 // set if action created or was triggered by a rule
var modelID: String = ""                // which local model interpreted the command
var summary: String = ""                // "Moved 11 to Junk · kept 1 · unsubscribed from 2"
var canUndo: Bool = false
var undoDeadline: Date? = nil           // nil after window passes or non-undoable action
var undoExecuted: Bool = false
var folderContext: String = ""          // folder active when command was issued
```

**Undo behavior by action type:**
| Action | `canUndo` | Undo operation |
|---|---|---|
| `bulkMove` | `true` | Reverse move using `originalFolderID` |
| `delete` (trash) | `true` | Restore from trash folder |
| `permanentDelete` | `false` | Not reversible |
| `createRule` | `true` | Delete the created `EmailFilterRule` by `ruleID` |
| `unsubscribe` | `false` | Not reversible (HTTP POST already sent) |
| `createTask` | `true` | Delete the created `WorkItem` |
| `archive` | `true` | Reverse move using `originalFolderID` |

### `EmailCommandResponse` (struct, in-memory only)
```swift
struct EmailCommandResponse {
    let intents: [EmailCommandIntent]       // supports compound operations (e.g., move + keep)
    let summary: String
    let ledgerAnswer: String?               // non-nil when answering a history query
    let ledgerRecordIDs: [UUID]             // which log entries support the answer
    let followUpQuestion: String?           // non-nil when intents contains .clarify
}
```

### `EmailCommandContext` (struct)
```swift
struct EmailCommandContext {
    let folderName: String
    let folderEmailCount: Int
    let selectedEmailID: String?
    let selectedEmailSender: String?
    let selectedEmailSubject: String?
    let recentLedgerEntries: [EmailActionRecord]    // last 5
}
```

### `EmailCommandIntent` (enum)
⚠️ Named `EmailCommandIntent` to avoid collision with `EmailIntent` in `ThreatEnums.swift`.
```swift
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

enum BulkEmailAction { case moveToFolder(name: String), delete, permanentDelete, archive, markRead }
enum KeepPreference { case alwaysInbox, summarizeIfRelevant, moveToFolder(name: String) }
```

### `EmailRuleSpec` (struct)
Maps to `EmailFilterRule` (not `EmailAutoRule` — `EmailFilterRule` supports subject patterns and maps to `EmailFilterAction`).
```swift
struct EmailRuleSpec {
    let fromPattern: String?            // maps to EmailFilterRule.fromPattern (SQL LIKE, e.g. "%amazon.com%")
    let senderDomain: String?           // maps to EmailFilterRule.senderDomain (exact domain match)
    let subjectPattern: String?         // maps to EmailFilterRule.subjectPattern (SQL LIKE)
    let actionType: EmailFilterAction   // uses existing EmailFilterAction enum directly
    let targetLabel: String             // maps to EmailFilterRule.targetLabel for move/label actions
    let humanDescription: String        // "Emails from amazon.com with 'sign in' in subject → Junk"
}
```

---

## Interpreter Prompt Contract

`EmailCommandInterpreter` instructs the local model to respond **only** with a JSON array. Example schema:

```json
[
  { "intent": "bulkAction", "emailIDs": ["id1","id2"], "action": "moveToFolder", "folder": "Archive", "excludeIDs": [] },
  { "intent": "keepEmail", "emailID": "id3", "preference": "alwaysInbox" }
]
```

The interpreter validates the response, strips markdown fences, then decodes with `JSONDecoder`. On parse failure it returns `[.clarify(question: "I didn't understand that — could you rephrase?", options: [])]`. The `EmailCommandContext` (folder name, selected email metadata, last 5 ledger entries) is injected into the system prompt so the model has full situational awareness.

---

## Folder ID Resolution

`BulkEmailAction.moveToFolder(name:)` carries a display name (e.g., `"Junk"`). Before executing, `EmailActionExecutor` resolves the name to a server folder ID by calling `EmailFolderService.foldersForAccount(_:)` and matching `.first(where: { $0.displayName.lowercased() == name.lowercased() })`. If no match is found, the executor returns an `.error("Unknown folder: Junk")` result and no action is taken. (`EmailFolderService.folderID(forName:accountID:)` does not currently exist and should not be added — the inline filter is sufficient.)

---

## Unsubscribe Implementation

No unsubscribe method exists on `EmailProviderProtocol`. The executor implements it directly:
1. Load `EmailMessage` for each affected ID, read `unsubscribeURL`
2. If URL is an `https://` endpoint → send `URLSession` POST (List-Unsubscribe-Post)
3. If URL is a `mailto:` → send a blank email via the existing compose service
4. If `unsubscribeURL` is empty → mark `canUndo = false`, log a warning; do not attempt
5. Record result in ledger with `canUndo = false` (HTTP POST cannot be reversed)

---

## Search Scope

Natural language search is scoped to **local SwiftData** for this phase — no provider-side IMAP search. The interpreter extracts keywords from the query; the ViewModel builds a SwiftData `FetchDescriptor` with a predicate filtering `EmailMessage` on sender, subject, and body snippet. Full provider-side search is deferred.

---

## UI Layout

### EmailCommandBar (bottom of inbox)
- **Context chip** — shows active folder + selected email sender (e.g., "📥 Inbox · Emily selected"). Updates automatically on folder/selection changes.
- **Input field** — full-width, placeholder: "Triage, search, or ask anything about your email…"
- **Send button** — triggers `viewModel.submit()`
- **Inline response area** — appears above the input row when GUS has something to say: action previews, clarifying questions with tap-to-answer options, history query answers with "see in log →" link
- **Toast** — slides up from bottom-right on execution. Shows summary + Undo button. 8-second progress bar. Disappears automatically.

### Activity Log Panel
- Implemented as a custom `ZStack` overlay with offset animation — no native macOS equivalent. Slides in from the right edge of the email view on demand (not a modal, not a sheet).
- Triggered by "see in log →" link in a history query response
- Header with close button
- Filter chips: All / Moves / Rules / Deleted / Unsubscribed
- Each entry shows: action badge (color-coded), timestamp, human-readable summary, the trigger command that caused it (italics), which local model ran it
- Entries related to the current inline answer are highlighted in blue

---

## Interaction Flows

### Bulk triage
1. User types "clean this up, Emily's email stays"
2. ViewModel builds `EmailCommandContext`
3. `EmailCommandInterpreter` → local model → JSON parsed → returns `[.bulkAction(..., excludeIDs: [emilyID]), .keepEmail(emilyID, .alwaysInbox)]`
4. If "ask before acting" off → `EmailActionExecutor` runs immediately → toast fires
5. If "ask before acting" on → action preview shown inline → user taps "Do it" → executor runs

### Clarifying question
1. User types "unsubscribe from all except this one"
2. Interpreter returns `[.clarify(question: "Should TechCrunch always land in inbox or...", options: [...])]`
3. ViewModel shows question + tap options inline — no execution yet
4. User taps option → ViewModel resubmits with enriched context → executor runs

### History query
1. User types "why am I not getting Amazon sign-in codes?"
2. Interpreter returns `[.historyQuery(filter: "amazon sign-in")]`
3. ViewModel queries `EmailActionLedger` → builds `ledgerAnswer` + `ledgerRecordIDs`
4. Response shown inline: explanation + "See 4 affected emails in log →"
5. Tapping link opens activity log panel filtered to those entries

### Natural language search
1. User types "find the email from Emily with company documents"
2. Interpreter returns `[.search(naturalLanguageQuery: "Emily company documents")]`
3. ViewModel extracts keywords → builds SwiftData `FetchDescriptor` predicate → selects matching message
4. GUS confirms inline: "Found 1 match — selected above."

---

## Settings

**"Ask before acting" toggle**
- Location: Settings → Email → Behavior
- `UserDefaults` key: `email.confirmBeforeExecuting`
- Default: `false` (just do it)
- When on: ViewModel shows action preview and waits for explicit "Do it" tap

Undo window is fixed at 8 seconds and not user-configurable.

---

## Integration Points

| Existing | Used by | Notes |
|---|---|---|
| `OllamaService.generate()` | `EmailCommandInterpreter` | Execution-category agent role; JSON output contract enforced via system prompt |
| `EmailProviderProtocol` (move, delete, markRead) | `EmailActionExecutor` | Folder ID resolved via `EmailFolderService` before calling |
| `EmailFilterRule` (@Model) | `EmailActionExecutor` (createRule) | `EmailRuleSpec` maps directly to `EmailFilterRule` fields |
| `WorkItem` (@Model) | `EmailActionExecutor` (createTask) | Not `GUSTask` — `WorkItem` is the correct model |
| `EmailFolderService` | `EmailActionExecutor` | Resolves folder display name → server ID |

---

## Out of Scope (deferred)

- **Proactive backend service** — monitoring incoming email for action items and surfacing them without the user asking. High priority for a future phase.
- Provider-side IMAP search
- Bulk rule editing UI
- Multi-account support in the command bar
