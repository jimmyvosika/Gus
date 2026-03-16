# Exchange Delta Sync + Bidirectional Push Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace GUS's one-way timestamp-based email sync with Microsoft Graph delta queries and bidirectional state push, so actions in GUS reflect in Outlook and vice versa.

**Architecture:** Add `fetchDelta` to OutlookProvider for per-folder incremental sync. Rewrite EmailSyncService to iterate folders with delta tokens instead of fetching all messages. Wire all UI actions (read, star, delete, archive) to push immediately to the Graph API with a PendingAction retry queue for failures.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, Microsoft Graph API v1.0 (delta queries), XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-16-exchange-native-sync-design.md` (Sections 1, 2, 5, 6)

**Conventions:**
- camelCase enum cases with explicit snake_case raw values where needed
- All new `@Model` properties need defaults for lightweight migration
- `@Observable` ViewModels with `@unchecked Sendable`
- Build command: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
- Test command: `xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' 2>&1 | grep -E "(Executed|error:|FAIL)" | tail -10`

---

## File Map

### New Files
| File | Responsibility |
|------|---------------|
| `Gus/Models/PendingEmailAction.swift` | Retry queue model for failed server pushes |
| `GusTests/DeltaSyncTests.swift` | Tests for delta response parsing and sync logic |

### Modified Files
| File | Changes |
|------|---------|
| `Gus/Models/EmailFolder.swift` | Add `deltaLink` field |
| `Gus/Models/EmailAccount.swift` | Add `initialSyncCompletedAt` field |
| `Gus/Services/Email/EmailProviderProtocol.swift` | Add `supportsDeltaSync`, `fetchDelta`, rename `markAsRead` → `markRead(isRead:)`, add `setFlag` |
| `Gus/Services/Email/OutlookProvider.swift` | Implement `fetchDelta`, update `markRead`, add `setFlag`, add delta response structs |
| `Gus/Services/Email/GmailProvider.swift` | Stub `fetchDelta`, update `markRead` signature, add `setFlag` stub |
| `Gus/Services/EmailSyncService.swift` | Rewrite sync loop for per-folder delta, add pending action queue, add bidirectional push |
| `Gus/ViewModels/EmailInboxViewModel.swift` | Wire UI actions to push to server via sync service |
| `GusTests/EmailSyncTests.swift` | Update MockEmailProvider for new protocol methods |

---

## Chunk 1: Data Model + Protocol Changes (Tasks 1-3)

### Task 1: Data Model Changes

**Files:**
- Modify: `Gus/Models/EmailFolder.swift`
- Modify: `Gus/Models/EmailAccount.swift`
- Create: `Gus/Models/PendingEmailAction.swift`

- [ ] **Step 1: Add deltaLink to EmailFolder**

In `Gus/Models/EmailFolder.swift`, add after `var lastSyncAt: Date? = nil`:

```swift
    /// Delta sync token URL for incremental sync
    var deltaLink: String = ""
```

- [ ] **Step 2: Add initialSyncCompletedAt to EmailAccount**

In `Gus/Models/EmailAccount.swift`, add after `var consecutiveErrors: Int = 0`:

```swift
    /// When initial full sync completed — messages after this are "new" and eligible for auto-classification
    var initialSyncCompletedAt: Date? = nil
```

- [ ] **Step 3: Create PendingEmailAction model**

Create `Gus/Models/PendingEmailAction.swift`:

```swift
import Foundation

/// Represents a server action that failed and needs retry.
struct PendingEmailAction: Codable, Sendable, Identifiable {
    let id: UUID
    let providerMessageID: String
    let accountID: UUID
    let action: PendingActionType
    let parameters: [String: String]
    let createdAt: Date
    var retryCount: Int = 0

    init(providerMessageID: String, accountID: UUID, action: PendingActionType, parameters: [String: String] = [:]) {
        self.id = UUID()
        self.providerMessageID = providerMessageID
        self.accountID = accountID
        self.action = action
        self.parameters = parameters
        self.createdAt = Date()
    }
}

enum PendingActionType: String, Codable, Sendable {
    case markRead
    case markUnread
    case star
    case unstar
    case delete
    case archive
    case move
}
```

