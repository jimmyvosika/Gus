# Exchange-Native Email Sync Design

## Overview

Transform GUS from a read-only email monitor into a true Exchange client with bidirectional sync, server-side folder management, and a confirmation-driven workflow that keeps the user's Inbox clean across all devices.

**Core principle:** GUS is the always-on email bouncer. It runs 24/7, classifies every new message, physically moves threats and noise into server-side GUS folders, and leaves only messages that matter in Inbox. The user's phone and laptop Outlook always reflect GUS's work.

## 1. Delta Sync Engine

### 1.1 Current State (What's Broken)

- Fetches from `/me/messages` (all folders flattened) using timestamp-based `$filter`
- All state changes are local-only: read, delete, archive, star never push to server
- Changes made in Outlook (phone/laptop) are not detected on next sync
- Messages GUS moved to GUS- folders still appear in GUS "Inbox" because the filter doesn't respect `parentFolderID`

### 1.2 New Sync Model: Microsoft Graph Delta Queries

Replace timestamp-based polling with delta queries per folder.

**Endpoint:** `GET /me/mailFolders/{folder-id}/messages/delta`

**How it works:**
1. First call returns all messages in the folder + a `deltaLink` URL
2. Subsequent calls to `deltaLink` return only changes since last call:
   - New messages added to folder
   - Property changes (isRead, flag, subject edits)
   - Messages removed from folder (moved or deleted)
3. GUS stores one `deltaLink` per folder per account

**What delta returns for changes:**
```json
// New or modified message
{ "id": "AAMk...", "isRead": true, "parentFolderId": "...", ... }

// Deleted/moved message
{ "@removed": { "reason": "changed" }, "id": "AAMk..." }
```

### 1.3 Folders to Monitor

GUS monitors ALL folders for full Exchange client behavior:
- All Outlook built-in folders (Inbox, Sent Items, Drafts, Deleted Items, Junk Email, Archive)
- All GUS-managed folders (GUS - Phishing, GUS - Junk, GUS - Newsletters, GUS - Orders, GUS - Offers)
- All user-created custom folders
- Folder list refreshed on each sync cycle via `listFolders()`

### 1.4 Sync Loop (Revised)

```
Every 90 seconds:
  1. Refresh OAuth token if needed
  2. Flush pending action queue (retry any failed server pushes)
  3. Sync folder list (listFolders → upsert EmailFolder records)
  4. For priority folders (Inbox + GUS folders):
     a. If has deltaLink: call deltaLink URL
     b. If no deltaLink (first sync): call /messages/delta for initial fetch
     c. Follow @odata.nextLink pages until @odata.deltaLink is returned
     d. Process changes:
        - New/modified messages → upsert EmailMessage
        - @removed messages → check pendingMoves set; if not a GUS move, delete locally
     e. Store final deltaLink
  5. For other folders (every 5th cycle / ~7.5 min):
     a. Same delta fetch logic as step 4
  6. For NEW messages in Inbox only (after initial sync):
     a. Run threat assessment pipeline
     b. Classify and auto-move to GUS folders (see Section 3)
  7. Post sync notification → UI refreshes
```

**Folder sync frequency:** Inbox and GUS folders sync every cycle (90s). All other folders sync every 5th cycle (~7.5 min) to stay within Microsoft Graph rate limits. A typical Exchange account may have 50+ folders — syncing all of them every 90s would risk throttling.

### 1.5 Delta Token Storage

Add to `EmailFolder` model:
- `deltaLink: String` — the full delta URL for next sync

Keep `syncCursor` on `EmailAccount` — Gmail still uses it for pagination. Outlook accounts will use per-folder deltaLinks instead.

**Delta token expiration:** Microsoft Graph delta tokens expire after ~30 days of inactivity. If a delta call returns `410 Gone`, discard the expired token (`deltaLink = ""`) and perform a fresh initial delta fetch for that folder.

### 1.6 Initial Sync Strategy

