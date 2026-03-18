# Email Command Bar — Design Spec
**Date:** 2026-03-18
**Status:** Approved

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
| `EmailIntent` | Enum with cases for every action type. The single return type from the interpreter. |
| `EmailCommandInterpreter` | Service. Takes context + raw command → calls `OllamaService` with an execution-category agent role → parses response → returns `EmailIntent`. No Claude API involved. |
| `EmailActionExecutor` | Service. Takes `EmailIntent` → executes via existing email sync/IMAP layer → returns `EmailActionResult`. |
| `EmailActionLedger` | SwiftData `@Model` + service. Records every action GUS takes on email. Queryable — the command bar reads from it for inline "why did this happen?" answers. |
| `EmailCommandBarViewModel` | Thin `@Observable` coordinator. Builds context → calls interpreter → optionally shows clarify question or confirm preview → calls executor → writes to ledger → fires toast. |
| `EmailCommandBar` | SwiftUI view. Persistent at the bottom of the inbox. Context chip + input field + inline response area above it. |

---

## Data Model

### `EmailActionRecord` (@Model)
```swift
var id: UUID
var timestamp: Date
var actionType: String              // "bulkMove" | "delete" | "unsubscribe" | "createRule" | "search" | "createTask"
var affectedEmailIDsData: String    // JSON [String]
var triggerDescription: String      // "You said: 'delete all newsletters'"
var ruleID: UUID?                   // set if action created or was triggered by a rule
var modelID: String                 // which local model interpreted the command
var summary: String                 // "Moved 11 to Junk · kept 1 · unsubscribed from 2"
var canUndo: Bool
var undoDeadline: Date?             // nil after window passes or non-undoable action
var undoExecuted: Bool
var folderContext: String           // folder active when command was issued
```

### `EmailCommandResponse` (struct, in-memory only)
```swift
struct EmailCommandResponse {
    let intent: EmailIntent
    let summary: String
    let ledgerAnswer: String?           // non-nil when answering a history query
    let ledgerRecordIDs: [UUID]         // which log entries support the answer
    let followUpQuestion: String?       // non-nil when intent is .clarify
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
    let recentLedgerEntries: [EmailActionRecord]   // last 5
}
```

### `EmailIntent` (enum)
```swift
enum EmailIntent {
    case bulkAction(emailIDs: [String], action: BulkEmailAction)
    case unsubscribe(emailIDs: [String])
    case createRule(spec: EmailRuleSpec)
    case search(naturalLanguageQuery: String)
    case historyQuery(filter: String)
    case createTask(emailID: String, suggestedTitle: String)
    case keepEmail(emailID: String, preference: KeepPreference)
    case clarify(question: String, options: [String])
}

enum BulkEmailAction { case moveToFolder(String), delete, archive, markRead }
enum KeepPreference { case alwaysInbox, summarizeIfRelevant, moveToFolder(String) }
```

### `EmailRuleSpec` (struct)
```swift
struct EmailRuleSpec {
    let senderPattern: String?
    let subjectPattern: String?
    let action: BulkEmailAction
    let humanDescription: String    // "Emails from amazon.com with 'sign in' in subject → Junk"
}
```

---

## UI Layout

### EmailCommandBar (bottom of inbox)
- **Context chip** — shows active folder + selected email sender (e.g., "📥 Inbox · Emily selected"). Updates automatically on folder/selection changes.
- **Input field** — full-width, placeholder: "Triage, search, or ask anything about your email…"
- **Send button** — triggers `viewModel.submit()`
- **Inline response area** — appears above the input row when GUS has something to say: action previews, clarifying questions with tap-to-answer options, history query answers with "see in log →" link
- **Toast** — slides up from bottom-right on execution. Shows summary + Undo button. 8-second progress bar. Disappears automatically.

### Activity Log Panel
- Slides in from the right edge of the email view (not a modal)
- Triggered by "see in log →" link in a history query response, or via a dedicated log button
- Header with close button
- Filter chips: All / Moves / Rules / Deleted / Unsubscribed
- Each entry shows: action badge (color-coded), timestamp, human-readable summary, the trigger command that caused it (in italics), and which local model ran it
- Entries related to the current inline answer are highlighted in blue

---

## Interaction Flows

### Bulk triage
1. User types "clean this up, Emily's email stays"
2. ViewModel builds `EmailCommandContext` (Inbox, Emily selected, last 5 ledger entries)
3. `EmailCommandInterpreter` → local model → returns `.bulkAction` + `.keepEmail` intents
4. If "ask before acting" off → `EmailActionExecutor` runs immediately → toast fires
5. If "ask before acting" on → action preview shown inline → user taps "Do it" → executor runs

### Clarifying question
1. User types "unsubscribe from all except this one"
2. Interpreter returns `.clarify(question: "Should TechCrunch always land in inbox or...", options: [...])`
3. ViewModel shows question + tap options inline — no execution yet
4. User taps an option → ViewModel resubmits with enriched context → executor runs

### History query
1. User types "why am I not getting Amazon sign-in codes?"
2. Interpreter returns `.historyQuery(filter: "amazon sign-in")`
3. ViewModel queries `EmailActionLedger` → builds `ledgerAnswer` string + `ledgerRecordIDs`
4. Response shown inline: explanation + "See 4 affected emails in log →"
5. Tapping the link opens the activity log panel filtered to those entries

### Natural language search
1. User types "find the email from Emily with company documents"
2. Interpreter returns `.search(naturalLanguageQuery: "Emily company documents")`
3. ViewModel passes query to existing email search layer → selects matching message in list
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

- **`OllamaService`** — used by `EmailCommandInterpreter` for local model calls; execution-category agent role selected
- **Existing email sync/IMAP layer** — called by `EmailActionExecutor` for moves, deletes, unsubscribes
- **Existing `EmailRules` model** — `createRule` intent writes a new rule here
- **Existing `GUSTask` model** — `createTask` intent creates a task in the standard task system
- **`EmailActionLedger`** — new SwiftData model; read by command bar for context, written by executor after every action

---

## Out of Scope (deferred)

- **Proactive backend service** — monitoring incoming email for action items and surfacing them without the user asking. Flagged as high priority for a future phase.
- Bulk rule editing UI
- Multi-account support in the command bar
