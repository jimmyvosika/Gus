# Email Batch 3 — triage cohesion (manual checklist)

Bounded campaign: multi-select triage, honest command scope, thread header/body alignment, empty states, lightweight discoverability.

## Preconditions

- At least one connected account with messages (and a folder that can be empty for empty-state checks).

## Checks

1. **Multi-select panel** — Select 2+ messages: detail column shows triage actions (Archive, Delete, Mark read, Mark unread) and Clear. Actions use the same mutation pipeline as single-message triage; banners reflect success or failure.
2. **Command bar with selection** — With 2+ selected, context chip includes `N selected`; footnote under the bar states commands apply to selected messages. With 1 or 0 selected and a long list, footnote mentions the context cap (200) and/or Load more when applicable.
3. **Thread** — Open a thread with multiple messages; switch thread chips. Header (from, date, subject, badges) matches the message whose body is shown. Reply/Archive/Delete operate on that message. Optional subtitle appears when viewing a non-root thread message.
4. **Empty states** — No accounts → connect prompt. Syncing + empty list → syncing copy. Account exists, never synced → “hasn’t loaded yet”. After sync, empty folder → folder/filter empty copy.
5. **Discoverability** — Keyboard menu in list toolbar lists shortcuts. Dismissible tip on multi-select panel links selection to command bar (once dismissed, stays off via `email.dismissedMultiSelectCoaching`).
6. **List context menu** — “Mark as Unread” appears and works for a single row.

## Non-goals (unchanged)

Three-column layout, automation/routing/learning, schema changes, command interpreter contract, large performance refactors.
