# Email Active Management — Design Spec

**Date:** 2026-03-16
**Status:** Draft
**Depends on:** Email Threat Filter Pipeline (complete)

## 1. Problem Statement

GUS currently displays emails in a passive inbox viewer. The threat filter pipeline scores every message, but the user can't see those scores, can't act on them, and can't teach GUS preferences. Meanwhile, Outlook rules move messages on the server but GUS doesn't track those moves. The result: a disconnected, read-only experience.

## 2. Vision

GUS becomes an **active email manager** that auto-sorts messages into smart folders, lets users confirm or override classifications via natural language, and takes real server-side actions (move, delete, unsubscribe, create rules, purge historical).

## 3. Core Concepts

### 3.1 Smart Folders (Threat-Driven)

Replace the current `EmailInboxFilter` categories with threat-aware smart folders:

| Folder | Source | Description |
|--------|--------|-------------|
| **Inbox** | threatCategory = safe, bulk with emailType = personal/business | Clean, important emails |
| **Newsletters** | threatCategory = safe/bulk AND emailType = newsletter | Subscribed content |
| **Orders** | emailType = order | Purchase confirmations |
| **Offers** | User-created category | Promotions the user wants to keep |
| **Junk** | threatCategory = spam OR isSpam = true | Unwanted but not dangerous |
| **Phishing** | threatCategory = suspicious/phishing/highRisk | Dangerous, needs review |
| **Starred** | isStarred = true | User-flagged important |

Users can create custom folders (e.g., "Offers") via the triage chat.

### 3.2 Outlook Server Folders

GUS syncs the Outlook folder structure and tracks which server folder each message lives in.

**New Graph API calls needed:**
- `GET /me/mailFolders` — list all folders (including well-known: inbox, junkemail, deleteditems, archive, sentitems)
- `GET /me/mailFolders/{id}/childFolders` — nested folders
- `POST /me/mailFolders` — create new folders (GUS-managed: "GUS-Offers", "GUS-Newsletters", etc.)
- `POST /me/messages/{id}/move` — move message to folder (already implemented for archive/delete)
- `GET /me/mailFolders/{id}/messages` — fetch messages from specific folder

**Folder mapping strategy:**
- GUS creates server-side folders prefixed with "GUS-" for its managed categories
- Outlook's built-in Junk Email folder maps to GUS's Junk view
- Messages moved by Outlook rules are detected on next sync (their `parentFolderId` changes)
- GUS tracks `serverFolderID` on each EmailMessage for accurate folder display

### 3.3 Triage Chat Interface

Each smart folder gets a chat input bar at the bottom. Users type natural language instructions:

```
"all are junk except the one from UNRL, that goes in offers"
"unsubscribe from all of these"
"keep TechCrunch and The Verge, junk the rest"
"yes, these are all phishing. block all senders"
```

**Processing:** Local LLM (Ollama) interprets the instruction and maps it to structured actions:

```json
{
  "actions": [
    {"type": "confirm_category", "messageIDs": ["..."], "category": "junk"},
    {"type": "move", "messageIDs": ["..."], "targetFolder": "offers"},
    {"type": "unsubscribe", "messageIDs": ["..."]},
    {"type": "block_sender", "senderAddresses": ["..."]}
  ]
}
```

### 3.4 Confirmation Actions

When the user confirms a classification, GUS takes real actions:

