# Unified Task Timeline Design

**Date:** 2026-03-15
**Status:** Approved
**Scope:** Replace split TaskChat/CouncilChannel/ActivityStream with a single unified timeline per task

## Problem

The current task experience is fragmented across three disconnected views:

1. **TaskChatView** — user-facing chat thread (TaskMessage in SwiftData)
2. **CouncilChannelView** — multi-agent debate arena (ChannelMessage on disk)
3. **ActivityStreamView** — execution timeline (ActivityLogEntry in memory)

Users cannot see the full story of a task in one place. Council debates are hidden behind a toggle. Personality assignments are buried in dev-only status messages. Artifact output paths are unclear. The intake flow lives in a separate view. The overall experience feels like a clunky OS app, not a modern collaborative workspace.

## Design Goals

- **One timeline per task** from creation to delivery — everything visible in a single scrollable thread
- **Personalities as first-class participants** — every message attributed to the personality that generated it, with avatar, name, and model badge
- **Progressive depth for council debates** — collapsed summary by default, expand to see proposals/critiques/votes, drill into full text
- **Rich artifact cards** — every file gets its own card with absolute path, file type icon, size, and Open/Reveal/Preview actions
- **Inline task creation** — type a task, land in the chat, questions happen inline, pipeline runs automatically
- **Enriched sidebar** — live status, progress bars, personality avatars, local vs cloud counts per task
- **Reply threading** — DM responses link back to the message they're replying to

## Architecture

### Data Model: Extended TaskMessage

All events flow through a single model: `TaskMessage` (SwiftData). New properties added with defaults for lightweight migration:

```swift
// Personality attribution
var personalityID: String = ""        // kebab-case ID
var personalityName: String = ""      // display name (denormalized)
var personalityEmoji: String = ""     // avatar emoji
var personalityCategory: String = ""  // PersonalityCategory.rawValue — must match enum

// Timeline structure
var timelineEventType: String = "text" // TimelineEventType enum raw value
var parentMessageID: UUID?            // for reply threading (soft ref — guard nil at render)
var councilSessionID: UUID?           // groups council events together
var expandedContent: String = ""      // full proposal/critique (progressive depth)
var isCollapsible: Bool = false       // true for council events, phase transitions

// Council metadata
var councilScore: Double = 0.0        // winning proposal score (e.g., 8.2)
var councilRoundCount: Int = 0        // how many debate rounds occurred

// Artifact enrichment
var artifactType: String = ""         // file, pdf, image, code, spreadsheet, html
var artifactFileSize: Int64 = 0       // bytes, captured at write time. 0 = unknown.
```

### TimelineEventType Enum

Replaces `TaskMessageType` for new messages. Old messages continue rendering via legacy type mapping.

**Rendering decision rule:** If `timelineEventType` is non-empty and not `"text"`, use `TimelineEventType`. Otherwise fall back to `messageTypeRaw` via legacy mapping.

**Legacy mapping table:**
- `TaskMessageType.text` → `TimelineEventType.text`
- `TaskMessageType.summary` → `TimelineEventType.summary`
- `TaskMessageType.question` → `TimelineEventType.question`
- `TaskMessageType.status` → `TimelineEventType.status`
- `TaskMessageType.artifact` → `TimelineEventType.artifact`
- `TaskMessageType.error` → `TimelineEventType.error`
- `TaskMessageType.plan` → `TimelineEventType.plan`
- `TaskMessageType.verification` → `TimelineEventType.verification`

Legacy `.artifact` messages with `artifactPathsData` but no `artifactType` render using `ArtifactCardView` with file size computed at render time (with "unknown" fallback if file is missing).

```swift
enum TimelineEventType: String, Codable, Sendable {
    // User interaction
    case userMessage          // user typed something
    case userReply            // reply to specific message (has parentMessageID)

    // Pipeline phases
    case phaseTransition      // centered divider: "Investigating...", "Executing..."
    case stepStart            // personality assigned to step
    case stepComplete         // step finished with output summary + artifacts
    case stepFailed           // step error with context

    // Council events (grouped by councilSessionID)
    case councilStart         // "Council assembled: 4 personalities"
    case councilProposal      // summary in content, full in expandedContent
    case councilCritique      // critique during debate rounds
    case councilVote          // vote result card
    case councilDecision      // winner summary line

    // Artifacts & output
    case artifact             // file with type/path/preview
    case verification         // step verification result

    // System
    case question             // needs user input (awaitingReply)
    case status               // transient progress note
    case error                // something went wrong

    // Legacy compatibility
    case text                 // plain text (maps from old .text)
    case summary              // maps from old .summary
    case plan                 // maps from old .plan
}
```

### What Gets Deleted

