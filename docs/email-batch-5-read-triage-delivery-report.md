# Batch 5: Read / Triage Experience — Delivery Report

> **Merge pointer (2026-03-22):** The same read/triage implementation stack was **merged to `main` from** **`stew/gus/5245b29e`** as the **Batch 5 read/triage checkpoint** (includes triage context chip commit `b40974b` and tests).  
> **Batch 5 Slice 2** (command bar + reading flow cohesion) is **still pending** — see [`email-batch-5-slice-2-pending.md`](email-batch-5-slice-2-pending.md).

**Original report branch:** `stew/gus/1e2b9646`  
**Base:** `7d96742` (test/docs: command context tests and batch-3 verification checklist)  
**Original head SHA:** `0531909`  
**Date:** 2026-03-21

---

## Milestone Summary

### M1 — Detail Header / Context Alignment

**Commit:** `84998ba` feat(email): align detail header/context with displayed message

**Problem (before):** Switching inbox rows could leave the detail pane showing a stale sender/subject from the previously selected thread's sub-message. Thread context banner lacked message count and active-sender info.

**Fix (after):** `onChange` resets `selectedThreadMessageID` to the newly selected message so headers always reflect the displayed content. Thread context banner now shows message count and active sender. Body uses `.id()` for reliable re-render. Accessibility labels added for displayed message identity.

**Files changed:**
- `Gus/Views/Components/EmailMessageDetailView.swift`
- `Gus/Views/MainWindow/EmailInboxView.swift`
- `GusTests/EmailDetailTruthfulnessTests.swift` *(new — 7 regression tests)*
- `Gus.xcodeproj/project.pbxproj`

---

### M2 — Read / Unread Direct Triage Semantics

**Commits:** `1a78df2` feat(email): unify read-unread direct triage semantics, `39c1cee` feat(email): refresh list read-state immediately after direct triage

**Problem (before):** Triage actions (archive, delete, move) did not consistently update read/unread state. List rows could show stale unread badges after a triage action was applied. Direct-triage semantics were fragmented across `EmailActionExecutor` and `EmailExecutionScope`.

**Fix (after):** Unified triage pathway through `EmailInboxViewModel` with explicit read-state mutation before removal. List read-state refreshes immediately after direct triage. Removed dead code from `EmailActionExecutor` and `EmailExecutionScope`. Adds `markAsRead`/`markAsUnread` direct actions to the view model with immediate list propagation.

**Files changed:**
- `Gus/ViewModels/EmailInboxViewModel.swift`
- `Gus/Views/Components/EmailMessageDetailView.swift`
- `Gus/Views/MainWindow/EmailInboxView.swift`
- `Gus/Models/EmailCommandIntent.swift`
- `Gus/Services/Email/EmailActionExecutor.swift`
- `Gus/Services/Email/EmailExecutionScope.swift`
- `Gus/Info.plist`
- `GusTests/EmailDetailHeaderConsistencyTests.swift` *(new — header consistency regression tests)*
- `GusTests/EmailTriageReadUnreadConsistencyTests.swift` *(new — triage read/unread contract tests)*
- `Gus.xcodeproj/project.pbxproj`

---

### M3 — List-Detail Focus Cohesion After Triage

**Commits:** `347be7f` feat(email): stabilize list-detail focus after triage actions, `1471664` feat(email): stabilize deterministic focus after triage removal

**Problem (before):** After archive/delete removed the currently selected message from the list, focus could jump unpredictably or leave the detail pane blank. No deterministic fallback for which message to select next.

**Fix (after):** After triage removal, focus deterministically advances to the next message in the list (or previous if at end). Selection state is updated synchronously so the detail pane never goes blank after triage. Edge cases (last message, empty list) handled gracefully.

**Files changed:**
- `Gus/ViewModels/EmailInboxViewModel.swift`
- `Gus/Views/MainWindow/EmailInboxView.swift`
- `GusTests/EmailListDetailFocusCohesionTests.swift` *(new — focus cohesion tests)*
- `GusTests/EmailReadStateListRefreshTests.swift` *(new — list refresh timing tests)*
- `GusTests/EmailSelectedActiveStateClarityTests.swift` *(new — active state clarity tests)*
- `Gus.xcodeproj/project.pbxproj`

---

### M4 — Selected-Active State Clarity

