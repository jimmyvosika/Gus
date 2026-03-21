# Email post-action clarity (manual checklist)

Bounded slice: after a cognitive/email command, confirm **what happened → log → decision trace** is obvious without hunting the brain icon alone.

## Preconditions

- Cognitive layer for email enabled (so Decision trace is available when a record exists).
- At least one mailbox with messages to act on.

## Checks

1. **Command completes** — Toast shows summary plus a short **why / routing** line when a post-action hint is active; **Activity log** and **Decision trace** (when applicable) appear as buttons on the toast.
2. **Inbox overlay** — A compact **Last command** card appears with headline, attribution detail, and **Activity log** / **Decision trace** actions; it clears after ~14s or on a new submit.
3. **Activity log** — Rows from the **last execution run** are highlighted when the log opens from the overlay, toast, or clock button (prefers `lastPostActionLedgerRecordIDs` over older response IDs).
4. **Decision inspector** — Choosing **Decision trace** opens the existing inspector with the **most recent trace record pinned to the top** when `lastTraceDecisionRecordID` is set.
5. **Undo** — After **Undo**, the post-action card and trace highlight state clear so stale “last command” copy does not linger.

## Batch 2 — action cohesion (extra checks)

6. **Outcome visuals** — Toast and **Last command** card use matching cues: success (checkmark / accent), nothing changed (minus / muted), partial or blocked (warning / orange, blocked uses hand icon). No fragile string matching on hint body copy.
7. **No-op / partial copy** — When no messages were affected, toast says **Nothing changed — no messages were affected.** (not a generic “failed”). When a multi-step command mixes success and failure, toast says **Partly done — some steps didn’t apply** and the card explains checking the log.
8. **Activity log banner** — With highlights active, a slim banner reads **Latest command: highlighted rows below.**; the list scrolls toward the first highlighted row when the panel opens or the filter changes (if that row is visible in the current filter).
9. **Undone rows** — If a highlighted row is marked **UNDONE**, its bar and row tint are **muted** so it does not read as “current” success.
10. **Dismiss** — **Dismiss** on the inbox card clears the hint without waiting for the auto-clear timer.

## Non-goals (unchanged in this slice)

Routing, scheduler, retry, learning, automation queue semantics, DecisionRecord schema, and broad inbox layout.
