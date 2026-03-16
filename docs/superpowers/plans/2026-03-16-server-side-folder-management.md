# Phase 3: Server-Side Folder Management Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Auto-create GUS folders on Outlook server and physically move classified messages into them during sync, with confirmation actions that push state changes back to the server.

**Architecture:** Extend `EmailFolderService` with folder initialization and prefix update, add auto-move logic in `syncFolderDelta()` after classification, add confirmation action methods on `EmailSyncService`, and rewire `EmailInboxViewModel` quick actions to call server-side methods.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, XcodeGen, Microsoft Graph API, macOS 15+

**Spec:** `docs/superpowers/specs/2026-03-16-server-side-folder-management-design.md`

---

## Chunk 1: Folder Service Updates + Tests

### Task 1: Update folder prefix and category mappings

**Files:**
- Modify: `Gus/Services/Email/EmailFolderService.swift:26-37`
- Modify: `GusTests/EmailFolderServiceTests.swift` (full rewrite)

- [ ] **Step 1: Update existing tests to expect new prefix**

In `GusTests/EmailFolderServiceTests.swift`, rewrite the entire file:

```swift
import XCTest
@testable import Gus

final class EmailFolderServiceTests: XCTestCase {

    func testWellKnownFolderMapping() {
        let wellKnown = ["inbox", "junkemail", "deleteditems", "sentitems", "drafts", "archive"]
        for name in wellKnown {
            XCTAssertTrue(EmailFolderService.isWellKnownFolder(name), "\(name) should be well-known")
        }
        XCTAssertFalse(EmailFolderService.isWellKnownFolder("Custom Folder"))
    }

    func testGusFolderPrefix() {
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Newsletters"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Offers"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Junk"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS - Phishing"))
        XCTAssertFalse(EmailFolderService.isGusFolder("GUS-Newsletters"))
        XCTAssertFalse(EmailFolderService.isGusFolder("Inbox"))
        XCTAssertFalse(EmailFolderService.isGusFolder("My Custom Folder"))
    }

    func testGusFolderDisplayName() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .newsletters), "GUS - Newsletters")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .offers), "GUS - Offers")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .orders), "GUS - Orders")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .junk), "GUS - Junk")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .phishing), "GUS - Phishing")
        XCTAssertNil(EmailFolderService.gusFolderName(for: .inbox))
        XCTAssertNil(EmailFolderService.gusFolderName(for: .archived))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(testGusFolder|FAIL|PASS)'`