**Junk Confirmation:**
1. Move message to Outlook's Junk Email folder via `POST /me/messages/{id}/move`
2. Report as junk via `POST /me/messages/{id}/microsoft.graph.markAsJunk` (trains Outlook's filter)
3. Try to unsubscribe (see Section 3.5)
4. Create a server-side inbox rule to auto-delete future messages from sender (see Section 3.6)
5. Queue historical purge task for idle-time execution (see Section 3.7)

**Phishing Confirmation:**
1. Move to Junk Email folder
2. Report as junk
3. Block sender (add to blocked senders list)
4. Queue historical purge for ALL folders
5. Do NOT attempt unsubscribe (don't click phishing links)

**Newsletter Keep:**
1. Move to GUS-Newsletters folder on server
2. Mark sender as trusted for newsletter category

**Newsletter Unsubscribe:**
1. Execute unsubscribe (see Section 3.5)
2. Create rule to auto-delete future messages
3. Move current message to Junk Email
4. Queue historical purge

### 3.5 Unsubscribe Engine

**Priority order:**
1. **List-Unsubscribe-Post header** (RFC 8058) — one POST request, most reliable
2. **List-Unsubscribe mailto:** — send unsubscribe email
3. **List-Unsubscribe URL** — open URL and attempt to detect/click unsubscribe confirmation
4. **Body link detection** — find unsubscribe links in email HTML body, open and attempt automated click

For options 3 & 4 (URL-based), GUS uses a headless web approach:
- Load the URL
- Look for obvious unsubscribe buttons/confirms
- If the page requires interaction, log it as "manual unsubscribe needed" and notify user
- Track success/failure for reporting

**Post-unsubscribe monitoring:** If the sender emails again after unsubscribe, automatically mark as junk.

### 3.6 Server-Side Rules (Outlook Inbox Rules)

**Scope:** `MailboxSettings.ReadWrite` (needs to be added to OAuth scopes)

**Graph API:**
- `GET /me/mailFolders/inbox/messageRules` — list existing rules
- `POST /me/mailFolders/inbox/messageRules` — create new rule
- `PATCH /me/mailFolders/inbox/messageRules/{id}` — update rule
- `DELETE /me/mailFolders/inbox/messageRules/{id}` — delete rule

**Rule creation on junk confirmation:**
```json
{
  "displayName": "GUS: Auto-delete sender@example.com",
  "sequence": 1,
  "isEnabled": true,
  "conditions": {
    "senderContains": ["sender@example.com"]
  },
  "actions": {
    "permanentDelete": true
  }
}
```

**Rule review feature:** On first connect, GUS fetches all existing rules and presents them for review. Users can confirm, modify, or delete legacy rules.

### 3.7 Idle-Time Historical Cleanup

When the user's computer is idle (IOHIDSystem idle detection already exists in GUS):

1. **Scan each folder** in priority order: Deleted Items, Junk Email, Archive, Inbox, Sent Items
2. **For each confirmed-junk sender**, search: `GET /me/messages?$search="from:sender@example.com"`
3. **Permanently delete** matches: `DELETE /me/messages/{id}` (hard delete, not move to trash)
4. **Progress tracking:** Store cleanup state so it can resume across idle periods
5. **Rate limiting:** Max 50 deletions per idle session to avoid API throttling

**Cleanup triggers:**
- When user confirms junk/phishing (queues sender for cleanup)
- Manual "Clean up mailbox" button
- Automatic idle-time scheduling

### 3.8 Threat Badge Display

Every email in the list and detail view shows its threat assessment:

**List view (EmailMessageRow):**
- Color-coded risk indicator replacing the simple unread dot:
  - Green (safe, 0-15) — no indicator needed
  - Gray (bulk, 16-30) — subtle "Bulk" badge
  - Orange (spam, 31-50) — "Spam" badge
  - Yellow (suspicious, 51-69) — "Suspicious" badge with warning icon
  - Red (phishing, 70-84) — "Phishing" badge
  - Dark Red (high_risk, 85-100) — "DANGER" badge with shield icon
- Risk score shown on hover/help text

**Detail view (EmailMessageDetailView):**
- Full threat assessment panel:
  - Risk score with color bar
  - Threat category badge
  - AI intent classification
  - Rule hits (collapsible, for curious users)
  - Recommended action
  - Quick action buttons: "Confirm Junk", "Not Junk", "Block Sender"

## 4. Data Model Changes

### 4.1 EmailMessage (existing model, new fields)

```swift
// Server folder tracking
var serverFolderID: String = ""          // Outlook folder ID where message lives
var serverFolderName: String = ""        // Human-readable folder name
var gusCategoryRaw: String = ""          // GUS's smart folder assignment
var userConfirmedCategory: Bool = false  // User has confirmed this classification

// Computed
var gusCategory: GusEmailCategory? { get/set on gusCategoryRaw }
```

### 4.2 New: EmailFolder model

```swift
@Model
final class EmailFolder {
    @Attribute(.unique) var folderID: String = ""  // Server folder ID
    var accountID: UUID = UUID()
    var displayName: String = ""
    var parentFolderID: String = ""
    var wellKnownName: String = ""  // inbox, junkemail, deleteditems, archive, sentitems, drafts
    var isGusManaged: Bool = false  // Created by GUS
    var messageCount: Int = 0
    var unreadCount: Int = 0
    var lastSyncAt: Date? = nil
}
```

### 4.3 New: EmailCleanupTask model

```swift
@Model
final class EmailCleanupTask {
    var senderAddress: String = ""
    var senderDomain: String = ""
    var reason: String = ""           // "junk_confirmed", "phishing_confirmed", "unsubscribed"
    var status: String = "pending"    // pending, in_progress, completed, failed
    var foldersScanned: [String] = [] // Folder IDs already scanned
    var messagesDeleted: Int = 0
    var createdAt: Date = Date()
    var completedAt: Date? = nil
}
```

### 4.4 New: GusEmailCategory enum

```swift
enum GusEmailCategory: String, Codable, CaseIterable, Sendable {
    case inbox
    case newsletters
    case orders
    case offers
    case junk
    case phishing
    case archived
}
```

## 5. New Protocol Methods (EmailProviderProtocol)

```swift
// Folder operations
func listFolders(accessToken: String) async throws -> [EmailFolderDTO]
func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO
func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws
func permanentDelete(accessToken: String, messageID: String) async throws

// Junk reporting
func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws

// Inbox rules
func listInboxRules(accessToken: String) async throws -> [InboxRuleDTO]
func createInboxRule(accessToken: String, rule: InboxRuleDTO) async throws -> InboxRuleDTO
func deleteInboxRule(accessToken: String, ruleID: String) async throws

// Search across all folders
func searchMessages(accessToken: String, query: String) async throws -> [EmailMessageDTO]

// Unsubscribe
func sendUnsubscribeEmail(accessToken: String, mailto: String) async throws
```

## 6. New Services

### 6.1 EmailFolderService
Manages folder sync, creation, and message-to-folder mapping.

### 6.2 EmailTriageService
Processes natural language triage instructions via local LLM.
Parses instructions into structured actions and executes them.

### 6.3 EmailUnsubscribeService
Handles the unsubscribe flow (RFC 8058, mailto, URL-based).
Tracks unsubscribe success/failure.
Monitors for re-subscription (sender emails again after unsubscribe).

### 6.4 EmailCleanupService
Background idle-time service that purges historical messages from confirmed junk/phishing senders.
Integrates with existing IdleDetectionService.

### 6.5 EmailRuleService
Manages Outlook inbox rules: list, create, delete, review.
Creates rules when user confirms junk.
Presents existing rules for review on first connect.

## 7. OAuth Scope Changes

**Current:** `Mail.ReadWrite Mail.Send offline_access`
**New:** `Mail.ReadWrite Mail.Send MailboxSettings.ReadWrite offline_access`

The `MailboxSettings.ReadWrite` scope is needed for inbox rule management.

**Migration:** Users with existing Outlook accounts will need to re-authenticate to grant the new scope. GUS should detect this and prompt for re-auth.

## 8. UI Changes

### 8.1 Sidebar (EmailSidebarView)
- Replace current filter list with smart folders showing unread counts
- Add "Outlook Folders" collapsible section showing server-side folder tree
- Add badge counts that reflect threat-based categorization

### 8.2 Message List
- Add threat badge to EmailMessageRow (color-coded category pill)
- Show GUS category assignment
- User-confirmed items show checkmark overlay

### 8.3 Detail View
- Add collapsible threat assessment panel at top
- Quick action buttons: "Confirm Junk", "Not Junk", "Block Sender", "Unsubscribe"
- Show sender reputation info

### 8.4 Triage Chat Bar
- Text input at bottom of message list when viewing Junk/Phishing/Newsletter folders
- Auto-complete for folder names ("move to ...")
- Show processing status and action results
- Expandable to show the action plan before executing

### 8.5 Rule Review Sheet
- Sheet showing all Outlook inbox rules
- Edit/delete/disable actions
- "Legacy" tag on rules that look outdated
- GUS-created rules highlighted

## 9. Implementation Phases

### Phase A: Smart Folders + Threat Badges + Folder Sync
- Folder sync from Outlook (list, track parentFolderID on messages)
- Smart folder sidebar based on threat categories
- Threat badges on message rows and detail view
- Quick action buttons (confirm junk, not junk, block)
- Auto-file messages on sync based on threat assessment
- **~12-15 tasks**

### Phase B: Triage Chat + Server Actions
- Triage chat bar in folder views
- LLM instruction parsing
- Move messages server-side
- Mark as junk via Graph API
- Create server-side folders (GUS-Newsletters, GUS-Offers)
- **~10-12 tasks**

### Phase C: Unsubscribe + Rules + Historical Cleanup
- Unsubscribe engine (RFC 8058 + mailto + URL)
- OAuth scope upgrade for MailboxSettings.ReadWrite
- Inbox rule CRUD
- Rule review on first connect
- Idle-time historical cleanup service
- Post-unsubscribe monitoring
- **~12-15 tasks**

## 10. Deferred / Out of Scope

- Gmail provider support for folder/label operations (Gmail uses labels, not folders)
- Multi-account folder merging (show combined view across accounts)
- Custom rule builder UI (beyond the triage chat)
- Attachment-based rules (e.g., "delete all emails with .exe attachments")

## 11. Key Risks

1. **OAuth re-auth friction:** Users must re-authenticate for MailboxSettings scope. Mitigate by deferring this to Phase C and clearly explaining why.
2. **Rate limiting:** Graph API has throttling limits. Historical cleanup must be rate-limited and resumable.
3. **Unsubscribe reliability:** URL-based unsubscribe is inherently fragile. Track success rates and fall back to "manual needed" gracefully.
4. **Accidental deletion:** Permanent delete is irreversible. Always require user confirmation before bulk permanent deletes. Historical cleanup should default to moving to Deleted Items first, with permanent delete as an opt-in.