- [ ] **Step 4: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailFolder.swift Gus/Models/EmailAccount.swift Gus/Models/PendingEmailAction.swift
git commit -m "feat(email): add deltaLink, initialSyncCompletedAt, and PendingEmailAction model"
```

---

### Task 2: Protocol Changes — fetchDelta + markRead Signature

**Files:**
- Modify: `Gus/Services/Email/EmailProviderProtocol.swift`

This task changes the protocol but will break providers until Tasks 3-4 update them. Do NOT build until Task 4 completes.

- [ ] **Step 1: Add DeltaSyncResult DTO**

In `Gus/Services/Email/EmailProviderProtocol.swift`, add after `EmailFolderDTO`:

```swift
/// Result from a delta sync query. Contains new/modified messages, removed message IDs, and the next delta token.
struct DeltaSyncResult: Sendable {
    /// New or modified messages in this delta batch
    let messages: [EmailMessageDTO]
    /// Provider message IDs that were removed from this folder (moved or deleted)
    let removedIDs: [String]
    /// The delta token URL for the next incremental sync. Store this per-folder.
    let deltaLink: String
    /// If non-nil, there are more pages — call fetchDelta with this as the deltaLink to get the next page.
    let nextPageLink: String?
}
```

- [ ] **Step 2: Add new protocol methods and update markAsRead**

In `EmailProviderProtocol`, replace the existing `markAsRead` method and add new methods. Replace:

```swift
    func markAsRead(accessToken: String, messageID: String) async throws
```

With:

```swift
    /// Mark a message as read or unread.
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws

    /// Set or clear the flag (star) on a message.
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws

    /// Whether this provider supports delta sync. If false, the sync service uses fetchMessages instead.
    var supportsDeltaSync: Bool { get }

    /// Fetch changes since the last delta token. If deltaLink is nil, performs initial full fetch for the folder.
    /// Use $select to limit fields. Follow nextPageLink until deltaLink is returned.
    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult
```

- [ ] **Step 3: Add default implementation for fetchDelta**

After the protocol definition, add a protocol extension:

```swift
extension EmailProviderProtocol {
    var supportsDeltaSync: Bool { false }

    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult {
        throw EmailProviderError.apiError(501, "Delta sync not supported by this provider")
    }
}
```

- [ ] **Step 4: Do NOT build yet — proceed to Tasks 3-4 to update providers**

---

### Task 3: Update GmailProvider + MockEmailProvider for Protocol Changes

**Files:**
- Modify: `Gus/Services/Email/GmailProvider.swift`
- Modify: `GusTests/EmailSyncTests.swift`

- [ ] **Step 1: Update GmailProvider markAsRead → markRead**

In `GmailProvider`, find the `markAsRead` method and rename it:

```swift
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {
        // Gmail: POST /messages/{id}/modify with addLabelIds/removeLabelIds. Deferred.
        throw EmailProviderError.apiError(501, "Gmail read state sync not yet supported")
    }
```

- [ ] **Step 2: Add setFlag stub to GmailProvider**

```swift
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {
        throw EmailProviderError.apiError(501, "Gmail flag sync not yet supported")
    }
```

Note: GmailProvider inherits `supportsDeltaSync = false` and the default throwing `fetchDelta` from the protocol extension, so no stub needed for those.

- [ ] **Step 3: Update MockEmailProvider**

In `GusTests/EmailSyncTests.swift`, update the `MockEmailProvider`:

1. Replace `markAsReadCalled` tracking:

```swift
    var markReadCalled = false
    var markReadIsRead: Bool?
    var setFlagCalled = false
    var setFlagValue: Bool?
    var fetchDeltaResult: DeltaSyncResult?
```

2. Replace `markAsRead` method with:

```swift
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {
        if let error = shouldThrow { throw error }
        markReadCalled = true
        markReadIsRead = isRead
    }

    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {
        if let error = shouldThrow { throw error }
        setFlagCalled = true
        setFlagValue = flagged
    }

    var supportsDeltaSync: Bool { fetchDeltaResult != nil }

    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult {
        if let error = shouldThrow { throw error }
        guard let result = fetchDeltaResult else {
            throw EmailProviderError.apiError(501, "Delta sync not supported")
        }
        return result
    }
```

3. Fix any existing tests that reference `markAsReadCalled` — rename to `markReadCalled`.

- [ ] **Step 4: Do NOT build yet — proceed to Task 4**

---

## Chunk 2: OutlookProvider Delta Implementation (Task 4)

### Task 4: OutlookProvider — fetchDelta + markRead + setFlag

**Files:**
- Modify: `Gus/Services/Email/OutlookProvider.swift`

- [ ] **Step 1: Update markAsRead → markRead with isRead parameter**

Replace the existing `markAsRead` method (around line 35-38) with:

```swift
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        try await apiPatch(url: urlString, accessToken: accessToken, json: ["isRead": isRead])
    }
```

- [ ] **Step 2: Add setFlag method**

Add after `markRead`:

```swift
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        let flagStatus = flagged ? "flagged" : "notFlagged"
        try await apiPatch(url: urlString, accessToken: accessToken, json: ["flag": ["flagStatus": flagStatus]])
    }