| Removed | Reason |
|---|---|
| `Views/MainWindow/CouncilChannelView.swift` | Council renders inline in timeline |
| `ViewModels/CouncilChannelViewModel.swift` | No separate polling needed |
| `Views/TaskIntake/ActivityStreamView.swift` | Activity events are TaskMessages |
| `Models/ActivityLogEntry.swift` | Replaced by TaskMessages |
| `Models/ChannelMessage.swift` | Council posts TaskMessages directly |
| `Services/ChannelService.swift` | No separate disk-based storage |
| `Models/AgentChannel.swift` | No longer needed without ChannelService |
| `Views/TaskIntake/QuestionFlowView.swift` | Questions happen inline in chat |
| `Views/TaskIntake/IntakeQuestionCard.swift` | Questions happen inline in chat |
| `Views/TaskIntake/IntakeProgressBar.swift` | Progress is the sidebar progress bar now |
| `Views/TaskIntake/AttachmentDropZone.swift` | Attachments handled in chat input |
| `Views/TaskIntake/ProjectPickerGrid.swift` | Project picker is part of new-task creation |
| `Views/TaskIntake/TaskSpecReviewCard.swift` | Spec review is inline in the timeline |
| Chat/Council toggle in TaskChatView | One unified stream |
| "Run Now" / "Queue for Later" separate UI | GUS decides and asks inline |

**Note:** `IntakeEngine` and `IntakeQuestion` model are **kept** — the engine still generates questions, but they are posted as `.question` TaskMessages in the chat instead of rendered in a separate view. `CompletedTaskDetailView.swift` is also kept as it serves the task review flow.

## UI Rendering

### Timeline Event Visual Treatment

| Event Type | Rendering |
|---|---|
| `.userMessage` / `.userReply` | Blue bubble, right-aligned. Replies show small "replying to" preview above. |
| `.question` | Orange-bordered card with inline reply field, pulsing dot if awaiting |
| `.councilDecision` | Purple highlight card — winner, score, one-line summary |
| `.stepStart` | Personality avatar + name + model badge + step title, full-width row |
| `.stepComplete` | Green left-border card with output summary + artifact chips |
| `.artifact` | File card with icon, filename, full path, size, personality, Open/Reveal/Preview buttons |
| `.councilProposal` | Personality avatar + summary + "Show full proposal" expander |
| `.councilCritique` | Indented, lighter styling, "Show full critique" expander |
| `.councilVote` | Grid of score cards per personality — collapsible |
| `.phaseTransition` | Centered divider line with phase icon and label |
| `.stepFailed` / `.error` | Red-bordered card with error context |
| `.status` | Small gray text, no card |
| `.verification` | Green/red/orange border based on pass/fail/warning |

### Progressive Depth for Council

**Collapsed (default in timeline):**
```
Council Decision — Research Scientist won (8.2/10)
4 personalities · 2 rounds · "Start with soil biology fundamentals"    [expand]
```

**Expanded (one click):**
- All proposals with 1-2 sentence summaries and scores
- Key debate moments (sharpest critiques)
- Vote result grid with per-category scores
- Each proposal/critique has "Show full" link

**Full depth (click "Show full"):**
- Complete text of that specific proposal or critique, inline

### Reply Threading

- `.userReply` messages show a "replying to" preview (first line of parent + personality avatar) above the message
- Appears at chronological position, not nested
- Parent message gets a "1 reply" link that scrolls to the reply

### Personality Identity

Every personality-attributed message shows:
- **Avatar** — emoji in colored circle (color by category)
- **Name** — e.g., "Research Scientist"
- **Model badge** — small pill: `llama3 local` or `gemini cloud`
- **Timestamp**

### Phase Dividers

Centered dividers separate pipeline phases:
```
──────── Investigating ────────
──────── Decomposing into 4 steps ────────
──────── Executing ────────
──────── Delivering ────────
```

## Enriched Sidebar

### Row Layout

Each task row shows:
- **Title** — bold if unread
- **Live status** — "Storyteller drafting...", "Council debating Round 2/3", "Waiting for reply", "Completed 2h ago"
- **Progress bar** — thin, step-based percentage (only during execution)
- **Personality avatars** — emoji circles for every personality involved
- **Local/cloud counter** — "3 local · 1 cloud" or "all local"

### Sections

Sidebar sections map from `TaskProgress` state:

1. **Needs Attention** — orange header. Any task with at least one `awaitingReply == true` message, regardless of progress state. Sorted by `replyDeadline` (nil last), then creation date.
2. **Active** — green header. Tasks where `progress` is `.investigating`, `.decomposing`, `.inProgress`, or `.delivering`, AND that are NOT in Needs Attention. Pulsing dot on tasks with a live pipeline in `activePipelines`.
3. **Queued** — gray header. Tasks where `progress == .fresh` (waiting for scheduler pickup) or `.awaitingReview` with no awaiting questions.
4. **Completed** — dimmed, collapsible. Tasks where `progress == .completed` or `.cancelled`. Sorted by completion date descending.

## Task Creation Flow

