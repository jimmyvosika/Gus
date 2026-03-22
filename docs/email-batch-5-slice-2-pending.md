# Batch 5 Slice 2 — Pending: Command bar + reading flow cohesion

**Status:** **Not started** (as of read/triage checkpoint merge from `stew/gus/5245b29e`).

The read/triage checkpoint improved **inbox list**, **multi-select triage chip**, **detail pane** read/unread clarity, and **focus after triage**. It did **not** change the email **command bar** or explicit **command scope** while reading.

---

## Intended Slice 2 outcomes (backlog)

1. **Command bar relevance while reading**  
   The command bar should feel clearly tied to what the user is reading (and to selection), not a separate mode.

2. **Command scope truthfulness**  
   Surfaces in or near the bar should state, concisely and accurately, what messages are in scope (including caps/truncation if any).

3. **Reading ↔ action continuity via the bar**  
   After natural reading/triage, suggested or primary actions in the bar should align with inbox/detail context (without duplicating the triage chip unnecessarily).

---

## Likely touch points (when executed)

- `Gus/Views/Email/EmailCommandBar.swift`  
- `Gus/ViewModels/EmailCommandBarViewModel.swift`  
- Possibly small hooks from `EmailInboxView` / `EmailMessageDetailView` **only** if needed to pass consistent context (prefer one source of truth).

---

## References

- Checkpoint actually merged: [`email-batch-5-slice-2-delivery.md`](email-batch-5-slice-2-delivery.md) (title: read/triage checkpoint; **not** Slice 2).  
- Verification: [`GUS_BATCH5_SLICE2_VERIFICATION.md`](../GUS_BATCH5_SLICE2_VERIFICATION.md).