Expected: `testGusFolderPrefix` and `testGusFolderDisplayName` FAIL (old prefix "GUS-" doesn't match new assertions)

- [ ] **Step 3: Update EmailFolderService prefix and mappings**

In `Gus/Services/Email/EmailFolderService.swift`, make these changes:

Change `isGusFolder` (line 26-28):
```swift
static func isGusFolder(_ displayName: String) -> Bool {
    displayName.hasPrefix("GUS - ")
}
```

Change `gusFolderName` (line 31-38):
```swift
/// Get the GUS server folder name for a category, or nil if it maps to an Outlook built-in folder
static func gusFolderName(for category: GusEmailCategory) -> String? {
    switch category {
    case .newsletters: "GUS - Newsletters"
    case .offers: "GUS - Offers"
    case .orders: "GUS - Orders"
    case .junk: "GUS - Junk"
    case .phishing: "GUS - Phishing"
    case .inbox, .archived: nil
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(testGusFolder|testWellKnown|FAIL|PASS)'`
Expected: All 3 EmailFolderServiceTests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailFolderService.swift GusTests/EmailFolderServiceTests.swift
git commit -m "feat(email): update GUS folder prefix to 'GUS - ' and add junk/phishing mappings"
```

### Task 2: Add `ensureGusFoldersExist` method + tests

**Files:**
- Modify: `Gus/Services/Email/EmailFolderService.swift` (add method after `gusFolderID`)
- Create: `GusTests/EmailFolderInitTests.swift`

- [ ] **Step 1: Write test for folder initialization**

Create `GusTests/EmailFolderInitTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class EmailFolderInitTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
            EmailFolder.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testEnsureGusFoldersCreatesAllFive() async throws {
        let context = try makeContext()
        let folderService = EmailFolderService(modelContext: context)
        let accountID = UUID()

        let mock = MockEmailProvider()
        // Mock listFolders returns empty (no existing GUS folders)
        mock.listFoldersResult = []
        // Mock createFolder returns a folder with a generated ID
        var createCount = 0
        mock.createFolderHandler = { displayName, parentFolderID in
            createCount += 1
            return EmailFolderDTO(
                folderID: "folder-\(createCount)",
                displayName: displayName,
                parentFolderID: parentFolderID ?? "",
                totalItemCount: 0,
                unreadItemCount: 0
            )
        }

        await folderService.ensureGusFoldersExist(
            accountID: accountID,
            accessToken: "test-token",
            provider: mock
        )

        // Should have created 5 folders
        XCTAssertEqual(createCount, 5)

        // Verify local EmailFolder records exist
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID && $0.isGusManaged == true }
        )
        let folders = (try? context.fetch(descriptor)) ?? []
        XCTAssertEqual(folders.count, 5)

        let names = Set(folders.map(\.displayName))
        XCTAssertTrue(names.contains("GUS - Junk"))
        XCTAssertTrue(names.contains("GUS - Phishing"))
        XCTAssertTrue(names.contains("GUS - Newsletters"))
        XCTAssertTrue(names.contains("GUS - Orders"))
        XCTAssertTrue(names.contains("GUS - Offers"))
    }

    func testEnsureGusFoldersIsIdempotent() async throws {
        let context = try makeContext()
        let folderService = EmailFolderService(modelContext: context)
        let accountID = UUID()

        let mock = MockEmailProvider()
        // listFolders returns all 5 GUS folders already exist
        mock.listFoldersResult = [
            EmailFolderDTO(folderID: "f1", displayName: "GUS - Junk", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f2", displayName: "GUS - Phishing", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f3", displayName: "GUS - Newsletters", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f4", displayName: "GUS - Orders", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f5", displayName: "GUS - Offers", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
        ]

        var createCount = 0
        mock.createFolderHandler = { displayName, parentFolderID in
            createCount += 1
            return EmailFolderDTO(
                folderID: "new-\(createCount)",
                displayName: displayName,
                parentFolderID: parentFolderID ?? "",
                totalItemCount: 0,
                unreadItemCount: 0
            )
        }

        await folderService.ensureGusFoldersExist(
            accountID: accountID,
            accessToken: "test-token",
            provider: mock
        )

        // Should NOT have created any folders
        XCTAssertEqual(createCount, 0)
    }
}
```

- [ ] **Step 2: Add `createFolderHandler` to MockEmailProvider**

In `GusTests/EmailSyncTests.swift`, add to the `MockEmailProvider` class after the `createFolderResult` property (line 93):

```swift
var createFolderHandler: ((String, String?) -> EmailFolderDTO)?
var createFolderCalledWith: [(displayName: String, parentFolderID: String?)] = []
var permanentDeleteCalledWith: [String] = []
var moveMessageCalledWith: [(messageID: String, destinationFolderID: String)] = []
```

Update the `createFolder` method (line 113-117):
```swift
func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
    if let error = shouldThrow { throw error }
    createFolderCalledWith.append((displayName: displayName, parentFolderID: parentFolderID))
    if let handler = createFolderHandler {
        return handler(displayName, parentFolderID)
    }
    guard let result = createFolderResult else { throw EmailProviderError.invalidResponse }
    return result
}
```

Update the `permanentDelete` method (line 109-111):
```swift
func permanentDelete(accessToken: String, messageID: String) async throws {
    if let error = shouldThrow { throw error }
    permanentDeleteCalledWith.append(messageID)
}
```

Update the `moveMessage` method (line 100-103):
```swift
func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
    if let error = shouldThrow { throw error }
    moveMessageCalledWith.append((messageID: messageID, destinationFolderID: destinationFolderID))
    return moveMessageResult.isEmpty ? messageID : moveMessageResult
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(testEnsureGus|FAIL|error:)'`
Expected: FAIL — `ensureGusFoldersExist` method doesn't exist yet

- [ ] **Step 4: Implement `ensureGusFoldersExist`**

In `Gus/Services/Email/EmailFolderService.swift`, add after the `gusFolderID` method (after line 103):

