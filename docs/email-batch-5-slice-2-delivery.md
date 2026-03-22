# Batch 5 — Read / Triage Checkpoint (merged as such, not Slice 2)

> **Scope correction (2026-03-22):** This branch (`stew/gus/5245b29e`) was **merged to `main` as a Batch 5 *read/triage* checkpoint**. It does **not** complete **Batch 5 Slice 2: Command bar + reading flow cohesion**.  
> **Slice 2 remains pending** — see [`email-batch-5-slice-2-pending.md`](email-batch-5-slice-2-pending.md) and [`GUS_BATCH5_SLICE2_VERIFICATION.md`](../GUS_BATCH5_SLICE2_VERIFICATION.md).

**Checkpoint branch:** `stew/gus/5245b29e`  
**Primary feature commit:** `b40974b` — feat(email): improve triage context clarity and read-state visibility (batch5)  
**Supporting stack:** M1–M4 milestones (`84998ba` … `1471664`, `39c1cee`)

---

## What this checkpoint actually ships

| # | Theme | Behavior | Files |
|---|--------|----------|-------|
| 1 | **Triage context** (list selection) | `triageSummary`, `triageSelectionCount`, `triageUnreadCount`, `triageActionsAvailable`; **triage context chip** in `EmailInboxView` with quick actions | `EmailInboxViewModel.swift`, `EmailInboxView.swift` |
| 2 | **Single vs multi-select / read mix** | `triageTargetMessages`; `triageReadActionIsMarkRead` → “Mark read” vs “Mark unread”; summary strings for all read / all unread / mixed | `EmailInboxViewModel.swift` |
| 3 | **Reading / detail header** | Read–Unread capsule in `EmailMessageDetailView` from `displayedMessage.isRead` (thread sub-selection) | `EmailMessageDetailView.swift` |
| 4 | **List ↔ detail continuity** | Chip actions (read toggle, archive, delete, clear selection); `advanceFocusAfterRemoval`; `toggleTriageReadState` + M2b consistency | `EmailInboxViewModel.swift`, `EmailInboxView.swift` |

**Explicitly out of scope for this checkpoint**

- No changes to **`EmailCommandBar.swift`** or **`EmailCommandBarViewModel.swift`**.
- Command-bar relevance, command-scope copy, and **reading ↔ command bar** cohesion are **not** implemented here.

---

## Supporting commits (same branch)

- `84998ba` M1: detail header/context alignment  
- `1a78df2` M2: read–unread direct triage semantics  
- `39c1cee` M2b: list read-state refresh after direct triage  
- `347be7f` M3a: list-detail focus stabilization  
- `ac84180` / `61d573e` M4a: selected-active state clarity  
- `1471664` M3b: deterministic focus after triage removal  

---

## Verification (focused)

Recommended before relying on this doc:

| Command | Notes |
|---------|--------|
| `xcodebuild build -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -quiet` | Build |
| `xcodebuild test … -only-testing:GusTests/EmailTriageReadUnreadConsistencyTests` | Triage contracts |
| `xcodebuild test … -only-testing:GusTests/EmailSelectedActiveStateClarityTests` | Focus / active state |
| `xcodebuild test … -only-testing:GusTests/EmailDetailHeaderConsistencyTests` | Detail header |

Full `GusTests` run recommended before release.

---

## Related docs

- Canonical milestone narrative: [`email-batch-5-read-triage-delivery-report.md`](email-batch-5-read-triage-delivery-report.md) (updated with merge pointer).  
- Slice 2 backlog: [`email-batch-5-slice-2-pending.md`](email-batch-5-slice-2-pending.md).  
- Verification write-up: [`GUS_BATCH5_SLICE2_VERIFICATION.md`](../GUS_BATCH5_SLICE2_VERIFICATION.md).

---

## Merge note

**Merged to `main` as:** Batch 5 read/triage checkpoint — **not** “Slice 2 complete.”
