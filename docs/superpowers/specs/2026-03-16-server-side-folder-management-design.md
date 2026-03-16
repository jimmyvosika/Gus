# Phase 3: Server-Side Folder Management — Design Spec

**Date:** 2026-03-16
**Status:** Approved
**Depends on:** Phase A (smart folders, threat badges), Phases 1+2 (delta sync, bidirectional push)

## 1. Overview

GUS auto-creates server-side folders in Outlook and physically moves classified messages into them during sync. The user's phone and laptop Outlook stay clean — only real messages in inbox, everything else sorted into GUS folders for review or reference.

## 2. Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Auto-move timing | Immediately during sync | Fastest UX — junk leaves inbox within same ~90s cycle |
| Confidence gating | Always auto-move | GUS acts decisively; user corrects from GUS folders |
| Folder creation | All 5 on first sync | Simple, no race conditions, signals "GUS is set up" |
| Confirm Junk action | Move to Outlook Junk Email | Trains Outlook's own spam filter alongside GUS |
| Confirm Phishing action | Permanent delete + blacklist | Dangerous messages eliminated, sender blocked |
| Not Junk (correction) | Move to Inbox + whitelist sender | GUS learns from mistakes, sender gets trusted |
| Trusted sender override | Skip auto-move | Trust beats classification — whitelisted senders stay in inbox |
| Folder prefix | "GUS - " (with spaces) | Readable in Outlook folder list |

## 3. Server-Side GUS Folders

Created on first sync, before processing messages:

| Folder Name | Category | Purpose |
|-------------|----------|---------|
| GUS - Junk | `.junk` | Spam/bulk awaiting confirmation → delete |
| GUS - Phishing | `.phishing` | Threats awaiting confirmation → delete + block |
| GUS - Newsletters | `.newsletters` | Subscriptions/marketing — permanent, browse when wanted |
| GUS - Orders | `.orders` | Order confirmations/shipping — permanent reference |
| GUS - Offers | `.offers` | Coupons/deals — permanent, browse for savings |

Creation is idempotent — `listFolders()` checks what exists, only creates what's missing. Each folder marked `isGusManaged = true` in local `EmailFolder` model.

## 4. Auto-Move Flow

Triggered inside `syncFolderDelta()` for new inbox messages only (inside the existing `if !isInitialSync && folder.wellKnownName == "inbox"` guard, after `assignGusCategory()`):

1. Delta sync picks up new message in inbox
2. Existing code: threat pipeline assesses message → `assignGusCategory()` (uses `EmailType` + threat category internally)
3. Check sender's `EmailContact.userTrustLevel` — if `.trusted`, force category to `.inbox`
4. If category ≠ `.inbox` and ≠ `.archived`:
   - Look up target GUS folder ID via `EmailFolderService.gusFolderID(accountID:category:)`
   - Call `provider.moveMessage()` immediately
   - Add old message ID to `pendingMoveIDs` (suppresses false `@removed` in next delta)
   - Update `message.providerMessageID` with new ID from Graph API
   - Update `message.serverFolderID` with destination folder ID
5. If category is `.inbox` → message stays, no action
6. If category is `.archived` → message stays where it is

### Self-Healing

If the target folder ID is not found (someone deleted the GUS folder in Outlook):
- Re-run `ensureGusFoldersExist()` to recreate missing folders
- Retry the move with the new folder ID

### Failed Moves

Move failures fall through to the existing `PendingEmailAction` queue (JSON-persisted, max 5 retries, flushed at start of each sync cycle).

## 5. Confirmation Actions

User reviews messages in GUS folders and takes action:

### Confirm Junk
1. Look up Outlook's Junk Email folder ID via `EmailFolderService.wellKnownFolderID(accountID:wellKnownName:"junkemail")`
2. Move message to that folder via `provider.moveMessage()`
3. Update sender's `EmailContact.averageThreatScore = max(averageThreatScore, 0.8)` to reflect confirmed spam
4. Set `message.userConfirmedCategory = true`
5. Log confirmation for learning