```

- [ ] **Step 3: Add supportsDeltaSync property**

Add to OutlookProvider class body:

```swift
    var supportsDeltaSync: Bool { true }
```

- [ ] **Step 4: Add delta response structs**

Add in the private section (after existing OutlookMessage struct and helper structs):

```swift
    // MARK: - Delta Sync

    private struct OutlookDeltaResponse: Codable {
        let value: [OutlookDeltaItem]
        let nextLink: String?
        let deltaLink: String?

        enum CodingKeys: String, CodingKey {
            case value
            case nextLink = "@odata.nextLink"
            case deltaLink = "@odata.deltaLink"
        }
    }

    private struct OutlookDeltaItem: Codable {
        // Standard message fields (present for new/modified messages)
        let id: String
        let conversationId: String?
        let from: OutlookRecipient?
        let toRecipients: [OutlookRecipient]?
        let ccRecipients: [OutlookRecipient]?
        let subject: String?
        let bodyPreview: String?
        let body: OutlookBody?
        let isRead: Bool?
        let flag: OutlookFlag?
        let receivedDateTime: String?
        let internetMessageHeaders: [OutlookHeader]?
        let parentFolderId: String?

        // Removal marker (present when message was removed from folder)
        let removed: OutlookRemovedMarker?

        var isRemoved: Bool { removed != nil }

        enum CodingKeys: String, CodingKey {
            case id, conversationId, from, toRecipients, ccRecipients
            case subject, bodyPreview, body, isRead, flag
            case receivedDateTime, internetMessageHeaders, parentFolderId
            case removed = "@removed"
        }

        /// Convert to DTO (only valid for non-removed items)
        func toDTO() -> EmailMessageDTO {
            let fromAddr = from?.emailAddress?.address ?? ""
            let fromName = from?.emailAddress?.name ?? ""
            let toList = toRecipients?.compactMap { $0.emailAddress?.address } ?? []
            let ccList = ccRecipients?.compactMap { $0.emailAddress?.address } ?? []

            var receivedAt = Date()
            if let dateStr = receivedDateTime {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                receivedAt = formatter.date(from: dateStr) ?? Date()
            }

            let listUnsubscribe = internetMessageHeaders?.first(where: { $0.name?.lowercased() == "list-unsubscribe" })?.value ?? ""

            return EmailMessageDTO(
                id: id,
                threadID: conversationId ?? "",
                fromAddress: fromAddr,
                fromName: fromName,
                toAddresses: toList,
                ccAddresses: ccList,
                subject: subject ?? "",
                bodyText: bodyPreview ?? "",
                bodyHTML: body?.content ?? "",
                snippet: bodyPreview ?? "",
                isRead: isRead ?? false,
                isStarred: flag?.flagStatus == "flagged",
                receivedAt: receivedAt,
                hasUnsubscribeLink: !listUnsubscribe.isEmpty,
                unsubscribeURL: listUnsubscribe.isEmpty ? nil : listUnsubscribe,
                parentFolderID: parentFolderId ?? ""
            )
        }
    }

    private struct OutlookRemovedMarker: Codable {
        let reason: String?
    }
```

- [ ] **Step 5: Implement fetchDelta**

Add the `fetchDelta` method to OutlookProvider (before the private section):

```swift
    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult {
        let urlString: String
        if let deltaLink = deltaLink, !deltaLink.isEmpty {
            // Subsequent sync — use stored delta token
            urlString = deltaLink
        } else {
            // Initial sync — full fetch with $select and $top
            urlString = "\(Self.baseURL)/mailFolders/\(folderID)/messages/delta?$top=200&$select=id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders,parentFolderId"
        }

        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let response = try JSONDecoder().decode(OutlookDeltaResponse.self, from: data)

        var messages: [EmailMessageDTO] = []
        var removedIDs: [String] = []

        for item in response.value {
            if item.isRemoved {
                removedIDs.append(item.id)
            } else {
                messages.append(item.toDTO())
            }
        }

        return DeltaSyncResult(
            messages: messages,
            removedIDs: removedIDs,
            deltaLink: response.deltaLink ?? "",
            nextPageLink: response.nextLink
        )
    }
```

- [ ] **Step 6: Build to verify (all provider changes together)**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit all protocol + provider changes (Tasks 2-4)**

```bash
git add Gus/Services/Email/EmailProviderProtocol.swift Gus/Services/Email/OutlookProvider.swift Gus/Services/Email/GmailProvider.swift GusTests/EmailSyncTests.swift
git commit -m "feat(email): add fetchDelta, markRead(isRead:), setFlag to provider protocol with Outlook implementation"
```

---

## Chunk 3: Sync Engine Rewrite (Tasks 5-6)

### Task 5: EmailSyncService — Delta Sync Loop + Pending Action Queue

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift`