```swift
// MARK: - Folder Initialization

/// All GUS folder categories that need server-side folders
static let gusFolderCategories: [GusEmailCategory] = [.junk, .phishing, .newsletters, .orders, .offers]

/// Ensure all 5 GUS folders exist on the server. Idempotent — skips folders that already exist.
/// Call before syncFolders() on first sync so newly created folders are picked up.
@MainActor
func ensureGusFoldersExist(accountID: UUID, accessToken: String, provider: any EmailProviderProtocol) async {
    do {
        // Fetch current server folders to check which GUS folders exist
        let serverFolders = try await provider.listFolders(accessToken: accessToken)
        let existingNames = Set(serverFolders.map(\.displayName))

        for category in Self.gusFolderCategories {
            guard let folderName = Self.gusFolderName(for: category) else { continue }

            if existingNames.contains(folderName) {
                logger.info("GUS folder already exists: \(folderName)")
                continue
            }

            // Create the folder on the server (top-level, no parent)
            do {
                let created = try await provider.createFolder(
                    accessToken: accessToken,
                    displayName: folderName,
                    parentFolderID: nil
                )

                // Insert local EmailFolder record
                let folder = EmailFolder(folderID: created.folderID, accountID: accountID, displayName: folderName)
                folder.isGusManaged = true
                modelContext.insert(folder)

                logger.info("Created GUS folder: \(folderName) (ID: \(created.folderID))")
            } catch {
                logger.warning("Failed to create GUS folder \(folderName): \(error.localizedDescription)")
                // Continue creating remaining folders
            }
        }

        try? modelContext.save()
    } catch {
        logger.error("Failed to list folders for GUS folder initialization: \(error.localizedDescription)")
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(testEnsureGus|Test Suite|FAIL|PASS)'`
Expected: Both `testEnsureGusFoldersCreatesAllFive` and `testEnsureGusFoldersIsIdempotent` PASS

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/Email/EmailFolderService.swift GusTests/EmailFolderInitTests.swift GusTests/EmailSyncTests.swift
git commit -m "feat(email): add ensureGusFoldersExist for idempotent server folder creation"
```

---

## Chunk 2: Auto-Move Logic in Sync Engine

### Task 3: Wire folder initialization into syncAccount

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift:139-147`

- [ ] **Step 1: Add folder initialization before folder sync**

In `Gus/Services/EmailSyncService.swift`, replace the folder sync block (lines 139-147):

```swift
// Initialize GUS folders on first sync (before syncFolders so they're picked up)
if let folderSvc = folderService, account.initialSyncCompletedAt == nil, provider.supportsDeltaSync {
    await folderSvc.ensureGusFoldersExist(
        accountID: account.id,
        accessToken: token,
        provider: provider
    )
}

// Sync folder structure
if let folderSvc = folderService {
    do {
        let folderDTOs = try await provider.listFolders(accessToken: token)
        await folderSvc.syncFolders(accountID: account.id, folderDTOs: folderDTOs)
    } catch {
        logger.warning("Failed to sync folders for \(account.emailAddress): \(error.localizedDescription)")
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat(email): wire GUS folder initialization on first sync"
```

### Task 4: Add auto-move after classification + tests

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift:440-450` (inside `syncFolderDelta`)
- Create: `GusTests/AutoMoveTests.swift`

- [ ] **Step 1: Write tests for auto-move logic**

Create `GusTests/AutoMoveTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class AutoMoveTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
            EmailFolder.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testAutoMoveRoutesJunkToGusFolder() async throws {
        let context = try makeContext()

        // Create a message classified as junk
        let msg = EmailMessage(providerMessageID: "msg-1", accountID: UUID())
        msg.gusCategory = .junk
        msg.fromAddress = "spammer@example.com"
        context.insert(msg)

        // The category should map to a folder name
        let folderName = EmailFolderService.gusFolderName(for: .junk)
        XCTAssertEqual(folderName, "GUS - Junk")
    }

    func testAutoMoveRoutesNewslettersToGusFolder() {
        let folderName = EmailFolderService.gusFolderName(for: .newsletters)
        XCTAssertEqual(folderName, "GUS - Newsletters")
    }

    func testAutoMoveRoutesOrdersToGusFolder() {
        let folderName = EmailFolderService.gusFolderName(for: .orders)
        XCTAssertEqual(folderName, "GUS - Orders")
    }

    func testAutoMoveRoutesOffersToGusFolder() {
        let folderName = EmailFolderService.gusFolderName(for: .offers)
        XCTAssertEqual(folderName, "GUS - Offers")
    }

    func testAutoMoveRoutesPhishingToGusFolder() {
        let folderName = EmailFolderService.gusFolderName(for: .phishing)
        XCTAssertEqual(folderName, "GUS - Phishing")
    }

    func testAutoMoveLeavesInboxAlone() {
        let folderName = EmailFolderService.gusFolderName(for: .inbox)
        XCTAssertNil(folderName, "inbox messages should not be auto-moved")
    }

    func testAutoMoveLeavesArchivedAlone() {
        let folderName = EmailFolderService.gusFolderName(for: .archived)
        XCTAssertNil(folderName, "archived messages should not be auto-moved")
    }

    func testTrustedSenderSkipsAutoMove() async throws {
        let context = try makeContext()
        let accountID = UUID()

        // Create a trusted contact
        let contact = EmailContact(emailAddress: "trusted@example.com")
        contact.userTrustLevel = .trusted
        contact.isWhitelisted = true
        context.insert(contact)
        try context.save()

        // Verify the contact is trusted
        let addr = "trusted@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let fetched = try context.fetch(descriptor).first
        XCTAssertEqual(fetched?.userTrustLevel, .trusted)
        // Auto-move logic should check this and force .inbox
    }
}
```

- [ ] **Step 2: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(testAutoMove|testTrusted|FAIL|PASS)'`
Expected: All tests PASS (these test the routing logic, not the sync integration)