On first connection to an account:
- Create GUS folders on the server if they don't exist (see Section 3.2)
- Pull messages from all folders via delta initial fetch
- **Cap initial fetch:** max 200 messages per folder, most recent first. Older messages are not indexed until a future idle-time backfill (out of scope for this design).
- Index everything locally for full visibility in GUS
- **Do NOT classify or move existing messages** — only act on new arrivals going forward
- Set `account.initialSyncCompletedAt = Date()` to mark the boundary — messages arriving after this timestamp are "new" and eligible for auto-classification

### 1.7 Message ID Tracking After Moves

When GUS moves a message (e.g., Inbox → GUS - Junk), the Graph API `/move` endpoint returns the message with a potentially new ID. GUS must:
1. Update `providerMessageID` with the new ID
2. Update `serverFolderID` with the destination folder
3. The old ID will appear as `@removed` in the source folder's next delta — GUS should recognize this as its own move and not treat it as a user deletion

**Implementation:** Track pending moves in a `Set<String>` of old message IDs. When a `@removed` event matches a pending move, consume it silently instead of deleting locally.

## 2. Bidirectional State Sync

### 2.1 GUS → Server (Push Immediately)

Every user action in GUS triggers an immediate API call:

| GUS Action | Graph API Call |
|-----------|---------------|
| Mark read | `PATCH /me/messages/{id}` → `{ "isRead": true }` |
| Mark unread | `PATCH /me/messages/{id}` → `{ "isRead": false }` |
| Star | `PATCH /me/messages/{id}` → `{ "flag": { "flagStatus": "flagged" } }` |
| Unstar | `PATCH /me/messages/{id}` → `{ "flag": { "flagStatus": "notFlagged" } }` |
| Delete | `POST /me/messages/{id}/move` → Deleted Items folder |
| Archive | `POST /me/messages/{id}/move` → Archive folder |
| Confirm Junk | Delete from server + update sender reputation |
| Confirm Not Junk | `POST /me/messages/{id}/move` → Inbox + trust sender |
| Confirm Phishing | Delete from server + block sender |
| Block Sender | Delete message + blacklist contact |

**Error handling:** If the API call fails (network, auth), queue the action for retry on next sync cycle. Show a subtle indicator in the UI that the action is pending.

### 2.2 Server → GUS (Pull via Delta)

Changes detected through delta sync:

| Server Change | GUS Response |
|--------------|-------------|
| Message read | Update local `isRead = true` |
| Message unread | Update local `isRead = false` |
| Message flagged | Update local `isStarred = true` |
| Message unflagged | Update local `isStarred = false` |
| Message moved to different folder | Update local `serverFolderID` + `serverFolderName` |
| Message deleted | Remove from local database |
| New message in any folder | Insert locally, threat-assess if in Inbox |

### 2.3 Conflict Resolution

If GUS and the user both change the same message between syncs:
- **Last write wins** — server state is authoritative
- Delta sync will overwrite local state with server truth
- GUS's own moves are tracked (Section 1.7) to avoid misinterpreting them

## 3. Server-Side Folder Management

### 3.1 GUS Folder Structure

GUS creates these folders on the Outlook server (under root, not nested):

| Folder Name | Purpose | Lifecycle |
|------------|---------|-----------|
| `GUS - Phishing` | High-risk messages awaiting confirmation | Confirm → delete + block sender |
| `GUS - Junk` | Spam/bulk awaiting confirmation | Confirm → delete + learn pattern |
| `GUS - Newsletters` | Newsletters, marketing emails | Permanent — browse when wanted |
| `GUS - Orders` | Order confirmations, shipping, receipts | Permanent — reference folder |
| `GUS - Offers` | Coupons, deals, promotions from liked sites | Permanent — browse for deals |

### 3.2 Folder Creation

On first sync (or if folders are missing):
1. Call `listFolders()` to check what exists
2. For each GUS folder that doesn't exist, call `createFolder()`
3. Mark created folders as `isGusManaged = true` in local DB
4. Store the server folder IDs for move operations

### 3.3 Auto-Move Flow (New Inbox Messages Only)

