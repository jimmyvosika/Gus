# Exchange Inbox Overhaul — Design Spec
**Date:** 2026-03-18
**Status:** Approved

---

## Overview

GUS currently shows a hardcoded set of AI-derived smart filters in the sidebar (`EmailInboxFilter` static enum). Real Exchange folders exist in SwiftData (`EmailFolder`) but are never rendered. Messages have `serverFolderID` but folder-based navigation is unused. This overhaul makes GUS look and feel like Outlook — with GUS's own flair on top.

---

## Design Decisions

| Decision | Choice |
|---|---|
| Sidebar layout | GUS smart filter chips at top, Exchange folder tree below |
| GUS filters | Fully configurable — `GUSEmailFilter` @Model, user can add/remove |
| Exchange folder click | Show exact server folder contents (`serverFolderID == folder.folderID`) — no GUS overlay |
| Exchange folder display | Nested tree respecting `parentFolderID`, just like Outlook |
| Drag to Exchange folder | IMAP move + 8-second undo toast |
| Drag to GUS chip | Learning sheet: 3 preset options + free-text GUS command input |
| markAsJunk fix | Resolve via `wellKnownFolderID(accountID:wellKnownName:"junkemail")`, show error toast on failure |

---

## Architecture

### New Model: `GUSEmailFilter` (@Model)

Replaces the hardcoded `EmailInboxFilter` enum. Stored in SwiftData so filters are configurable.

```swift
@Model final class GUSEmailFilter {
    var id: UUID = UUID()
    var name: String = ""           // "Inbox", "Newsletters", etc.
    var icon: String = ""           // SF Symbol name or emoji
    var colorHex: String = ""       // tint color, e.g. "#4A8FFF"
    var filterType: String = ""     // "wellKnown" | "gusCategory" | "unread" | "starred"
    var categoryRaw: String = ""    // GusEmailCategory rawValue, if filterType == "gusCategory"
    var sortOrder: Int = 0
    var isBuiltIn: Bool = false     // built-ins can be hidden but not deleted
}
```

**Default filters (seeded on first launch):**
| name | filterType | categoryRaw | colorHex |
|---|---|---|---|
| Inbox | wellKnown | — | #4A8FFF |
| Newsletters | gusCategory | newsletters | #FF9632 |
| Orders | gusCategory | orders | #50C864 |
| Starred | starred | — | #FFD032 |

### New View: `EmailFolderTreeView`

Recursive SwiftUI view. Renders `EmailFolder` records as a nested tree.

- Reads from SwiftData — `@Query` filtered by `accountID`
- Top-level nodes: `parentFolderID == ""`
- Children: `parentFolderID == folder.folderID`
- Each node: expand/collapse chevron (if has children), folder icon, display name, unread count badge
- Drop target: accepts `EmailMessageTransferable` — triggers IMAP move

### Modified View: `EmailSidebarView`

**Top section — "Smart Filters":**
- Reads `[GUSEmailFilter]` from SwiftData sorted by `sortOrder`
- Renders as a wrapping chip grid (colored pill buttons)
- Active chip highlighted with full border + brighter text
- "+ Add" chip opens `GUSFilterPickerSheet` (picker of available GUS categories to add)
- Each chip: `.dropDestination(for: EmailMessageTransferable.self)` → triggers `EmailDragLearnSheet`

**Bottom section — "Outlook Folders":**
- `EmailFolderTreeView` for the selected account

### Modified ViewModel: `EmailInboxViewModel`

Add a `selectedFolder: EmailFolder?` property alongside the existing `selectedFilter: String`.

When `selectedFolder` is non-nil:
- Fetch `EmailMessage` where `serverFolderID == selectedFolder.folderID`
- Clear `selectedFilter`

When `selectedFilter` is set:
- Clear `selectedFolder`
- Existing GUS category logic unchanged

### New View: `EmailDragLearnSheet`

Shown as a `.sheet` or inline overlay when an email is dropped on a GUS chip.