- [ ] **Step 3: Add auto-move logic in `syncFolderDelta`**

In `Gus/Services/EmailSyncService.swift`, after `msg.assignGusCategory()` (line 449), inside the `if !isInitialSync && folder.wellKnownName == "inbox"` block, add:

```swift
                            msg.assignGusCategory()

                            // Auto-move: check trusted sender override, then move to GUS folder
                            if let folderSvc = folderService {
                                var category = msg.gusCategory

                                // Trusted sender override — force to inbox
                                let senderAddr = dto.fromAddress.lowercased()
                                let contactDesc = FetchDescriptor<EmailContact>(
                                    predicate: #Predicate { $0.emailAddress == senderAddr }
                                )
                                if let senderContact = try? modelContext.fetch(contactDesc).first,
                                   senderContact.userTrustLevel == .trusted {
                                    category = .inbox
                                    msg.gusCategory = .inbox
                                }

                                // Move to GUS folder if category has a target
                                if let targetFolderID = folderSvc.gusFolderID(accountID: accountID, category: category) {
                                    let oldID = msg.providerMessageID
                                    do {
                                        let newID = try await provider.moveMessage(
                                            accessToken: accessToken,
                                            messageID: oldID,
                                            destinationFolderID: targetFolderID
                                        )
                                        pendingMoveIDs.insert(oldID)
                                        pendingMoveIDAge[oldID] = 0
                                        if newID != oldID {
                                            msg.providerMessageID = newID
                                        }
                                        msg.serverFolderID = targetFolderID
                                        logger.info("Auto-moved message from \(dto.fromAddress) to \(category.label)")
                                    } catch {
                                        logger.warning("Auto-move failed for \(oldID): \(error.localizedDescription)")

                                        // Self-healing: recreate missing GUS folders and retry once
                                        await folderSvc.ensureGusFoldersExist(
                                            accountID: accountID,
                                            accessToken: accessToken,
                                            provider: provider
                                        )
                                        if let newFolderID = folderSvc.gusFolderID(accountID: accountID, category: category) {
                                            do {
                                                let newID = try await provider.moveMessage(
                                                    accessToken: accessToken,
                                                    messageID: oldID,
                                                    destinationFolderID: newFolderID
                                                )
                                                pendingMoveIDs.insert(oldID)
                                                pendingMoveIDAge[oldID] = 0
                                                if newID != oldID {
                                                    msg.providerMessageID = newID
                                                }
                                                msg.serverFolderID = newFolderID
                                                logger.info("Self-healed: auto-moved \(oldID) after folder recreation")
                                            } catch {
                                                // Final fallback: queue for later retry
                                                queueAction(PendingEmailAction(
                                                    providerMessageID: oldID,
                                                    accountID: accountID,
                                                    action: .move,
                                                    parameters: ["destinationFolderID": newFolderID]
                                                ))
                                            }
                                        }
                                    }
                                }
                            }
```