### Confirm Phishing
1. Permanent delete via `DELETE /me/messages/{id}`
2. Blacklist sender (`EmailContact.isBlacklisted = true`, `userTrustLevel = .blocked`)
3. Set `message.userConfirmedCategory = true`
4. Log confirmation for learning

### Not Junk (GUS Was Wrong)
1. Look up Inbox folder ID via `EmailFolderService.wellKnownFolderID(accountID:wellKnownName:"inbox")`
2. Move message back to Inbox via `provider.moveMessage()`
3. Whitelist sender (`EmailContact.userTrustLevel = .trusted`, `isWhitelisted = true`)
4. Set `message.userConfirmedCategory = true`, `message.gusCategory = .inbox`
5. Log correction for learning

### Block Sender
1. Permanent delete message
2. Blacklist sender (`isBlacklisted = true`, `userTrustLevel = .blocked`)
3. Flag all existing messages from sender for review

## 6. Code Changes

### EmailFolderService.swift (Modified)
- Update `gusFolderName()` — add mappings for `.junk → "GUS - Junk"` and `.phishing → "GUS - Phishing"`
- Update `isGusFolder()` — change prefix check from `"GUS-"` to `"GUS - "` to match new naming
- Update folder prefix from `"GUS-"` to `"GUS - "`
- New method: `ensureGusFoldersExist(accountID:accessToken:provider:)` — idempotent creation of all 5 GUS folders. Takes provider and token as parameters since it needs to make network calls (`createFolder`). Inserts `EmailFolder` records directly for each created folder.
- Existing method `gusFolderID(accountID:category:)` — already exists, no signature change needed

**Ordering in syncAccount:** Call `ensureGusFoldersExist()` before `syncFolders()` so newly created server folders are picked up by the subsequent `listFolders()` + `syncFolders()` call. Sequence: `ensureGusFoldersExist()` → `syncFolders()` → delta loop.

### EmailSyncService.swift (Modified)
- Wire `ensureGusFoldersExist()` in `syncAccount()` on first sync (before `syncFolders()`, gated by `initialSyncCompletedAt == nil`)
- Add auto-move logic in `syncFolderDelta()` inside the existing `if !isInitialSync && folder.wellKnownName == "inbox"` guard, after `assignGusCategory()`
- Add trusted sender check before auto-move (look up `EmailContact` by sender address)
- New methods: `confirmJunk(message:)`, `confirmPhishing(message:)`, `confirmNotJunk(message:)`, `blockSender(message:)` — server-side confirmation actions

### EmailInboxViewModel.swift (Modified)
- Rewire `confirmJunk()`, `confirmPhishing()`, `confirmNotJunk()`, `blockSender()` to call `syncService` methods instead of local-only updates

### EmailProviderProtocol.swift — No changes needed
`permanentDelete(accessToken:messageID:)` already exists on the protocol. OutlookProvider, GmailProvider, and MockEmailProvider all already implement it.

### MockEmailProvider (Tests, Modified)
- Add `createFolder` call tracking for initialization tests
- Add `permanentDelete` call tracking (verify it's called during confirmPhishing)

## 7. New Tests

- **Folder initialization:** `ensureGusFoldersExist` creates all 5 folders; is idempotent (second call creates nothing)
- **Auto-move per category:** Each `GusEmailCategory` routes to correct folder (or stays in inbox)
- **Trusted sender skip:** Message from whitelisted sender stays in inbox despite junk classification
- **Confirm junk:** Moves to Outlook Junk Email folder + updates sender threat score
- **Confirm phishing:** Permanent delete + blacklist sender
- **Not junk:** Move to inbox + whitelist sender
- **Self-healing:** Missing folder triggers recreation before move

## 8. What This Does NOT Cover

- **Rule creation from confirmations** — Future Phase 4 (progressive autonomy)
- **UI overhaul** — Future Phase 5 (action-first sidebar, sync status indicator)
- **Batch confirmation** — Future Phase 4 ("confirm all GUS - Junk")
- **Gmail auto-move** — Gmail doesn't support delta sync; auto-move deferred until Gmail provider catches up