```
New message detected in Inbox (via delta):
  1. Threat assessment pipeline runs
  2. GusEmailCategory.categorize() determines category
  3. Based on category:
     - .inbox → leave in Inbox (safe, personal, business)
     - .newsletters → move to "GUS - Newsletters"
     - .orders → move to "GUS - Orders"
     - .offers → move to "GUS - Offers"
     - .junk → move to "GUS - Junk"
     - .phishing → move to "GUS - Phishing"
     - .archived → leave in place (user manually archived; GUS does not auto-archive)
  4. Move via POST /me/messages/{id}/move
  5. Track new message ID (may change on move)
  6. Update local record with new serverFolderID
```

### 3.4 Confirmation Actions

When user confirms a classification in GUS:

**Confirm Junk:**
1. Permanently delete from server (`DELETE /me/messages/{id}`)
2. Update sender reputation (increase threat score)
3. Log confirmation for learning
4. Future: create server-side rule to auto-delete (Phase C)

**Confirm Not Junk:**
1. Move message back to Inbox (`POST /me/messages/{id}/move`)
2. Update sender reputation (decrease threat score, mark trusted)
3. Log the correction so GUS learns
4. Update `userConfirmedCategory = true`

**Confirm Phishing:**
1. Permanently delete from server
2. Block sender (blacklist in EmailContact)
3. Log for learning
4. Future: report to Microsoft (Phase C)

**Block Sender:**
1. Delete the message
2. Blacklist the email address
3. All future messages from this sender auto-move to GUS - Junk

## 4. UI Changes

### 4.1 Sidebar: Action-First Layout

```
┌─ Accounts ─────────────────────────┐
│  All Accounts                       │
│    📧 jimmy@shopjimmy.com           │
├─ ⚡ GUS Action Required ───────────┤
│  🛡️ Confirm Phishing          [3]  │
│  🚫 Confirm Junk              [8]  │
├─ Mail ─────────────────────────────┤
│  📥 Inbox                    [12]  │
│  📤 Sent Items                     │
│  📝 Drafts                         │
│  🗑️ Deleted Items                  │
│  📁 Archive                        │
│  📰 Newsletters                    │
│  📦 Orders                         │
│  🏷️ Offers                         │
│  [any custom Outlook folders]       │
├─ Views ────────────────────────────┤
│  ✉️ Unread                         │
│  ⭐ Starred                        │
└────────────────────────────────────┘
```