This is the biggest task — rewriting the sync engine. Read the current file carefully before making changes.

- [ ] **Step 1: Add pending action queue properties**

Add these properties to `EmailSyncService` after the existing `folderService` property:

```swift
    /// Queue of failed server actions awaiting retry
    private var pendingActions: [PendingEmailAction] = []
    /// Provider message IDs of messages GUS just moved — suppress @removed events for these
    private var pendingMoveIDs: Set<String> = []
    /// How many pending actions are queued (for UI indicator)
    var pendingActionCount: Int { pendingActions.count }
    /// Sync cycle counter for tiered folder sync frequency
    private var syncCycleCount: Int = 0

    private static let pendingActionsPath: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appending(path: "GUS/pending-email-actions.json")
    }()
```

- [ ] **Step 2: Add pending action persistence methods**

Add these private methods:

```swift
    // MARK: - Pending Action Queue

    private func loadPendingActions() {
        guard FileManager.default.fileExists(atPath: Self.pendingActionsPath.path) else { return }
        do {
            let data = try Data(contentsOf: Self.pendingActionsPath)
            pendingActions = try JSONDecoder().decode([PendingEmailAction].self, from: data)
        } catch {
            logger.warning("Failed to load pending actions: \(error.localizedDescription)")
            pendingActions = []
        }
    }

    private func savePendingActions() {
        do {
            let dir = Self.pendingActionsPath.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(pendingActions)
            try data.write(to: Self.pendingActionsPath, options: .atomic)
        } catch {
            logger.warning("Failed to save pending actions: \(error.localizedDescription)")
        }
    }

    func queueAction(_ action: PendingEmailAction) {
        pendingActions.append(action)
        savePendingActions()
    }

    @MainActor
    private func flushPendingActions(provider: any EmailProviderProtocol, accessToken: String) async {
        guard !pendingActions.isEmpty else { return }

        var remaining: [PendingEmailAction] = []
        for var action in pendingActions {
            do {
                try await executePendingAction(action, provider: provider, accessToken: accessToken)
            } catch {
                action.retryCount += 1
                if action.retryCount < 5 {
                    remaining.append(action)
                } else {
                    logger.warning("Dropping pending action \(action.action.rawValue) for \(action.providerMessageID) after 5 retries")
                }
            }
        }
        pendingActions = remaining
        savePendingActions()
    }

    private func executePendingAction(_ action: PendingEmailAction, provider: any EmailProviderProtocol, accessToken: String) async throws {
        switch action.action {
        case .markRead:
            try await provider.markRead(accessToken: accessToken, messageID: action.providerMessageID, isRead: true)
        case .markUnread:
            try await provider.markRead(accessToken: accessToken, messageID: action.providerMessageID, isRead: false)
        case .star:
            try await provider.setFlag(accessToken: accessToken, messageID: action.providerMessageID, flagged: true)
        case .unstar:
            try await provider.setFlag(accessToken: accessToken, messageID: action.providerMessageID, flagged: false)
        case .delete:
            try await provider.delete(accessToken: accessToken, messageID: action.providerMessageID)
        case .archive:
            try await provider.archive(accessToken: accessToken, messageID: action.providerMessageID)
        case .move:
            if let folderID = action.parameters["destinationFolderID"] {
                let _ = try await provider.moveMessage(accessToken: accessToken, messageID: action.providerMessageID, destinationFolderID: folderID)
            }
        }
    }
```

- [ ] **Step 3: Add the delta sync method for a single folder**

Add this method:

```swift
    // MARK: - Delta Sync

    @MainActor
    private func syncFolderDelta(folder: EmailFolder, provider: any EmailProviderProtocol, accessToken: String, accountID: UUID, isInitialSync: Bool) async {
        let folderID = folder.folderID
        var currentDeltaLink: String? = folder.deltaLink.isEmpty ? nil : folder.deltaLink
        var totalNew = 0
        var totalRemoved = 0
        var totalUpdated = 0

        do {
            // Follow pages until we get a deltaLink (not a nextPageLink)
            var hasMorePages = true
            while hasMorePages {
                let result = try await provider.fetchDelta(
                    accessToken: accessToken,
                    folderID: folderID,
                    deltaLink: currentDeltaLink
                )

                // Process new/modified messages
                for dto in result.messages {
                    let msgID = dto.id
                    let descriptor = FetchDescriptor<EmailMessage>(
                        predicate: #Predicate { $0.providerMessageID == msgID }
                    )
                    if let existing = try? modelContext.fetch(descriptor).first {
                        // Update existing message properties (bidirectional sync)
                        existing.isRead = dto.isRead
                        existing.isStarred = dto.isStarred
                        existing.serverFolderID = dto.parentFolderID
                        totalUpdated += 1
                    } else {
                        // New message
                        let msg = EmailMessage(providerMessageID: dto.id, accountID: accountID)
                        msg.threadID = dto.threadID
                        msg.fromAddress = dto.fromAddress
                        msg.fromName = dto.fromName
                        msg.toAddresses = dto.toAddresses
                        msg.ccAddresses = dto.ccAddresses
                        msg.subject = dto.subject
                        msg.bodyText = dto.bodyText
                        msg.bodyHTML = dto.bodyHTML
                        msg.snippet = dto.snippet
                        msg.isRead = dto.isRead
                        msg.isStarred = dto.isStarred
                        msg.receivedAt = dto.receivedAt
                        msg.hasUnsubscribeLink = dto.hasUnsubscribeLink
                        msg.unsubscribeURL = dto.unsubscribeURL ?? ""
                        msg.serverFolderID = dto.parentFolderID

                        modelContext.insert(msg)

                        // Only threat-assess + classify NEW messages in Inbox, and only after initial sync
                        if !isInitialSync && folder.wellKnownName == "inbox" {
                            if let pipeline = threatPipeline {
                                await pipeline.assess(msg)
                            }
                            msg.assignGusCategory()
                        }

                        totalNew += 1
                    }
                }

                // Process removals
                for removedID in result.removedIDs {
                    // Check if this is a GUS-initiated move — if so, skip the deletion
                    if pendingMoveIDs.remove(removedID) != nil {
                        continue
                    }
                    let descriptor = FetchDescriptor<EmailMessage>(
                        predicate: #Predicate { $0.providerMessageID == removedID }
                    )
                    if let existing = try? modelContext.fetch(descriptor).first {
                        modelContext.delete(existing)
                        totalRemoved += 1
                    }
                }

                // Check for more pages vs final delta link
                if let nextPage = result.nextPageLink {
                    currentDeltaLink = nextPage
                } else {
                    // Got the final deltaLink — store it and stop paging
                    if !result.deltaLink.isEmpty {
                        folder.deltaLink = result.deltaLink
                    }
                    hasMorePages = false
                }
            }

            folder.lastSyncAt = Date()
            try? modelContext.save()

            if totalNew > 0 || totalRemoved > 0 || totalUpdated > 0 {
                logger.info("Delta sync \(folder.displayName): +\(totalNew) new, ~\(totalUpdated) updated, -\(totalRemoved) removed")
            }
        } catch {
            // Handle 410 Gone — delta token expired
            if let providerError = error as? EmailProviderError,
               case .apiError(let code, _) = providerError, code == 410 {
                logger.warning("Delta token expired for \(folder.displayName), resetting for full re-sync")
                folder.deltaLink = ""
                try? modelContext.save()
            } else {
                logger.warning("Delta sync failed for \(folder.displayName): \(error.localizedDescription)")
            }
        }
    }
```

- [ ] **Step 4: Rewrite syncAccount to use delta sync**

In `syncAccount`, replace everything AFTER the folder sync block (the `// Sync folder structure` if-let that ends around line 130) through the `account.consecutiveErrors = 0` line. Keep the token refresh logic and folder sync block untouched. Replace the `// Fetch new messages` section and everything through `account.consecutiveErrors = 0` with:

