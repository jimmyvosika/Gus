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
var personalityCategory: String = ""  // ideation/engineering/research/etc.

// Timeline structure
var timelineEventType: String = "text" // TimelineEventType enum raw value
var parentMessageID: UUID?            // for reply threading
var councilSessionID: UUID?           // groups council events together
var expandedContent: String = ""      // full proposal/critique (progressive depth)
var isCollapsible: Bool = false       // true for council events, phase transitions

// Artifact enrichment
var artifactType: String = ""         // file, pdf, image, code, spreadsheet, html
```

### TimelineEventType Enum

Replaces `TaskMessageType` for new messages. Old messages continue rendering via legacy type mapping.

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
| `CouncilChannelView.swift` | Council renders inline in timeline |
| `CouncilChannelViewModel.swift` | No separate polling needed |
| `ActivityStreamView.swift` | Activity events are TaskMessages |
| `ActivityLogEntry.swift` | Replaced by TaskMessages |
| `ChannelMessage.swift` | Council posts TaskMessages directly |
| `ChannelService.swift` | No separate disk-based storage |
| Chat/Council toggle | One unified stream |
| Separate TaskIntakeView Q&A | Questions happen inline in chat |
| "Run Now" / "Queue for Later" separate UI | GUS decides and asks inline |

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

1. **Needs Attention** — orange header, tasks with `awaitingReply`, sorted by deadline then age
2. **Active** — green header, pipeline running or council debating, pulsing dot on executing tasks
3. **Queued** — gray header, scheduled for later
4. **Completed** — dimmed, sorted by completion date, collapsible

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
- **Actions** — Open File, Reveal in Finder, Preview (right panel)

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

Task slug is kebab-cased task title. Subdirectories as needed (`images/`, `scripts/`, `drafts/`). Path shown in the first `.phaseTransition` message.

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
| `CouncilOrchestrator.swift` | Post TaskMessages instead of ChannelMessages |
| `AgentScheduler.swift` | Wire task creation to open chat immediately, remove separate intake trigger |
| `ChatMessageView.swift` | Thin wrapper delegating to TimelineEventView for backward compat |

## Migration

All new TaskMessage properties have defaults. SwiftData lightweight migration handles it with zero data loss. Existing messages render via legacy type mapping. New messages get full treatment.