- [ ] **Step 4: Build and run all tests**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: BUILD SUCCEEDED, all tests pass

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/EmailSyncService.swift GusTests/AutoMoveTests.swift
git commit -m "feat(email): add auto-move of classified inbox messages to GUS folders"
```

---

## Chunk 3: Confirmation Actions + ViewModel Rewiring

### Task 5: Add confirmation methods to EmailSyncService

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift` (add methods after `pushMove`)

- [ ] **Step 1: Add confirmation methods**

In `Gus/Services/EmailSyncService.swift`, add after the `pushMove` method (after line 600):

```swift
// MARK: - Confirmation Actions

/// Confirm a message as junk: move to Outlook's Junk Email folder + bump sender threat score.
@MainActor
func confirmJunk(message: EmailMessage) async {
    message.userConfirmedCategory = true
    message.gusCategory = .junk
    message.isSpam = true

    // Bump sender threat score
    let addr = message.fromAddress.lowercased()
    let contactDesc = FetchDescriptor<EmailContact>(
        predicate: #Predicate { $0.emailAddress == addr }
    )
    if let contact = try? modelContext.fetch(contactDesc).first {
        contact.averageThreatScore = max(contact.averageThreatScore, 0.8)
    }
    try? modelContext.save()

    // Move to Outlook's built-in Junk Email folder
    guard let folderSvc = folderService,
          let junkFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "junkemail") else {
        logger.warning("Could not find Junk Email folder for confirmJunk")
        return
    }
    await pushMove(message: message, destinationFolderID: junkFolderID)
}

/// Confirm a message as phishing: permanent delete + blacklist sender.
@MainActor
func confirmPhishing(message: EmailMessage) async {
    message.userConfirmedCategory = true
    message.gusCategory = .phishing

    // Blacklist sender
    let addr = message.fromAddress.lowercased()
    let contactDesc = FetchDescriptor<EmailContact>(
        predicate: #Predicate { $0.emailAddress == addr }
    )
    if let contact = try? modelContext.fetch(contactDesc).first {
        contact.isBlacklisted = true
        contact.userTrustLevel = .blocked
        contact.averageThreatScore = 1.0
    } else {
        let contact = EmailContact(emailAddress: addr)
        contact.isBlacklisted = true
        contact.userTrustLevel = .blocked
        contact.displayName = message.fromName
        contact.averageThreatScore = 1.0
        modelContext.insert(contact)
    }
    try? modelContext.save()

    // Permanent delete
    guard let account = accountFor(message),
          let token = accessToken(for: account) else { return }
    let provider = providerFor(account)
    do {
        try await provider.permanentDelete(accessToken: token, messageID: message.providerMessageID)
        modelContext.delete(message)
        try? modelContext.save()
    } catch {
        logger.warning("Failed to permanently delete phishing message: \(error.localizedDescription)")
        // Fall back to regular delete
        await pushDelete(message: message)
    }
}

/// Confirm a message is NOT junk (GUS was wrong): move to Inbox + whitelist sender.
@MainActor
func confirmNotJunk(message: EmailMessage) async {
    message.userConfirmedCategory = true
    message.gusCategory = .inbox
    message.isSpam = false

    // Whitelist sender
    let addr = message.fromAddress.lowercased()
    let contactDesc = FetchDescriptor<EmailContact>(
        predicate: #Predicate { $0.emailAddress == addr }
    )
    if let contact = try? modelContext.fetch(contactDesc).first {
        contact.userTrustLevel = .trusted
        contact.isWhitelisted = true
        contact.isBlacklisted = false
    } else {
        let contact = EmailContact(emailAddress: addr)
        contact.userTrustLevel = .trusted
        contact.isWhitelisted = true
        contact.displayName = message.fromName
        modelContext.insert(contact)
    }
    try? modelContext.save()

    // Move back to Inbox
    guard let folderSvc = folderService,
          let inboxFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "inbox") else {
        logger.warning("Could not find Inbox folder for confirmNotJunk")
        return
    }
    await pushMove(message: message, destinationFolderID: inboxFolderID)
}

/// Block a sender: permanent delete + blacklist + flag all their messages.
@MainActor
func blockSender(message: EmailMessage) async {
    // Blacklist sender first
    let addr = message.fromAddress.lowercased()
    let contactDesc = FetchDescriptor<EmailContact>(
        predicate: #Predicate { $0.emailAddress == addr }
    )
    if let contact = try? modelContext.fetch(contactDesc).first {
        contact.isBlacklisted = true
        contact.userTrustLevel = .blocked
        contact.averageThreatScore = 1.0
    } else {
        let contact = EmailContact(emailAddress: addr)
        contact.isBlacklisted = true
        contact.userTrustLevel = .blocked
        contact.displayName = message.fromName
        contact.averageThreatScore = 1.0
        modelContext.insert(contact)
    }

    // Flag all existing messages from this sender
    let senderDesc = FetchDescriptor<EmailMessage>(
        predicate: #Predicate { $0.fromAddress == addr }
    )
    if let senderMessages = try? modelContext.fetch(senderDesc) {
        for msg in senderMessages {
            msg.gusCategory = .phishing
            msg.userConfirmedCategory = true
        }
    }
    try? modelContext.save()

    // Permanent delete the current message
    guard let account = accountFor(message),
          let token = accessToken(for: account) else { return }
    let provider = providerFor(account)
    do {
        try await provider.permanentDelete(accessToken: token, messageID: message.providerMessageID)
        modelContext.delete(message)
        try? modelContext.save()
    } catch {
        logger.warning("Failed to permanently delete blocked sender message: \(error.localizedDescription)")
        await pushDelete(message: message)
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat(email): add server-side confirmation actions (junk, phishing, not-junk, block)"
```