**Content:**
- Header: "You moved '\(message.subject)' to \(filter.name)"
- Sub: "I didn't have \(message.fromName) tagged as \(filter.name). What should I do in the future?"
- Option A: "Always tag \(sender) as \(filter.name)" → creates `EmailFilterRule` with `senderDomain` + `action: .label` + `targetLabel: filter.name`
- Option B: "Just this one time" → no rule, applies `gusCategoryRaw` only to this message
- Option C: "Tag as \(filter.name) AND move to folder…" → shows folder picker, then creates rule + IMAP move
- GUS command input field (blue-tinted, ✦ icon) → free-text routed through `EmailCommandInterpreter`
- Cancel: dismisses, no action

### markAsJunk Fix

In `EmailSyncService.confirmJunk(message:)`:
1. Call `folderService.wellKnownFolderID(accountID: message.accountID, wellKnownName: "junkemail")`
2. If found → `pushMove(message:destinationFolderID:)`
3. If not found → post a `NotificationCenter` notification that `EmailInboxView` observes to show an error toast: "Couldn't find Junk folder — check your account sync"

---

## Drag & Drop

### `EmailMessageTransferable`

A `Transferable` struct wrapping `providerMessageID: String` for use with SwiftUI drag/drop.

### Drag source: `EmailMessageRow`

Add `.draggable(EmailMessageTransferable(id: message.providerMessageID))`.

### Drop target: Exchange folder nodes (`EmailFolderTreeView`)

`.dropDestination(for: EmailMessageTransferable.self) { items, _ in viewModel.moveMessage(id: items[0].id, toFolder: folder) }`

Execution: calls `EmailSyncService.pushMove(message:destinationFolderID:)` → undo toast with 8-second window.

### Drop target: GUS chip

`.dropDestination(for: EmailMessageTransferable.self) { items, _ in showLearnSheet(messageID: items[0].id, filter: filter) }`

Opens `EmailDragLearnSheet`.

---

## Integration Points

| Existing | Used by | Notes |
|---|---|---|
| `EmailFolder` (@Model) | `EmailFolderTreeView` | `folderID`, `parentFolderID`, `displayName`, `unreadCount` |
| `EmailMessage.serverFolderID` | `EmailInboxViewModel` folder fetch | Already populated by sync |
| `EmailFolderService.wellKnownFolderID()` | markAsJunk fix | Exists at line 91 of `EmailFolderService.swift` |
| `EmailSyncService.pushMove()` | Drag-to-folder, markAsJunk | Existing IMAP move |
| `EmailFilterRule` (@Model) | `EmailDragLearnSheet` "always" option | Creates rule via existing model |
| `EmailCommandInterpreter` | `EmailDragLearnSheet` free-text input | Reuses command bar interpreter |
| `EmailCommandBar` toast | Drag-to-folder undo | Same 8-second undo pattern |

---

## Files to Create

| File | Purpose |
|---|---|
| `Gus/Models/GUSEmailFilter.swift` | @Model for configurable smart filters |
| `Gus/Views/Components/EmailFolderTreeView.swift` | Recursive nested Exchange folder tree |
| `Gus/Views/Components/EmailDragLearnSheet.swift` | Learning sheet for drag-to-GUS-chip |
| `Gus/Models/EmailMessageTransferable.swift` | Transferable wrapper for drag/drop |

## Files to Modify

| File | Change |
|---|---|
| `Gus/Views/Components/EmailSidebarView.swift` | Replace static filter list with chip grid + `EmailFolderTreeView` |
| `Gus/ViewModels/EmailInboxViewModel.swift` | Add `selectedFolder`, folder-based message fetch, filter seeding |
| `Gus/Views/Email/EmailMessageRow.swift` (or equivalent) | Add `.draggable()` |
| `Gus/Services/EmailSyncService.swift` | Fix `confirmJunk` to resolve folder ID properly |
| `Gus/GusApp.swift` | Seed default `GUSEmailFilter` records on first launch |

---

## Out of Scope

- Gmail folder tree (Gmail uses labels, not folders — deferred)
- Multi-account folder tree (single active account only for now)
- GUS filter reordering UI (drag-to-reorder chips)
- Folder creation from within GUS