- "GUS Action Required" section only appears when there are items pending confirmation
- GUS folders (Newsletters, Orders, Offers) listed in Mail alongside Outlook folders
- Junk Email (Outlook's built-in) still visible but de-emphasized
- Custom Outlook folders shown dynamically from folder sync
- Clicking any folder filters messages by `serverFolderID`

### 4.2 Message Actions Push to Server

All existing action buttons now trigger server API calls:
- Read/unread toggle → PATCH
- Star toggle → PATCH
- Delete button → move to Deleted Items on server
- Archive button → move to Archive on server
- Confirm Junk / Not Junk / Block → as defined in Section 3.4

### 4.3 Sync Status Indicator

Show current sync state in the toolbar:
- "Syncing..." with spinner during delta fetch
- "Up to date" when idle
- "Pending: 2 actions" when queued actions haven't pushed yet
- "Error: check connection" if sync fails

## 5. Data Model Changes

### 5.1 EmailFolder (Modify)

Add:
- `deltaLink: String = ""` — delta sync token for this folder

### 5.2 EmailAccount (Modify)

- Keep: `syncCursor` (still used by Gmail for pagination)
- Add: `initialSyncCompletedAt: Date?` — marks when first full sync finished (to distinguish new vs existing messages)

### 5.3 EmailMessage (No Changes)

No new fields needed. Existing fields used: `serverFolderID`, `serverFolderName`, `gusCategoryRaw`, `userConfirmedCategory`, `providerMessageID`.

### 5.4 PendingAction Queue

For retry logic when server pushes fail. This is the single mechanism for tracking pending actions — no per-message field needed.

```swift
struct PendingEmailAction: Codable, Sendable {
    let id: UUID
    let messageID: String          // provider message ID
    let accountID: UUID
    let action: String             // "markRead", "markUnread", "star", "unstar", "delete", "archive", "move"
    let parameters: [String: String] // e.g., ["destinationFolderID": "...", "isRead": "true"]
    let createdAt: Date
    var retryCount: Int = 0
}
```

**Storage:** JSON file at `~/Library/Application Support/GUS/pending-email-actions.json` (same pattern as other GUS services). Persists across app restarts so queued actions are never lost.

**Retry policy:** On each sync cycle, flush the queue before fetching deltas. Max 5 retries per action. After 5 failures, discard the action and log a warning.

**UI indicator:** `EmailSyncService` exposes `pendingActionCount: Int` for the toolbar to show "Pending: N actions" when > 0.

## 6. OutlookProvider Changes

### 6.1 New Methods

```
fetchDelta(accessToken:, folderID:, deltaLink:?) → (messages: [EmailMessageDTO], removed: [String], nextDeltaLink: String)
setFlag(accessToken:, messageID:, flagged:)
```

**`fetchDelta` must use `$select`** to avoid fetching full message bodies on every delta call. Use the same fields as `fetchMessages`: `id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders,parentFolderId`

### 6.2 Modified Methods

- `fetchMessages` — kept for Gmail compatibility but Outlook sync switches to `fetchDelta`
- `moveMessage` — already exists, used for all move operations
- `markAsRead` → **rename to `markRead(accessToken:, messageID:, isRead: Bool)`** — the existing method is hardcoded to `isRead: true`. The new signature accepts a boolean to support both mark-read and mark-unread. This is a **breaking change to `EmailProviderProtocol`** — all providers must update their signature.

### 6.3 Delta Response Parsing

The delta endpoint returns a mix of full message objects and removal markers:
```json
{
  "value": [
    { "id": "AAMk...", "subject": "...", "isRead": true, ... },
    { "@removed": { "reason": "changed" }, "id": "AAMk..." }
  ],
  "@odata.deltaLink": "https://graph.microsoft.com/v1.0/...?$deltatoken=..."
}
```

Parse into: `(messages: [EmailMessageDTO], removedIDs: [String], deltaLink: String)`

## 7. Implementation Phases

### Phase 1: Delta Sync Foundation
- Implement `fetchDelta` on OutlookProvider
- Add `deltaLink` to EmailFolder model
- Rewrite EmailSyncService sync loop to use delta per folder
- Add `initialSyncCompletedAt` to EmailAccount
- Initial sync: pull all folders, full delta fetch, store tokens
- Subsequent syncs: delta-only fetches

### Phase 2: Bidirectional Push
- Implement `markRead`, `setFlag` on OutlookProvider
- Wire GUS UI actions to push state changes to server
- Wire delete to move-to-Deleted-Items
- Wire archive to move-to-Archive
- Add PendingAction queue for retry on failure

### Phase 3: Server-Side Folder Management
- Auto-create GUS folders on first sync
- Auto-move new Inbox messages after classification
- Track message ID changes after moves
- Pending move set to avoid re-processing

### Phase 4: Confirmation Workflow
- Confirm Junk → delete + learn
- Confirm Not Junk → move to Inbox + trust
- Confirm Phishing → delete + block
- Block Sender → delete + blacklist

### Phase 5: UI Overhaul
- Action-first sidebar layout
- Real folder browsing (filter by serverFolderID)
- Sync status indicator
- Pending action indicator
- Dynamic folder list from server

## 8. OAuth Scope

Current scopes: `Mail.ReadWrite Mail.Send offline_access`

`Mail.ReadWrite` already covers:
- Reading messages ✅
- Modifying messages (read, flag) ✅
- Moving messages ✅
- Deleting messages ✅
- Creating folders ✅
- Delta queries ✅

No new scopes needed for this phase.

## 9. Gmail Considerations

Gmail uses labels instead of folders and doesn't support delta queries. For now:
- Gmail continues using the existing timestamp-based sync via `fetchMessages` + `syncCursor`
- Gmail provider stubs return errors for folder operations (already implemented)
- Full Gmail support deferred to a future phase

**Provider capability separation:** Add a `supportsDeltaSync: Bool` property to `EmailProviderProtocol`. The sync service checks this to decide whether to use `fetchDelta` (Outlook) or `fetchMessages` (Gmail). This keeps the sync loop clean without requiring a separate protocol. `fetchDelta` has a default implementation on the protocol that throws `apiError(501, "Delta sync not supported")`, so only delta-capable providers need to implement it.