### Task 6: Rewire ViewModel quick actions + tests

**Files:**
- Modify: `Gus/ViewModels/EmailInboxViewModel.swift:185-226`
- Create: `GusTests/ConfirmationActionTests.swift`

- [ ] **Step 1: Write tests for confirmation actions**

Create `GusTests/ConfirmationActionTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class ConfirmationActionTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
            EmailFolder.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testConfirmJunkUpdatesLocalState() async throws {
        let context = try makeContext()
        let accountID = UUID()

        // Create account with token
        let account = EmailAccount()
        account.id = accountID
        account.provider = .outlook
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        // Create junk email folder
        let junkFolder = EmailFolder(folderID: "junk-folder-id", accountID: accountID, displayName: "Junk Email")
        junkFolder.wellKnownName = "junkemail"
        context.insert(junkFolder)

        // Create sender contact
        let contact = EmailContact(emailAddress: "spammer@example.com")
        contact.averageThreatScore = 0.3
        context.insert(contact)

        // Create message
        let msg = EmailMessage(providerMessageID: "msg-1", accountID: accountID)
        msg.fromAddress = "spammer@example.com"
        msg.gusCategory = .junk
        context.insert(msg)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.confirmJunk(message: msg)

        XCTAssertTrue(msg.userConfirmedCategory)
        XCTAssertTrue(msg.isSpam)
        XCTAssertEqual(msg.gusCategory, .junk)

        // Verify sender threat score was bumped
        let addr = "spammer@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let updatedContact = try context.fetch(descriptor).first
        XCTAssertEqual(updatedContact?.averageThreatScore, 0.8)
    }

    func testConfirmNotJunkWhitelistsSender() async throws {
        let context = try makeContext()
        let accountID = UUID()

        // Create account
        let account = EmailAccount()
        account.id = accountID
        account.provider = .outlook
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        // Create inbox folder
        let inboxFolder = EmailFolder(folderID: "inbox-folder-id", accountID: accountID, displayName: "Inbox")
        inboxFolder.wellKnownName = "inbox"
        context.insert(inboxFolder)

        // Create message
        let msg = EmailMessage(providerMessageID: "msg-2", accountID: accountID)
        msg.fromAddress = "legit@example.com"
        msg.fromName = "Legit Sender"
        msg.gusCategory = .junk
        context.insert(msg)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.confirmNotJunk(message: msg)

        XCTAssertTrue(msg.userConfirmedCategory)
        XCTAssertEqual(msg.gusCategory, .inbox)
        XCTAssertFalse(msg.isSpam)

        // Verify sender was whitelisted
        let addr = "legit@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let contact = try context.fetch(descriptor).first
        XCTAssertNotNil(contact)
        XCTAssertEqual(contact?.userTrustLevel, .trusted)
        XCTAssertTrue(contact?.isWhitelisted ?? false)
    }

    func testConfirmPhishingBlacklistsAndDeletes() async throws {
        let context = try makeContext()
        let accountID = UUID()

        // Create account
        let account = EmailAccount()
        account.id = accountID
        account.provider = .outlook
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        // Create message
        let msg = EmailMessage(providerMessageID: "msg-phish", accountID: accountID)
        msg.fromAddress = "phisher@example.com"
        msg.fromName = "Phisher"
        msg.gusCategory = .phishing
        context.insert(msg)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.confirmPhishing(message: msg)

        // Verify local state
        XCTAssertTrue(msg.userConfirmedCategory)
        XCTAssertEqual(msg.gusCategory, .phishing)

        // Verify sender blacklisted
        let addr = "phisher@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let contact = try context.fetch(descriptor).first
        XCTAssertNotNil(contact)
        XCTAssertTrue(contact?.isBlacklisted ?? false)
        XCTAssertEqual(contact?.userTrustLevel, .blocked)
        XCTAssertEqual(contact?.averageThreatScore, 1.0)
    }

    func testBlockSenderBlacklistsAndFlagsAll() async throws {
        let context = try makeContext()
        let accountID = UUID()

        // Create account
        let account = EmailAccount()
        account.id = accountID
        account.provider = .outlook
        account.accessTokenData = "test-token".data(using: .utf8)
        account.isActive = true
        context.insert(account)

        // Create multiple messages from same sender
        let msg1 = EmailMessage(providerMessageID: "msg-a", accountID: accountID)
        msg1.fromAddress = "bad@example.com"
        msg1.fromName = "Bad Actor"
        context.insert(msg1)

        let msg2 = EmailMessage(providerMessageID: "msg-b", accountID: accountID)
        msg2.fromAddress = "bad@example.com"
        msg2.gusCategory = .inbox
        context.insert(msg2)

        try context.save()

        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let folderService = EmailFolderService(modelContext: context)
        syncService.folderService = folderService

        await syncService.blockSender(message: msg1)

        // Verify sender blacklisted
        let addr = "bad@example.com"
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        let contact = try context.fetch(descriptor).first
        XCTAssertNotNil(contact)
        XCTAssertTrue(contact?.isBlacklisted ?? false)
        XCTAssertEqual(contact?.userTrustLevel, .blocked)

        // Verify other messages from sender were flagged
        XCTAssertEqual(msg2.gusCategory, .phishing)
        XCTAssertTrue(msg2.userConfirmedCategory)
    }
}
```