1. User types task description (sidebar "New Task" button, menu bar, or keyboard shortcut)
2. ProjectTask created immediately, chat thread opens
3. First message: `.phaseTransition` "Starting..." followed by GUS analyzing
4. If clarification needed: `.question` messages appear inline, user answers in chat
5. If no clarification needed: pipeline starts automatically. Council assembles, debate visible in timeline, steps execute.
6. User can leave at any time — pipeline continues. Returning shows full timeline, auto-scrolled to first unread.
7. For complex tasks, GUS asks inline: "This looks like a 2-hour job. Start now or queue for tonight?"

## Artifacts & Output Paths

### Artifact Cards

Every file the pipeline creates gets a `.artifact` message:
- **Icon by type** — PDF, image, code, spreadsheet, HTML, generic file
- **Filename** — bold
- **Full absolute path** — no ambiguity
- **Metadata** — file size, creating personality, step number
- **Actions** — Open File (`NSWorkspace.shared.open`), Reveal in Finder (`NSWorkspace.shared.activateFileViewerSelecting`), Preview (opens in the existing right-panel `FilePreviewView` via `selectedArtifactPath` binding in `TaskChatView`)

### Inline Previews

- **Images** — thumbnail (max 300px wide), click to expand
- **Code** — first 15 lines with syntax highlighting
- **Text/markdown** — first 200 chars with "Show more"
- **PDF** — card only, no inline preview

### Delivery Summary

When pipeline completes, a consolidated artifact list:
```
Task complete — 4 artifacts created:
  natural-fertilizers-guide.pdf     ~/Desktop/.../output/
  hero-image.jpg                     ~/Desktop/.../output/images/
  download-images.py                 ~/Desktop/.../output/scripts/
  research-notes.md                  ~/Desktop/.../output/
  [Open Output Folder]
```

### Output Path Convention

All task output goes to: `{projectFolder}/gus-output/{task-slug}/`

Task slug is kebab-cased task title. **Collision handling:** if the directory already exists, append `-{short-uuid}` (first 6 chars of task UUID) to the slug, e.g., `natural-fertilizers-article-a3f2c1/`. Subdirectories as needed (`images/`, `scripts/`, `drafts/`). Path shown in the first `.phaseTransition` message.

## New Files

| File | Purpose |
|---|---|
| `Views/Components/TimelineEventView.swift` | Renders all timeline event types |
| `Views/Components/ArtifactCardView.swift` | Artifact card with icon, path, actions |
| `Views/Components/CouncilBlockView.swift` | Collapsible council section with progressive depth |
| `Views/Components/PhaseTransitionView.swift` | Centered divider with phase icon |
| `Views/Components/PersonalityBadgeView.swift` | Avatar + name + model pill (reusable) |
| `Views/Components/ReplyPreviewView.swift` | "Replying to" card for threaded replies |
| `Views/Components/TaskSidebarRowView.swift` | Enriched sidebar row |
| `Views/Components/InlineImagePreview.swift` | Thumbnail preview for image artifacts |
| `Models/TimelineEventType.swift` | New enum |

## Modified Files

| File | Changes |
|---|---|
| `TaskMessage.swift` | Add personality, timeline, threading, artifact properties with defaults |
| `TaskChatView.swift` | Replace message list with timeline renderer, kill toggle, add quick-create, add unread pill |
| `TaskChatViewModel.swift` | Rebuild sidebar sections, live status, personality avatars, local/cloud counting, `createTaskAndOpenChat()` |
| `AgentPipeline.swift` | `postMessage()` extended with personality info, event types, council session ID, expanded content. Output to `gus-output/{slug}/`. |
| `CouncilOrchestrator.swift` | Remove `channelService` dependency. New init: `init(registry:votingEngine:modelContext:)`. Store `ModelContext` as property so all phase methods can post TaskMessages directly. Remove all `channelService.post()` calls, replace with `TaskMessage` inserts using new timeline event types. |
| `AgentScheduler.swift` | Wire task creation to open chat immediately, remove separate intake trigger |
| `GusApp.swift` | Remove `ChannelService` and `AgentChannel` construction (lines ~128-149). Update `CouncilOrchestrator` init to new signature. |
| `ChatMessageView.swift` | Thin wrapper delegating to TimelineEventView for backward compat. Legacy messages with `artifactPathsData` on `.text` type also render via `ArtifactCardView`. |

## Unread & Scroll Behavior

- `AgentPipeline.postMessage()` sets `isRead = false` on all new messages by default.
- When `TaskChatViewModel.loadMessages(taskID:)` is called (user opens a chat), it records the count of `isRead == false` messages, scrolls to the first unread, and then marks all as read.
- If the user is currently viewing a task chat when new messages arrive, messages are marked read immediately (they're on screen).
- The "X new messages" pill appears when unread messages exist below the current scroll position. Tapping it scrolls to the first unread.

## Migration

All new TaskMessage properties have defaults (`""`, `0`, `0.0`, `false`, `nil`). SwiftData lightweight migration handles it with zero data loss. Existing messages render via legacy type mapping (see "Rendering decision rule" above). New messages get full treatment.
