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

## Non-goals (unchanged in this slice)

Routing, scheduler, retry, learning, automation queue semantics, DecisionRecord schema, and broad inbox layout.