```swift
            // Delta sync for delta-capable providers
            if provider.supportsDeltaSync {
                // Flush pending action queue
                await flushPendingActions(provider: provider, accessToken: token)

                let isInitialSync = account.initialSyncCompletedAt == nil
                syncCycleCount += 1

                // Get all folders for this account
                let acctID = account.id
                let folderDescriptor = FetchDescriptor<EmailFolder>(
                    predicate: #Predicate { $0.accountID == acctID }
                )
                let folders = (try? modelContext.fetch(folderDescriptor)) ?? []

                for folder in folders {
                    // Priority folders (inbox + GUS) sync every cycle
                    // Other folders sync every 5th cycle
                    let isPriority = folder.wellKnownName == "inbox" || folder.isGusManaged
                    if !isPriority && !isInitialSync && syncCycleCount % 5 != 0 {
                        continue
                    }

                    await syncFolderDelta(
                        folder: folder,
                        provider: provider,
                        accessToken: token,
                        accountID: account.id,
                        isInitialSync: isInitialSync
                    )
                }

                if isInitialSync {
                    account.initialSyncCompletedAt = Date()
                    logger.info("Initial sync complete for \(account.emailAddress)")
                }
            } else {
                // Legacy sync for non-delta providers (Gmail)
                // Keep the ENTIRE existing fetchMessages + dedup + insert + threat assessment block as-is
                let result = try await provider.fetchMessages(
                    accessToken: token,
                    since: lastSync,
                    pageToken: nil
                )

                var newCount = 0
                for dto in result.messages {
                    if !messageExists(providerMessageID: dto.id, accountID: account.id) {
                        let msg = EmailMessage(providerMessageID: dto.id, accountID: account.id)
                        msg.threadID = dto.threadID
                        msg.fromAddress = dto.fromAddress
                        msg.fromName = dto.fromName
                        msg.toAddresses = dto.toAddresses
                        msg.ccAddresses = dto.ccAddresses
                        msg.subject = dto.subject
                        msg.bodyText = dto.bodyText
                        msg.bodyHTML = dto.bodyHTML
                        msg.snippet = dto.snippet
                        msg.isRead = dto.isRead
                        msg.isStarred = dto.isStarred
                        msg.receivedAt = dto.receivedAt
                        msg.hasUnsubscribeLink = dto.hasUnsubscribeLink
                        msg.unsubscribeURL = dto.unsubscribeURL ?? ""
                        msg.serverFolderID = dto.parentFolderID
                        modelContext.insert(msg)
                        newCount += 1

                        updateContact(emailAddress: dto.fromAddress, displayName: dto.fromName)

                        syncProgress = "Assessing message \(newCount) from \(dto.fromName.isEmpty ? dto.fromAddress : dto.fromName)..."
                        if let pipeline = threatPipeline {
                            var rawHeaders: [String: String] = [:]
                            do {
                                rawHeaders = try await provider.fetchRawHeaders(accessToken: token, messageID: dto.id)
                            } catch {
                                logger.warning("Failed to fetch headers for \(dto.id): \(error.localizedDescription)")
                            }

                            let addr = dto.fromAddress.lowercased()
                            let contactDescriptor = FetchDescriptor<EmailContact>(
                                predicate: #Predicate { $0.emailAddress == addr }
                            )
                            let contact = try? modelContext.fetch(contactDescriptor).first

                            let _ = await pipeline.assess(
                                message: msg,
                                rawHeaders: rawHeaders,
                                contact: contact,
                                modelContext: modelContext
                            )
                        }

                        msg.assignGusCategory()
                    }
                }

                account.syncCursor = result.nextPageToken
            }

            account.lastSyncAt = Date()
            account.syncStatus = .idle
            account.consecutiveErrors = 0
```

This preserves the complete Gmail legacy sync path (dedup, insert, contact update, threat assessment, GUS category assignment) while adding the delta sync path for Outlook. Keep ALL existing code above this block (token refresh, folder sync) and below it (error handling, notification posting) unchanged.

- [ ] **Step 5: Load pending actions on init**

In the `init` method of `EmailSyncService`, add:

```swift
        loadPendingActions()
```