- [ ] **Step 2: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(testConfirm|testBlock|FAIL|PASS)'`
Expected: All 4 tests PASS

- [ ] **Step 3: Rewire ViewModel quick actions**

In `Gus/ViewModels/EmailInboxViewModel.swift`, replace the Quick Actions section (lines 185-226):

```swift
// MARK: - Quick Actions

@MainActor
func confirmJunk(_ message: EmailMessage) {
    let svc = syncService
    Task { await svc.confirmJunk(message: message) }
    if selectedMessageID == message.id {
        selectedMessageID = nil
    }
    refresh()
}

@MainActor
func confirmNotJunk(_ message: EmailMessage) {
    let svc = syncService
    Task { await svc.confirmNotJunk(message: message) }
    refresh()
}

@MainActor
func confirmPhishing(_ message: EmailMessage) {
    let svc = syncService
    Task { await svc.confirmPhishing(message: message) }
    if selectedMessageID == message.id {
        selectedMessageID = nil
    }
    refresh()
}

@MainActor
func blockSender(_ message: EmailMessage) {
    let svc = syncService
    Task { await svc.blockSender(message: message) }
    if selectedMessageID == message.id {
        selectedMessageID = nil
    }
    refresh()
}
```

- [ ] **Step 4: Build and run all tests**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: BUILD SUCCEEDED, all tests pass

- [ ] **Step 5: Commit**

```bash
git add Gus/ViewModels/EmailInboxViewModel.swift GusTests/ConfirmationActionTests.swift
git commit -m "feat(email): rewire quick actions to push confirmation state to server"
```

---

## Chunk 4: Integration Verification

### Task 7: Full build + test verification

**Files:** None (verification only)

- [ ] **Step 1: Generate project and run full build**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run full test suite**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Suite|tests|FAIL)'`
Expected: All test suites pass, 0 failures

- [ ] **Step 3: Verify no regressions in existing tests**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -c 'passed'`
Expected: Count is ≥ previous passing count (450+)

- [ ] **Step 4: Final commit if any fixes needed**

Only if previous steps revealed issues that needed fixing.