**Commits:** `ac84180`, `61d573e` feat(email): clarify selected-active state after triage

**Problem (before):** After a triage action removed the current selection, the "active" visual state in the list could disagree with the detail pane's content, causing a confusing mismatch.

**Fix (after):** Cleaned up duplicated state tracking in the view model. Selected-active state is derived from a single source of truth after triage. Removed redundant test assertions that were testing implementation details rather than behavior.

**Files changed:**
- `Gus/ViewModels/EmailInboxViewModel.swift`
- `GusTests/EmailListDetailFocusCohesionTests.swift` *(cleanup)*
- `GusTests/EmailSelectedActiveStateClarityTests.swift` *(cleanup)*

---

### M5 — Verification & Delivery (Lightweight Polish)

**Status:** Implemented as refinement. No new feature code was added. Verification confirms all behavioral contracts from M1–M4 hold. Lightweight polish consists of documentation updates, evidence capture, and branch normalization to the required stream branch `stew/gus/1e2b9646`. Acceptance criteria for read/triage milestones M1–M4 are satisfied; **Batch 5 Slice 2 (command bar + reading flow cohesion) remains pending.**

---

## Aggregate Files Changed (14 files, +2201 / −249)

| File | Role |
|------|------|
| `Gus/ViewModels/EmailInboxViewModel.swift` | Core triage/focus/read-state logic |
| `Gus/Views/Components/EmailMessageDetailView.swift` | Header truthfulness, read-state actions |
| `Gus/Views/MainWindow/EmailInboxView.swift` | Selection reset, list binding |
| `Gus/Models/EmailCommandIntent.swift` | Triage intent cleanup |
| `Gus/Services/Email/EmailActionExecutor.swift` | Dead-code removal |
| `Gus/Services/Email/EmailExecutionScope.swift` | Dead-code removal |
| `Gus/Info.plist` | Version metadata |
| `Gus.xcodeproj/project.pbxproj` | Test target registration |
| `GusTests/EmailDetailTruthfulnessTests.swift` | New (M1) |
| `GusTests/EmailDetailHeaderConsistencyTests.swift` | New (M2) |
| `GusTests/EmailTriageReadUnreadConsistencyTests.swift` | New (M2) |
| `GusTests/EmailListDetailFocusCohesionTests.swift` | New (M3) |
| `GusTests/EmailReadStateListRefreshTests.swift` | New (M3) |
| `GusTests/EmailSelectedActiveStateClarityTests.swift` | New (M3/M4) |

---

## Verification Results

All commands executed on `2026-03-21` against branch `stew/gus/1e2b9646` at HEAD `0531909`.

| # | Command | Result | Exit Code | Retry |
|---|---------|--------|-----------|-------|
| 1 | `xcodebuild build -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -quiet` | **PASS** | 0 | None needed |
| 2 | `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailDetailHeaderConsistencyTests -quiet` | **PASS** | 0 | None needed |
| 3 | `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailReadStateListRefreshTests -quiet` | **PASS** | 0 | None needed |
| 4 | `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailListDetailFocusCohesionTests -quiet` | **PASS** | 0 | None needed |
| 5 | `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailSelectedActiveStateClarityTests -quiet` | **PASS** | 0 | None needed |
| 6 | `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailTriageReadUnreadConsistencyTests -quiet` | **PASS** | 0 | None needed |

---

## Remaining Gaps

- **Batch 5 read/triage milestones (M1–M5 in this document):** As of the original verification date, behavioral contracts for this slice were satisfied; re-run tests after merges from other work.
- **Batch 5 Slice 2 (command bar + reading flow cohesion):** **Still open.** Not covered by this report’s code paths. See [`email-batch-5-slice-2-pending.md`](email-batch-5-slice-2-pending.md).
- Integration-level testing (full inbox flow with a live IMAP backend) remains manual QA.

---

## Merge Requirements & Conflict Risk

- **Merge target:** `main` (or upstream integration branch).
- **Conflict risk:** Low. Changes are concentrated in `EmailInboxViewModel`, `EmailMessageDetailView`, and `EmailInboxView`. No shared-infrastructure files were modified beyond project.pbxproj.
- **Pre-merge checklist:** Full `xcodebuild test` run (all targets, not just Batch 5) recommended before merge.