- [ ] **Step 6: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat(email): rewrite sync engine for per-folder delta sync with pending action queue"
```

---

### Task 6: Wire UI Actions to Push to Server

**Files:**
- Modify: `Gus/ViewModels/EmailInboxViewModel.swift`
- Modify: `Gus/Services/EmailSyncService.swift`

- [ ] **Step 1: Add server push methods to EmailSyncService**

Add these public methods to `EmailSyncService`:

```swift
    // MARK: - Server Push Actions

    /// Push a read/unread state change to the server. Falls back to pending queue on failure.
    func pushMarkRead(message: EmailMessage, isRead: Bool) async {
        guard let account = accountFor(message),
              let token = accessToken(for: account),
              let provider = providerFor(account) else { return }

        do {
            try await provider.markRead(accessToken: token, messageID: message.providerMessageID, isRead: isRead)
        } catch {
            queueAction(PendingEmailAction(
                providerMessageID: message.providerMessageID,
                accountID: message.accountID,
                action: isRead ? .markRead : .markUnread
            ))
        }
    }

    /// Push a star/unstar change to the server.
    func pushSetFlag(message: EmailMessage, flagged: Bool) async {
        guard let account = accountFor(message),
              let token = accessToken(for: account),
              let provider = providerFor(account) else { return }

        do {
            try await provider.setFlag(accessToken: token, messageID: message.providerMessageID, flagged: flagged)
        } catch {
            queueAction(PendingEmailAction(
                providerMessageID: message.providerMessageID,
                accountID: message.accountID,
                action: flagged ? .star : .unstar
            ))
        }
    }

    /// Delete a message on the server (move to Deleted Items).
    func pushDelete(message: EmailMessage) async {
        guard let account = accountFor(message),
              let token = accessToken(for: account),
              let provider = providerFor(account) else { return }

        do {
            try await provider.delete(accessToken: token, messageID: message.providerMessageID)
        } catch {
            queueAction(PendingEmailAction(
                providerMessageID: message.providerMessageID,
                accountID: message.accountID,
                action: .delete
            ))
        }
    }

    /// Archive a message on the server (move to Archive folder).
    func pushArchive(message: EmailMessage) async {
        guard let account = accountFor(message),
              let token = accessToken(for: account),
              let provider = providerFor(account) else { return }

        do {
            try await provider.archive(accessToken: token, messageID: message.providerMessageID)
        } catch {
            queueAction(PendingEmailAction(
                providerMessageID: message.providerMessageID,
                accountID: message.accountID,
                action: .archive
            ))
        }
    }

    /// Move a message to a specific folder on the server.
    func pushMove(message: EmailMessage, destinationFolderID: String) async {
        guard let account = accountFor(message),
              let token = accessToken(for: account),
              let provider = providerFor(account) else { return }

        let oldID = message.providerMessageID
        do {
            let newID = try await provider.moveMessage(accessToken: token, messageID: oldID, destinationFolderID: destinationFolderID)
            // Track old ID so delta sync doesn't treat the @removed event as a deletion
            pendingMoveIDs.insert(oldID)
            // Update message with new ID if it changed
            if newID != oldID {
                message.providerMessageID = newID
            }
            message.serverFolderID = destinationFolderID
            try? modelContext.save()
        } catch {
            queueAction(PendingEmailAction(
                providerMessageID: oldID,
                accountID: message.accountID,
                action: .move,
                parameters: ["destinationFolderID": destinationFolderID]
            ))
        }
    }

    // MARK: - Helpers

    private func accountFor(_ message: EmailMessage) -> EmailAccount? {
        let accountID = message.accountID
        let descriptor = FetchDescriptor<EmailAccount>(
            predicate: #Predicate { $0.id == accountID }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func accessToken(for account: EmailAccount) -> String? {
        account.accessTokenData.flatMap { String(data: $0, encoding: .utf8) }
    }

    private func providerFor(_ account: EmailAccount) -> (any EmailProviderProtocol)? {
        switch account.provider {
        case .gmail: GmailProvider()
        case .outlook: OutlookProvider()
        }
    }
```

- [ ] **Step 2: Wire ViewModel actions to push to server**

In `Gus/ViewModels/EmailInboxViewModel.swift`, add a `syncService` property:

```swift
    var syncService: EmailSyncService?
```

Then update the existing action methods. For each method, add a `Task` that pushes to the server AFTER the local state change. Update these methods:

**markAsRead** — after `message.isRead = true; try? modelContext.save()`, add:
```swift
        if let syncService { Task { await syncService.pushMarkRead(message: message, isRead: true) } }
```

**toggleStar** — after toggling `isStarred` and saving, add:
```swift
        if let syncService { Task { await syncService.pushSetFlag(message: message, flagged: message.isStarred) } }
```

**delete** — BEFORE `modelContext.delete(message)`, add the server push (since we need the message data):
```swift
        if let syncService { Task { await syncService.pushDelete(message: message) } }
```

**archive** — after `message.isArchived = true; try? modelContext.save()`, add:
```swift
        if let syncService { Task { await syncService.pushArchive(message: message) } }
```

- [ ] **Step 3: Wire syncService in GusApp.swift**

In `Gus/GusApp.swift`, after the existing `vm.emailSyncService` setup, add:

```swift
        vm.emailInboxViewModel.syncService = vm.emailSyncService
```

(Check the exact property name — the EmailInboxViewModel may be accessible through a different path on the main ViewModel.)

- [ ] **Step 4: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/EmailSyncService.swift Gus/ViewModels/EmailInboxViewModel.swift Gus/GusApp.swift
git commit -m "feat(email): wire UI actions to push read/star/delete/archive to server with retry queue"
```

---

## Chunk 4: Tests + Verification (Tasks 7-8)

### Task 7: Delta Sync Tests

**Files:**
- Create: `GusTests/DeltaSyncTests.swift`

- [ ] **Step 1: Write delta sync tests**

Create `GusTests/DeltaSyncTests.swift`:

```swift
import XCTest
@testable import Gus

final class DeltaSyncTests: XCTestCase {

    // MARK: - DeltaSyncResult

    func testDeltaSyncResultWithMessages() {
        let dto = EmailMessageDTO(
            id: "msg1", threadID: "t1", fromAddress: "a@b.com", fromName: "A",
            toAddresses: ["b@b.com"], ccAddresses: [], subject: "Test",
            bodyText: "body", bodyHTML: "<p>body</p>", snippet: "body",
            isRead: false, isStarred: false, receivedAt: Date(),
            hasUnsubscribeLink: false, unsubscribeURL: nil, parentFolderID: "inbox123"
        )
        let result = DeltaSyncResult(
            messages: [dto], removedIDs: [], deltaLink: "https://delta.link", nextPageLink: nil
        )
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertTrue(result.removedIDs.isEmpty)
        XCTAssertEqual(result.deltaLink, "https://delta.link")
        XCTAssertNil(result.nextPageLink)
    }

    func testDeltaSyncResultWithRemovals() {
        let result = DeltaSyncResult(
            messages: [], removedIDs: ["msg1", "msg2"], deltaLink: "https://delta.link", nextPageLink: nil
        )
        XCTAssertTrue(result.messages.isEmpty)
        XCTAssertEqual(result.removedIDs.count, 2)
    }

    func testDeltaSyncResultWithPagination() {
        let result = DeltaSyncResult(
            messages: [], removedIDs: [], deltaLink: "", nextPageLink: "https://next.page"
        )
        XCTAssertEqual(result.nextPageLink, "https://next.page")
        XCTAssertTrue(result.deltaLink.isEmpty)
    }

    // MARK: - PendingEmailAction

    func testPendingEmailActionCodable() throws {
        let action = PendingEmailAction(
            providerMessageID: "msg123",
            accountID: UUID(),
            action: .markRead
        )
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(PendingEmailAction.self, from: data)
        XCTAssertEqual(decoded.providerMessageID, "msg123")
        XCTAssertEqual(decoded.action, .markRead)
        XCTAssertEqual(decoded.retryCount, 0)
    }

    func testPendingEmailActionWithParameters() throws {
        let action = PendingEmailAction(
            providerMessageID: "msg456",
            accountID: UUID(),
            action: .move,
            parameters: ["destinationFolderID": "folder789"]
        )
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(PendingEmailAction.self, from: data)
        XCTAssertEqual(decoded.action, .move)
        XCTAssertEqual(decoded.parameters["destinationFolderID"], "folder789")
    }

    func testAllActionTypes() {
        let types: [PendingActionType] = [.markRead, .markUnread, .star, .unstar, .delete, .archive, .move]
        for type in types {
            XCTAssertFalse(type.rawValue.isEmpty, "\(type) has no rawValue")
        }
        XCTAssertEqual(types.count, 7)
    }

    // MARK: - Provider Capability

    func testOutlookSupportsDeltaSync() {
        let provider = OutlookProvider()
        XCTAssertTrue(provider.supportsDeltaSync)
    }

    func testGmailDoesNotSupportDeltaSync() {
        let provider = GmailProvider()
        XCTAssertFalse(provider.supportsDeltaSync)
    }
}
```

- [ ] **Step 2: Build to verify tests compile**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add GusTests/DeltaSyncTests.swift
git commit -m "test(email): add delta sync and pending action tests"
```

---

### Task 8: Full Build & Test Verification

- [ ] **Step 1: Run full build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run all tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' 2>&1 | grep -E "(Executed|error:|FAIL)" | tail -10`
Expected: All new tests pass (pre-existing AgentScheduler failures are known/acceptable)

- [ ] **Step 3: Fix any failures and re-run**

If any test fails, fix the issue and re-run. Do not commit broken tests.

- [ ] **Step 4: Final commit if any fixes were needed**

```bash
git add -A
git commit -m "fix(email): resolve any test failures from delta sync implementation"
```

---

## Summary

| Task | Component | Files |
|------|-----------|-------|
| 1 | Data model changes (deltaLink, initialSyncCompletedAt, PendingEmailAction) | EmailFolder.swift, EmailAccount.swift, PendingEmailAction.swift |
| 2 | Protocol changes (fetchDelta, markRead, setFlag, supportsDeltaSync) | EmailProviderProtocol.swift |
| 3 | GmailProvider + MockEmailProvider protocol conformance | GmailProvider.swift, EmailSyncTests.swift |
| 4 | OutlookProvider delta implementation | OutlookProvider.swift |
| 5 | Sync engine rewrite (delta loop + pending action queue) | EmailSyncService.swift |
| 6 | Wire UI actions to push to server | EmailInboxViewModel.swift, EmailSyncService.swift, GusApp.swift |
| 7 | Delta sync + pending action tests | DeltaSyncTests.swift |
| 8 | Full build & test verification | — |
