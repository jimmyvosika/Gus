# Email Active Management Phase A: Smart Folders + Threat Badges + Folder Sync

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Transform GUS's passive email inbox into an active email manager with threat-driven smart folders, visible threat badges, Outlook folder sync, and quick classification actions.

**Architecture:** Add `GusEmailCategory` enum and `serverFolderID` tracking to EmailMessage. Sync Outlook folder structure via Graph API on each sync cycle. Auto-assign messages to smart folders based on threat assessment. Show threat badges in message list/detail. Add quick action buttons (Confirm Junk, Not Junk, Block) that update local state and move messages server-side.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, Microsoft Graph API v1.0, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-16-email-active-management.md` (Sections 3.1, 3.2, 3.8, 4.1-4.2)

**Conventions:**
- camelCase enum cases with explicit snake_case raw values where needed (e.g., `case highRisk = "high_risk"`)
- All new `@Model` properties need defaults for lightweight migration
- `@Observable` ViewModels with `@unchecked Sendable`
- JSON-encoded `Data` properties for complex structures on `@Model`
- Build command: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
- Test command: `xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' 2>&1 | grep -E "(Executed|error:|FAIL)" | tail -10`

---

## File Map

### New Files
| File | Responsibility |
|------|---------------|
| `Gus/Models/EmailFolder.swift` | SwiftData model for synced Outlook folders |
| `Gus/Services/Email/EmailFolderService.swift` | Folder sync, creation, message-to-folder mapping |
| `GusTests/EmailFolderServiceTests.swift` | Tests for folder sync and mapping logic |
| `GusTests/EmailSmartFolderTests.swift` | Tests for smart folder categorization logic |

### Modified Files
| File | Changes |
|------|---------|
| `Gus/Models/ThreatEnums.swift` | Add `GusEmailCategory` enum |
| `Gus/Models/EmailMessage.swift` | Add `serverFolderID`, `serverFolderName`, `gusCategoryRaw`, `userConfirmedCategory` fields |
| `Gus/Services/Email/EmailProviderProtocol.swift` | Add `listFolders`, `moveMessage`, `markAsJunk`, `permanentDelete` protocol methods |
| `Gus/Services/Email/OutlookProvider.swift` | Implement new protocol methods for Graph API |
| `Gus/Services/Email/GmailProvider.swift` | Stub new protocol methods (Gmail support deferred) |
| `Gus/Services/EmailSyncService.swift` | Sync folders on each cycle, assign `gusCategoryRaw` after threat assessment, track `serverFolderID` |
| `Gus/ViewModels/EmailInboxViewModel.swift` | Replace `EmailInboxFilter` with `GusEmailCategory`-based smart folders, add quick action methods |
| `Gus/Views/Components/EmailSidebarView.swift` | Smart folder sidebar with threat-aware categories and unread counts |
| `Gus/Views/Components/EmailMessageRow.swift` | Add threat badge (color-coded risk pill) |
| `Gus/Views/Components/EmailMessageDetailView.swift` | Add threat assessment panel + quick action buttons |
| `Gus/Views/MainWindow/EmailInboxView.swift` | Wire new sidebar and actions |
| `Gus/GusApp.swift` | Register `EmailFolder` in schema, wire `EmailFolderService` |
| `GusTests/EmailSyncTests.swift` | Update `MockEmailProvider` with new protocol methods |
| `project.yml` | No changes needed |

---

## Chunk 1: Data Layer (Tasks 1-4)

### Task 1: GusEmailCategory Enum

**Files:**
- Modify: `Gus/Models/ThreatEnums.swift` (add at end of file, after `SenderBaseline`)

- [ ] **Step 1: Add GusEmailCategory enum**

In `Gus/Models/ThreatEnums.swift`, add at the end of the file after the `SenderBaseline` struct (after line 89):

```swift
// MARK: - GUS Email Category

enum GusEmailCategory: String, Codable, CaseIterable, Sendable {
    case inbox
    case newsletters
    case orders
    case offers
    case junk
    case phishing
    case archived

    var label: String {
        switch self {
        case .inbox: "Inbox"
        case .newsletters: "Newsletters"
        case .orders: "Orders"
        case .offers: "Offers"
        case .junk: "Junk"
        case .phishing: "Phishing"
        case .archived: "Archived"
        }
    }

    var icon: String {
        switch self {
        case .inbox: "tray"
        case .newsletters: "newspaper"
        case .orders: "shippingbox"
        case .offers: "tag"
        case .junk: "xmark.bin"
        case .phishing: "exclamationmark.shield"
        case .archived: "archivebox"
        }
    }

    var color: String {
        switch self {
        case .inbox: "#2D7FF9"      // blue
        case .newsletters: "#29C07F" // green
        case .orders: "#8B6CFF"      // violet
        case .offers: "#F6B73C"      // amber
        case .junk: "#E44BD8"        // magenta
        case .phishing: "#E44B4B"    // red
        case .archived: "#888888"    // gray
        }
    }

    /// Derive the GUS category from threat assessment + email classification
    static func categorize(threatCategory: ThreatCategory?, emailType: EmailType?, isSpam: Bool, isOrderConfirmation: Bool) -> GusEmailCategory {
        // Threat-driven categories take priority
        if let threat = threatCategory {
            switch threat {
            case .phishing, .highRisk:
                return .phishing
            case .suspicious:
                return .phishing
            case .spam:
                return .junk
            case .safe, .bulk:
                break // Fall through to email type classification
            }
        }

        // Legacy spam flag
        if isSpam { return .junk }

        // Email type classification
        if isOrderConfirmation { return .orders }
        if let type = emailType {
            switch type {
            case .newsletter, .marketing: return .newsletters
            case .order: return .orders
            case .spam: return .junk
            case .personal, .business, .notification, .social: return .inbox
            }
        }

        return .inbox
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Models/ThreatEnums.swift
git commit -m "feat(email): add GusEmailCategory enum with smart folder categorization"
```

---

### Task 2: EmailMessage Smart Folder Fields

**Files:**
- Modify: `Gus/Models/EmailMessage.swift` (add 4 fields + 2 computed properties)

- [ ] **Step 1: Add stored properties**

In `Gus/Models/EmailMessage.swift`, add after line 53 (`var threatVersion: Int = 0`):

```swift
    // MARK: - Smart Folder / Server Tracking

    /// Outlook server folder ID where this message lives
    var serverFolderID: String = ""
    /// Human-readable name of the server folder
    var serverFolderName: String = ""
    /// GUS smart folder assignment (derived from threat + classification)
    var gusCategoryRaw: String = ""
    /// Whether user has explicitly confirmed this classification
    var userConfirmedCategory: Bool = false
```

- [ ] **Step 2: Add computed property**

After the existing `isThreatAssessed` computed property (line 128), add:

```swift
    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    /// Assign smart folder category based on current threat + classification state
    func assignGusCategory() {
        let category = GusEmailCategory.categorize(
            threatCategory: threatCategory,
            emailType: emailType,
            isSpam: isSpam,
            isOrderConfirmation: isOrderConfirmation
        )
        gusCategoryRaw = category.rawValue
    }
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/EmailMessage.swift
git commit -m "feat(email): add smart folder and server folder tracking fields to EmailMessage"
```

---

### Task 3: EmailFolder Model

**Files:**
- Create: `Gus/Models/EmailFolder.swift`

- [ ] **Step 1: Write test**

Create `GusTests/EmailFolderModelTests.swift`:

```swift
import XCTest
@testable import Gus

final class EmailFolderModelTests: XCTestCase {

    func testEmailFolderDefaults() {
        let folder = EmailFolder()
        XCTAssertEqual(folder.folderID, "") // Empty until set from server
        XCTAssertEqual(folder.displayName, "")
        XCTAssertEqual(folder.parentFolderID, "")
        XCTAssertEqual(folder.wellKnownName, "")
        XCTAssertFalse(folder.isGusManaged)
        XCTAssertEqual(folder.messageCount, 0)
        XCTAssertEqual(folder.unreadCount, 0)
        XCTAssertNil(folder.lastSyncAt)
    }

    func testEmailFolderInitWithValues() {
        let folder = EmailFolder(folderID: "AAMk123", accountID: UUID(), displayName: "Inbox")
        XCTAssertEqual(folder.folderID, "AAMk123")
        XCTAssertEqual(folder.displayName, "Inbox")
    }

    func testIsWellKnown() {
        let inbox = EmailFolder(folderID: "f1", accountID: UUID(), displayName: "Inbox")
        inbox.wellKnownName = "inbox"
        XCTAssertTrue(inbox.isWellKnown)

        let custom = EmailFolder(folderID: "f2", accountID: UUID(), displayName: "My Folder")
        XCTAssertFalse(custom.isWellKnown)
    }
}
```

- [ ] **Step 2: Create the model**

Create `Gus/Models/EmailFolder.swift`:

```swift
import Foundation
import SwiftData

@Model
final class EmailFolder {
    var id: UUID = UUID()
    /// Server-provided folder ID (e.g., Outlook AAMk...)
    var folderID: String = ""
    /// Account this folder belongs to
    var accountID: UUID = UUID()
    /// Display name (e.g., "Inbox", "Junk Email", "GUS-Newsletters")
    var displayName: String = ""
    /// Parent folder ID for nested folders (empty = top-level)
    var parentFolderID: String = ""
    /// Well-known folder name: inbox, junkemail, deleteditems, archive, sentitems, drafts
    var wellKnownName: String = ""
    /// Whether GUS created this folder
    var isGusManaged: Bool = false
    /// Total messages in this folder (from server)
    var messageCount: Int = 0
    /// Unread messages in this folder (from server)
    var unreadCount: Int = 0
    /// Last time this folder was synced
    var lastSyncAt: Date? = nil

    /// Whether this is a well-known system folder
    var isWellKnown: Bool { !wellKnownName.isEmpty }

    init() {
        self.id = UUID()
    }

    init(folderID: String, accountID: UUID, displayName: String) {
        self.id = UUID()
        self.folderID = folderID
        self.accountID = accountID
        self.displayName = displayName
    }
}
```

- [ ] **Step 3: Register in GusApp schema**

In `Gus/GusApp.swift`, add `EmailFolder.self` to the schema array (around line 28-53). Add after `EmailContact.self` (line 44):

```swift
        EmailFolder.self,
```

- [ ] **Step 4: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailFolder.swift Gus/GusApp.swift GusTests/EmailFolderModelTests.swift
git commit -m "feat(email): add EmailFolder SwiftData model for server folder sync"
```

---

### Task 4: Smart Folder Categorization Tests

**Files:**
- Create: `GusTests/EmailSmartFolderTests.swift`

- [ ] **Step 1: Write categorization tests**

Create `GusTests/EmailSmartFolderTests.swift`:

```swift
import XCTest
@testable import Gus

final class EmailSmartFolderTests: XCTestCase {

    // MARK: - Threat-Driven Categorization

    func testPhishingThreatGoesToPhishing() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .phishing, emailType: .personal, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testHighRiskGoesToPhishing() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .highRisk, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testSuspiciousGoesToPhishing() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .suspicious, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testSpamThreatGoesToJunk() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .spam, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    func testSafeThreatFallsToEmailType() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .safe, emailType: .newsletter, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .newsletters)
    }

    func testBulkThreatFallsToEmailType() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .bulk, emailType: .business, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    // MARK: - Email Type Categorization

    func testNewsletterGoesToNewsletters() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .newsletter, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .newsletters)
    }

    func testMarketingGoesToNewsletters() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .marketing, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .newsletters)
    }

    func testOrderGoesToOrders() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .order, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .orders)
    }

    func testOrderConfirmationFlagGoesToOrders() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: nil, isSpam: false, isOrderConfirmation: true
        )
        XCTAssertEqual(cat, .orders)
    }

    func testSpamFlagGoesToJunk() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: nil, isSpam: true, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    func testSpamEmailTypeGoesToJunk() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .spam, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    func testPersonalGoesToInbox() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .personal, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    func testBusinessGoesToInbox() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .business, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    func testUnclassifiedGoesToInbox() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    // MARK: - Priority Order

    func testThreatOverridesEmailType() {
        // Even if emailType says "personal", phishing threat wins
        let cat = GusEmailCategory.categorize(
            threatCategory: .phishing, emailType: .personal, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testSpamFlagOverridesEmailType() {
        // isSpam flag fires after safe threat falls through, before emailType check
        let cat = GusEmailCategory.categorize(
            threatCategory: .safe, emailType: .newsletter, isSpam: true, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk) // isSpam takes priority over emailType
    }

    // MARK: - AssignGusCategory on EmailMessage

    func testAssignGusCategoryFromThreat() {
        let msg = EmailMessage(providerMessageID: "test", accountID: UUID())
        msg.threatCategoryRaw = ThreatCategory.spam.rawValue
        msg.assignGusCategory()
        XCTAssertEqual(msg.gusCategory, .junk)
    }

    func testAssignGusCategoryFromEmailType() {
        let msg = EmailMessage(providerMessageID: "test", accountID: UUID())
        msg.threatCategoryRaw = ThreatCategory.safe.rawValue
        msg.emailTypeRaw = EmailType.newsletter.rawValue
        msg.assignGusCategory()
        XCTAssertEqual(msg.gusCategory, .newsletters)
    }

    // MARK: - GusEmailCategory Properties

    func testAllCasesHaveLabels() {
        for category in GusEmailCategory.allCases {
            XCTAssertFalse(category.label.isEmpty, "\(category) has no label")
        }
    }

    func testAllCasesHaveIcons() {
        for category in GusEmailCategory.allCases {
            XCTAssertFalse(category.icon.isEmpty, "\(category) has no icon")
        }
    }

    func testAllCasesHaveColors() {
        for category in GusEmailCategory.allCases {
            XCTAssertTrue(category.color.hasPrefix("#"), "\(category) color should be hex")
        }
    }
}
```

- [ ] **Step 2: Build to verify tests compile**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add GusTests/EmailSmartFolderTests.swift
git commit -m "test(email): add smart folder categorization tests"
```

---

## Chunk 2: Provider Layer (Tasks 5-7)

### Task 5: EmailProviderProtocol — New Folder/Action Methods

**Files:**
- Modify: `Gus/Services/Email/EmailProviderProtocol.swift`

- [ ] **Step 1: Add DTOs**

In `Gus/Services/Email/EmailProviderProtocol.swift`, add after `EmailFetchResult` (after line 42):

```swift
/// DTO for email folder metadata.
struct EmailFolderDTO: Sendable {
    let folderID: String
    let displayName: String
    let parentFolderID: String
    let totalItemCount: Int
    let unreadItemCount: Int
}
```

- [ ] **Step 2: Add protocol methods**

In the `EmailProviderProtocol` protocol (before the closing `}`), add after `fetchRawHeaders`:

```swift
    /// List all mail folders for the account.
    func listFolders(accessToken: String) async throws -> [EmailFolderDTO]

    /// Move a message to a different folder. Returns the new message ID (may change on move).
    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String

    /// Report a message as junk/phishing and optionally move to junk folder.
    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws

    /// Permanently delete a message (not recoverable).
    func permanentDelete(accessToken: String, messageID: String) async throws

    /// Create a new mail folder. Returns the created folder.
    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO
```

- [ ] **Step 3: Do NOT build or commit yet**

The build will fail because providers don't conform to the new protocol methods. Proceed immediately to Tasks 6 and 7 to implement the conforming methods. The protocol changes will be committed together with the provider implementations in Task 7.

---

### Task 6: OutlookProvider — Implement New Methods

**Files:**
- Modify: `Gus/Services/Email/OutlookProvider.swift`

- [ ] **Step 1: Implement listFolders**

In `OutlookProvider`, add before the `// MARK: - Private` section:

```swift
    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] {
        let urlString = "\(Self.baseURL)/mailFolders?$top=100&$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folders = json["value"] as? [[String: Any]] else {
            return []
        }

        var result: [EmailFolderDTO] = []
        for folder in folders {
            let dto = EmailFolderDTO(
                folderID: folder["id"] as? String ?? "",
                displayName: folder["displayName"] as? String ?? "",
                parentFolderID: folder["parentFolderId"] as? String ?? "",
                totalItemCount: folder["totalItemCount"] as? Int ?? 0,
                unreadItemCount: folder["unreadItemCount"] as? Int ?? 0
            )
            result.append(dto)

            // Fetch child folders
            do {
                let childURL = "\(Self.baseURL)/mailFolders/\(dto.folderID)/childFolders?$top=50&$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount"
                if let childData = try? await apiRequest(url: childURL, accessToken: accessToken),
                   let childJSON = try? JSONSerialization.jsonObject(with: childData) as? [String: Any],
                   let children = childJSON["value"] as? [[String: Any]] {
                    for child in children {
                        result.append(EmailFolderDTO(
                            folderID: child["id"] as? String ?? "",
                            displayName: child["displayName"] as? String ?? "",
                            parentFolderID: child["parentFolderId"] as? String ?? "",
                            totalItemCount: child["totalItemCount"] as? Int ?? 0,
                            unreadItemCount: child["unreadItemCount"] as? Int ?? 0
                        ))
                    }
                }
            }
        }  // end for
        return result
    }

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/move"
        let data = try await apiPost(url: urlString, accessToken: accessToken, json: ["destinationId": destinationFolderID])
        // Move returns the new message object; extract new ID
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let newID = json["id"] as? String {
            return newID
        }
        return messageID
    }

    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {
        // Microsoft Graph: POST /me/messages/{id}/move to junkemail folder
        // The markAsJunk action is not available in v1.0, so we move to junk folder instead
        if moveToJunk {
            let _ = try await moveMessage(accessToken: accessToken, messageID: messageID, destinationFolderID: "junkemail")
        }
    }

    func permanentDelete(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        try await apiDelete(url: urlString, accessToken: accessToken)
    }

    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
        let urlString: String
        if let parentID = parentFolderID {
            urlString = "\(Self.baseURL)/mailFolders/\(parentID)/childFolders"
        } else {
            urlString = "\(Self.baseURL)/mailFolders"
        }
        let data = try await apiPost(url: urlString, accessToken: accessToken, json: ["displayName": displayName])
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return EmailFolderDTO(
                folderID: json["id"] as? String ?? "",
                displayName: json["displayName"] as? String ?? displayName,
                parentFolderID: json["parentFolderId"] as? String ?? parentFolderID ?? "",
                totalItemCount: 0,
                unreadItemCount: 0
            )
        }
        throw EmailProviderError.invalidResponse
    }
```

- [ ] **Step 2: Add apiDelete helper**

In the private section of `OutlookProvider`, add after `apiPatch`:

```swift
    @discardableResult
    private func apiDelete(url: String, accessToken: String) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw EmailProviderError.invalidResponse
        }
        if http.statusCode == 401 {
            throw EmailProviderError.unauthorized
        }
        // 204 No Content is success for DELETE
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw EmailProviderError.apiError(http.statusCode, body)
        }
        return data
    }
```

- [ ] **Step 3: Add parentFolderID to EmailMessageDTO and update providers**

In `EmailProviderProtocol.swift`, add to `EmailMessageDTO` struct after `unsubscribeURL`:

```swift
    let parentFolderID: String
```

Note: This is a non-optional `String` (empty string when not available). Every call site constructing `EmailMessageDTO` must now include this field.

In `OutlookProvider.swift`:

1. Add to `$select` parameter in `fetchMessages` (line ~10-11), append `,parentFolderId`:
```swift
        urlString += "&$select=id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders,parentFolderId"
```

2. Add to `OutlookMessage` struct (around line 203):
```swift
    let parentFolderId: String?
```

3. In `OutlookMessage.toDTO()`, add `parentFolderID: parentFolderId ?? ""` as the last parameter in the `EmailMessageDTO(...)` return.

In `GmailProvider.swift`, update all `EmailMessageDTO(...)` call sites to include `parentFolderID: ""`.

- [ ] **Step 4: Build to verify (will still fail for GmailProvider — proceed to Task 7)**

- [ ] **Step 5: Do NOT commit yet — proceed to Task 7 to complete all provider conformance**

---

### Task 7: GmailProvider Stubs + MockEmailProvider Update

**Files:**
- Modify: `Gus/Services/Email/GmailProvider.swift`
- Modify: `GusTests/EmailSyncTests.swift` (MockEmailProvider)

- [ ] **Step 1: Add stub implementations to GmailProvider**

In `GmailProvider`, add stubs for all new protocol methods. Gmail support for folders is deferred — these throw a clear error:

```swift
    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] {
        // Gmail uses labels, not folders. Deferred to Phase B.
        return []
    }

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        // Gmail uses label add/remove. Deferred to Phase B.
        throw EmailProviderError.apiError(501, "Gmail folder operations not yet supported")
    }

    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {
        // Gmail: POST /messages/{id}/modify with addLabelIds: ["SPAM"]. Deferred.
        throw EmailProviderError.apiError(501, "Gmail junk reporting not yet supported")
    }

    func permanentDelete(accessToken: String, messageID: String) async throws {
        // Gmail: DELETE /messages/{id}. Deferred.
        throw EmailProviderError.apiError(501, "Gmail permanent delete not yet supported")
    }

    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
        // Gmail uses labels. Deferred.
        throw EmailProviderError.apiError(501, "Gmail folder creation not yet supported")
    }
```

Also update `GmailProvider`'s `toDTO()` calls to include `parentFolderID: nil`.

- [ ] **Step 2: Update MockEmailProvider**

In `GusTests/EmailSyncTests.swift`, add to `MockEmailProvider`:

```swift
    var listFoldersResult: [EmailFolderDTO] = []
    var moveMessageResult: String = ""
    var createFolderResult: EmailFolderDTO?

    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] {
        if let error = shouldThrow { throw error }
        return listFoldersResult
    }

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        if let error = shouldThrow { throw error }
        return moveMessageResult.isEmpty ? messageID : moveMessageResult
    }

    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {
        if let error = shouldThrow { throw error }
    }

    func permanentDelete(accessToken: String, messageID: String) async throws {
        if let error = shouldThrow { throw error }
    }

    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
        if let error = shouldThrow { throw error }
        guard let result = createFolderResult else { throw EmailProviderError.invalidResponse }
        return result
    }
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit all provider layer changes (Tasks 5-7)**

```bash
git add Gus/Services/Email/EmailProviderProtocol.swift Gus/Services/Email/OutlookProvider.swift Gus/Services/Email/GmailProvider.swift GusTests/EmailSyncTests.swift
git commit -m "feat(email): add folder/action protocol methods with Outlook implementation and Gmail stubs"
```

---

## Chunk 3: Sync Integration (Tasks 8-9)

### Task 8: EmailFolderService

**Files:**
- Create: `Gus/Services/Email/EmailFolderService.swift`
- Create: `GusTests/EmailFolderServiceTests.swift`

- [ ] **Step 1: Write tests**

Create `GusTests/EmailFolderServiceTests.swift`:

```swift
import XCTest
@testable import Gus

final class EmailFolderServiceTests: XCTestCase {

    func testWellKnownFolderMapping() {
        // Verify well-known folder names are recognized
        let wellKnown = ["inbox", "junkemail", "deleteditems", "sentitems", "drafts", "archive"]
        for name in wellKnown {
            XCTAssertTrue(EmailFolderService.isWellKnownFolder(name), "\(name) should be well-known")
        }
        XCTAssertFalse(EmailFolderService.isWellKnownFolder("Custom Folder"))
    }

    func testGusFolderPrefix() {
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS-Newsletters"))
        XCTAssertTrue(EmailFolderService.isGusFolder("GUS-Offers"))
        XCTAssertFalse(EmailFolderService.isGusFolder("Inbox"))
        XCTAssertFalse(EmailFolderService.isGusFolder("My Custom Folder"))
    }

    func testGusFolderDisplayName() {
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .newsletters), "GUS-Newsletters")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .offers), "GUS-Offers")
        XCTAssertEqual(EmailFolderService.gusFolderName(for: .orders), "GUS-Orders")
        XCTAssertNil(EmailFolderService.gusFolderName(for: .inbox))
        XCTAssertNil(EmailFolderService.gusFolderName(for: .junk))
    }
}
```

- [ ] **Step 2: Create EmailFolderService**

Create `Gus/Services/Email/EmailFolderService.swift`:

```swift
import Foundation
import SwiftData
import os

@Observable
final class EmailFolderService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailFolderService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Folder Name Utilities

    static let wellKnownFolders: Set<String> = [
        "inbox", "junkemail", "deleteditems", "sentitems", "drafts", "archive",
        "outbox", "clutter", "conflicts", "localfailures", "serverfailures",
        "syncissues", "recoverableitemsdeletions"
    ]

    static func isWellKnownFolder(_ name: String) -> Bool {
        wellKnownFolders.contains(name.lowercased())
    }

    static func isGusFolder(_ displayName: String) -> Bool {
        displayName.hasPrefix("GUS-")
    }

    /// Get the GUS server folder name for a category, or nil if it maps to an Outlook built-in folder
    static func gusFolderName(for category: GusEmailCategory) -> String? {
        switch category {
        case .newsletters: "GUS-Newsletters"
        case .offers: "GUS-Offers"
        case .orders: "GUS-Orders"
        case .inbox, .junk, .phishing, .archived: nil
        }
    }

    // MARK: - Sync Folders

    /// Sync folder structure from provider. Creates/updates EmailFolder records.
    @MainActor
    func syncFolders(accountID: UUID, folderDTOs: [EmailFolderDTO]) {
        for dto in folderDTOs {
            let folderID = dto.folderID
            let descriptor = FetchDescriptor<EmailFolder>(
                predicate: #Predicate { $0.folderID == folderID }
            )

            if let existing = try? modelContext.fetch(descriptor).first {
                // Update
                existing.displayName = dto.displayName
                existing.parentFolderID = dto.parentFolderID
                existing.messageCount = dto.totalItemCount
                existing.unreadCount = dto.unreadItemCount
                existing.lastSyncAt = Date()
            } else {
                // Create
                let folder = EmailFolder(folderID: dto.folderID, accountID: accountID, displayName: dto.displayName)
                folder.parentFolderID = dto.parentFolderID
                folder.messageCount = dto.totalItemCount
                folder.unreadCount = dto.unreadItemCount
                folder.isGusManaged = Self.isGusFolder(dto.displayName)
                folder.lastSyncAt = Date()

                // Detect well-known folders by display name
                let nameLower = dto.displayName.lowercased()
                if nameLower == "inbox" { folder.wellKnownName = "inbox" }
                else if nameLower == "junk email" || nameLower == "junk" { folder.wellKnownName = "junkemail" }
                else if nameLower == "deleted items" || nameLower == "trash" { folder.wellKnownName = "deleteditems" }
                else if nameLower == "sent items" || nameLower == "sent" { folder.wellKnownName = "sentitems" }
                else if nameLower == "drafts" { folder.wellKnownName = "drafts" }
                else if nameLower == "archive" { folder.wellKnownName = "archive" }

                modelContext.insert(folder)
            }
        }
        try? modelContext.save()
    }

    /// Get all folders for an account, sorted by display name
    func foldersForAccount(_ accountID: UUID) -> [EmailFolder] {
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID },
            sortBy: [SortDescriptor(\.displayName)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Find the folder ID for a well-known folder (e.g., "junkemail")
    func wellKnownFolderID(accountID: UUID, wellKnownName: String) -> String? {
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID && $0.wellKnownName == wellKnownName }
        )
        return (try? modelContext.fetch(descriptor).first)?.folderID
    }

    /// Find or create a GUS-managed folder
    func gusFolderID(accountID: UUID, category: GusEmailCategory) -> String? {
        guard let folderName = Self.gusFolderName(for: category) else { return nil }
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID && $0.displayName == folderName }
        )
        return (try? modelContext.fetch(descriptor).first)?.folderID
    }
}
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/Email/EmailFolderService.swift GusTests/EmailFolderServiceTests.swift
git commit -m "feat(email): add EmailFolderService for folder sync and management"
```

---

### Task 9: EmailSyncService — Folder Sync + Auto-Categorization

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift`

- [ ] **Step 1: Add folderService property**

In `EmailSyncService`, add after `var threatPipeline: ThreatFilterPipeline?`:

```swift
    /// Folder service for syncing server folders
    var folderService: EmailFolderService?
```

- [ ] **Step 2: Add folder sync to syncAccount**

In `syncAccount`, after the token refresh block and before `// Fetch new messages`, add:

```swift
            // Sync folder structure
            if let folderSvc = folderService {
                do {
                    let folderDTOs = try await provider.listFolders(accessToken: token)
                    folderSvc.syncFolders(accountID: account.id, folderDTOs: folderDTOs)
                } catch {
                    logger.warning("Failed to sync folders for \(account.emailAddress): \(error.localizedDescription)")
                }
            }
```

- [ ] **Step 3: Track serverFolderID on new messages**

In the sync loop where new messages are created, after `msg.unsubscribeURL = dto.unsubscribeURL ?? ""` (line 126), add:

```swift
                    msg.serverFolderID = dto.parentFolderID
```

- [ ] **Step 4: Auto-assign GUS category after threat assessment**

In the sync loop, after the threat assessment block (after the `if let pipeline = threatPipeline { ... }` closing brace), add:

```swift
                    // Auto-assign smart folder category
                    msg.assignGusCategory()
```

- [ ] **Step 5: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Wire EmailFolderService in GusApp.swift**

In `Gus/GusApp.swift`, after the threat pipeline wiring (after line 165 `vm.emailSyncService.threatPipeline = threatPipeline`), add inside the `if let executor` block:

```swift
            let folderContext = ModelContext(container)
            let folderService = EmailFolderService(modelContext: folderContext)
            vm.emailSyncService.folderService = folderService
```

Actually, the folderService should be available outside the executor block too. Move it after the block:

```swift
        // Wire folder sync service
        let folderContext = ModelContext(container)
        let folderService = EmailFolderService(modelContext: folderContext)
        vm.emailSyncService.folderService = folderService
```

- [ ] **Step 7: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 8: Commit**

```bash
git add Gus/Services/EmailSyncService.swift Gus/GusApp.swift
git commit -m "feat(email): integrate folder sync and auto-categorization into sync loop"
```

---

## Chunk 4: UI — Sidebar and Message Row (Tasks 10-12)

### Task 10: Smart Folder Sidebar

**Files:**
- Modify: `Gus/ViewModels/EmailInboxViewModel.swift`
- Modify: `Gus/Views/Components/EmailSidebarView.swift`

- [ ] **Step 1: Update EmailInboxFilter to use GusEmailCategory**

In `Gus/ViewModels/EmailInboxViewModel.swift`, replace the `EmailInboxFilter` enum (lines 1-13) with:

```swift
import Foundation
import SwiftData

enum EmailInboxFilter: String, CaseIterable {
    case all = "All"
    case inbox = "Inbox"
    case newsletters = "Newsletters"
    case orders = "Orders"
    case offers = "Offers"
    case junk = "Junk"
    case phishing = "Phishing"
    case unread = "Unread"
    case starred = "Starred"

    /// Map to GusEmailCategory for predicate building
    var gusCategory: GusEmailCategory? {
        switch self {
        case .inbox: .inbox
        case .newsletters: .newsletters
        case .orders: .orders
        case .offers: .offers
        case .junk: .junk
        case .phishing: .phishing
        case .all, .unread, .starred: nil
        }
    }
}
```

- [ ] **Step 2: Rewrite the refresh method**

Replace the `refresh()` method with a simplified version using `gusCategoryRaw`:

```swift
    func refresh() {
        let predicate: Predicate<EmailMessage>

        switch selectedFilter {
        case .all:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isArchived }
            }
        case .inbox:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "inbox" && !$0.isArchived }
            } else {
                predicate = #Predicate { ($0.gusCategoryRaw == "inbox" || $0.gusCategoryRaw == "") && !$0.isArchived }
            }
        case .newsletters:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "newsletters" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "newsletters" }
            }
        case .orders:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "orders" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "orders" }
            }
        case .offers:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "offers" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "offers" }
            }
        case .junk:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && ($0.gusCategoryRaw == "junk" || $0.isSpam) }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "junk" || $0.isSpam }
            }
        case .phishing:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "phishing" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "phishing" }
            }
        case .unread:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && !$0.isRead && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isRead && !$0.isArchived }
            }
        case .starred:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.isStarred && !$0.isArchived }
            } else {
                predicate = #Predicate { $0.isStarred && !$0.isArchived }
            }
        }

        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        var results = (try? modelContext.fetch(descriptor)) ?? []

        if !searchQuery.isEmpty {
            let query = searchQuery.lowercased()
            results = results.filter {
                $0.subject.lowercased().contains(query) ||
                $0.fromAddress.lowercased().contains(query) ||
                $0.fromName.lowercased().contains(query) ||
                $0.snippet.lowercased().contains(query)
            }
        }

        messages = results
    }
```

- [ ] **Step 3: Update unreadCountFor**

Replace `unreadCountFor(filter:)`:

```swift
    func unreadCountFor(filter: EmailInboxFilter) -> Int {
        let predicate: Predicate<EmailMessage>
        switch filter {
        case .all: predicate = #Predicate { !$0.isRead && !$0.isArchived }
        case .inbox: predicate = #Predicate { !$0.isRead && ($0.gusCategoryRaw == "inbox" || $0.gusCategoryRaw == "") && !$0.isArchived }
        case .newsletters: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "newsletters" }
        case .orders: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "orders" }
        case .offers: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "offers" }
        case .junk: predicate = #Predicate { !$0.isRead && ($0.gusCategoryRaw == "junk" || $0.isSpam) }
        case .phishing: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "phishing" }
        case .unread: predicate = #Predicate { !$0.isRead && !$0.isArchived }
        case .starred: predicate = #Predicate { !$0.isRead && $0.isStarred && !$0.isArchived }
        }
        let descriptor = FetchDescriptor<EmailMessage>(predicate: predicate)
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }
```

- [ ] **Step 4: Add quick action methods**

Add to `EmailInboxViewModel` after the existing `delete` method:

```swift
    // MARK: - Quick Actions

    func confirmJunk(_ message: EmailMessage) {
        message.gusCategory = .junk
        message.userConfirmedCategory = true
        message.isSpam = true
        try? modelContext.save()
        refresh()
    }

    func confirmNotJunk(_ message: EmailMessage) {
        message.gusCategory = .inbox
        message.userConfirmedCategory = true
        message.isSpam = false
        try? modelContext.save()
        refresh()
    }

    func confirmPhishing(_ message: EmailMessage) {
        message.gusCategory = .phishing
        message.userConfirmedCategory = true
        try? modelContext.save()
        refresh()
    }

    func blockSender(_ message: EmailMessage) {
        // Mark message as phishing
        confirmPhishing(message)

        // Update contact to blocked
        let addr = message.fromAddress.lowercased()
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let contact = try? modelContext.fetch(descriptor).first {
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
        } else {
            let contact = EmailContact(emailAddress: addr)
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
            contact.displayName = message.fromName
            modelContext.insert(contact)
        }
        try? modelContext.save()
    }
```

- [ ] **Step 5: Update sidebar view**

Replace `EmailSidebarView` in `Gus/Views/Components/EmailSidebarView.swift`:

```swift
import SwiftUI

struct EmailSidebarView: View {
    @Bindable var viewModel: EmailInboxViewModel

    var body: some View {
        List(selection: Binding(
            get: { viewModel.selectedFilter.rawValue },
            set: { newValue in
                if let filter = EmailInboxFilter(rawValue: newValue) {
                    viewModel.selectedFilter = filter
                    viewModel.refresh()
                }
            }
        )) {
            Section("Accounts") {
                Button {
                    viewModel.selectedAccountID = nil
                    viewModel.refresh()
                } label: {
                    Text("All Accounts")
                        .fontWeight(viewModel.selectedAccountID == nil ? .bold : .regular)
                }

                ForEach(viewModel.accounts) { account in
                    Button {
                        viewModel.selectedAccountID = account.id
                        viewModel.refresh()
                    } label: {
                        HStack {
                            Image(systemName: account.provider == .gmail ? "envelope.fill" : "envelope.badge.fill")
                                .foregroundStyle(account.provider == .gmail ? .red : .blue)
                            Text(account.emailAddress)
                                .lineLimit(1)
                                .fontWeight(viewModel.selectedAccountID == account.id ? .bold : .regular)
                        }
                    }
                }
            }

            Section("Smart Folders") {
                ForEach(smartFolderFilters, id: \.rawValue) { filter in
                    HStack {
                        Label(filter.rawValue, systemImage: iconFor(filter))
                            .foregroundStyle(colorFor(filter))
                        Spacer()
                        let count = viewModel.unreadCountFor(filter: filter)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeColorFor(filter).opacity(0.2))
                                .foregroundStyle(badgeColorFor(filter))
                                .clipShape(Capsule())
                        }
                    }
                    .tag(filter.rawValue)
                }
            }

            Section("Other") {
                ForEach(otherFilters, id: \.rawValue) { filter in
                    HStack {
                        Label(filter.rawValue, systemImage: iconFor(filter))
                        Spacer()
                        let count = viewModel.unreadCountFor(filter: filter)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.blue.opacity(0.2))
                                .clipShape(Capsule())
                        }
                    }
                    .tag(filter.rawValue)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var smartFolderFilters: [EmailInboxFilter] {
        [.inbox, .newsletters, .orders, .offers, .junk, .phishing]
    }

    private var otherFilters: [EmailInboxFilter] {
        [.all, .unread, .starred]
    }

    private func iconFor(_ filter: EmailInboxFilter) -> String {
        switch filter {
        case .all: "tray"
        case .inbox: "tray.fill"
        case .newsletters: "newspaper"
        case .orders: "shippingbox"
        case .offers: "tag"
        case .junk: "xmark.bin"
        case .phishing: "exclamationmark.shield"
        case .unread: "envelope.badge"
        case .starred: "star"
        }
    }

    private func colorFor(_ filter: EmailInboxFilter) -> Color {
        switch filter {
        case .inbox: .blue
        case .newsletters: .green
        case .orders: .purple
        case .offers: .orange
        case .junk: .pink
        case .phishing: .red
        default: .primary
        }
    }

    private func badgeColorFor(_ filter: EmailInboxFilter) -> Color {
        switch filter {
        case .phishing: .red
        case .junk: .orange
        default: .blue
        }
    }
}
```

- [ ] **Step 6: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Gus/ViewModels/EmailInboxViewModel.swift Gus/Views/Components/EmailSidebarView.swift
git commit -m "feat(email): smart folder sidebar with threat-driven categories and quick actions"
```

---

### Task 11: Threat Badge on Message Row

**Files:**
- Modify: `Gus/Views/Components/EmailMessageRow.swift`

- [ ] **Step 1: Add threat badge to message row**

Replace the contents of `Gus/Views/Components/EmailMessageRow.swift`:

```swift
import SwiftUI

struct EmailMessageRow: View {
    let message: EmailMessage
    let onStar: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // Risk indicator (replaces simple unread dot)
            threatIndicator
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(message.fromName.isEmpty ? message.fromAddress : message.fromName)
                        .font(.headline)
                        .fontWeight(message.isRead ? .regular : .bold)
                        .lineLimit(1)

                    Spacer()

                    Text(timeAgo(message.receivedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(message.subject)
                    .font(.subheadline)
                    .fontWeight(message.isRead ? .regular : .semibold)
                    .lineLimit(1)

                Text(message.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            VStack(spacing: 4) {
                Button(action: onStar) {
                    Image(systemName: message.isStarred ? "star.fill" : "star")
                        .foregroundStyle(message.isStarred ? .yellow : .secondary)
                }
                .buttonStyle(.plain)

                threatBadge
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Threat Indicator

    @ViewBuilder
    private var threatIndicator: some View {
        if !message.isRead {
            Circle()
                .fill(threatDotColor)
                .frame(width: 8, height: 8)
        } else {
            Circle()
                .fill(.clear)
                .frame(width: 8, height: 8)
        }
    }

    private var threatDotColor: Color {
        guard let category = message.threatCategory else { return .blue }
        switch category {
        case .safe: return .blue
        case .bulk: return .blue
        case .spam: return .orange
        case .suspicious: return .yellow
        case .phishing: return .red
        case .highRisk: return .red
        }
    }

    // MARK: - Threat Badge

    @ViewBuilder
    private var threatBadge: some View {
        if let category = message.threatCategory {
            switch category {
            case .safe:
                EmptyView()
            case .bulk:
                badgePill("Bulk", color: .gray)
            case .spam:
                badgePill("Spam", color: .orange)
            case .suspicious:
                badgePill("Suspicious", color: .yellow)
            case .phishing:
                badgePill("Phishing", color: .red)
            case .highRisk:
                HStack(spacing: 2) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 8))
                    Text("DANGER")
                        .font(.system(size: 8, weight: .bold))
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.red.opacity(0.2))
                .foregroundStyle(.red)
                .clipShape(Capsule())
            }
        } else if let type = message.emailType {
            badgePill(type.label, color: colorForEmailType(type))
        }
    }

    private func badgePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func timeAgo(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "Just now" }
        if interval < 3600 { return "\(Int(interval / 60))m" }
        if interval < 86400 { return "\(Int(interval / 3600))h" }
        if interval < 604800 { return "\(Int(interval / 86400))d" }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        return formatter.string(from: date)
    }

    private func colorForEmailType(_ type: EmailType) -> Color {
        switch type {
        case .personal: .blue
        case .business: .purple
        case .newsletter: .green
        case .marketing: .orange
        case .notification: .cyan
        case .order: .brown
        case .social: .pink
        case .spam: .red
        }
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/EmailMessageRow.swift
git commit -m "feat(email): add threat badges and risk indicators to message row"
```

---

### Task 12: Threat Assessment Panel in Detail View

**Files:**
- Modify: `Gus/Views/Components/EmailMessageDetailView.swift`

- [ ] **Step 1: Add threat assessment panel and quick actions**

In `EmailMessageDetailView`, add a `threatPanel` view and quick action callbacks. Replace the file:

```swift
import SwiftUI
import WebKit

struct EmailMessageDetailView: View {
    let message: EmailMessage
    let onArchive: () -> Void
    let onDelete: () -> Void
    let onStar: () -> Void
    var onConfirmJunk: (() -> Void)? = nil
    var onConfirmNotJunk: (() -> Void)? = nil
    var onBlockSender: (() -> Void)? = nil

    @State private var showThreatDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 8) {
                Text(message.subject)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .textSelection(.enabled)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text("From:")
                                .foregroundStyle(.secondary)
                            Text(message.fromName.isEmpty ? message.fromAddress : "\(message.fromName) <\(message.fromAddress)>")
                                .textSelection(.enabled)
                        }
                        .font(.subheadline)

                        if !message.toAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("To:")
                                    .foregroundStyle(.secondary)
                                Text(message.toAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }

                        if !message.ccAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("CC:")
                                    .foregroundStyle(.secondary)
                                Text(message.ccAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }
                    }

                    Spacer()

                    Text(message.receivedAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Classification + actions row
                HStack(spacing: 12) {
                    // Threat badge
                    if let threat = message.threatCategory, threat != .safe {
                        threatCategoryBadge(threat)
                    }

                    // Risk score
                    if message.riskScore > 0 {
                        Text("Risk: \(message.riskScore)")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(riskScoreColor.opacity(0.1))
                            .foregroundStyle(riskScoreColor)
                            .clipShape(Capsule())
                    }

                    if let type = message.emailType {
                        Label(type.label, systemImage: type.icon)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.secondary.opacity(0.1))
                            .clipShape(Capsule())
                    }

                    if message.userConfirmedCategory {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .help("User confirmed classification")
                    }

                    Spacer()

                    // Standard actions
                    HStack(spacing: 8) {
                        Button(action: onStar) {
                            Image(systemName: message.isStarred ? "star.fill" : "star")
                                .foregroundStyle(message.isStarred ? .yellow : .secondary)
                        }
                        .buttonStyle(.plain)

                        Button(action: onArchive) {
                            Image(systemName: "archivebox")
                        }
                        .buttonStyle(.plain)
                        .help("Archive")

                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("Delete")
                    }
                }

                // Quick action buttons for threat-assessed messages
                if message.isThreatAssessed {
                    HStack(spacing: 8) {
                        if let onJunk = onConfirmJunk {
                            Button("Confirm Junk") { onJunk() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.orange)
                        }

                        if let onNotJunk = onConfirmNotJunk {
                            Button("Not Junk") { onNotJunk() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.green)
                        }

                        if let onBlock = onBlockSender {
                            Button("Block Sender") { onBlock() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.red)
                        }

                        Spacer()

                        Button {
                            withAnimation { showThreatDetails.toggle() }
                        } label: {
                            Label("Details", systemImage: showThreatDetails ? "chevron.up" : "chevron.down")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Collapsible threat details
                if showThreatDetails && message.isThreatAssessed {
                    threatDetailsPanel
                }
            }
            .padding()

            Divider()

            // Body
            if !message.bodyHTML.isEmpty {
                EmailHTMLView(html: message.bodyHTML)
            } else {
                ScrollView {
                    Text(message.bodyText)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - Threat Badge

    private func threatCategoryBadge(_ threat: ThreatCategory) -> some View {
        let (text, color): (String, Color) = switch threat {
        case .safe: ("Safe", .green)
        case .bulk: ("Bulk", .gray)
        case .spam: ("Spam", .orange)
        case .suspicious: ("Suspicious", .yellow)
        case .phishing: ("Phishing", .red)
        case .highRisk: ("HIGH RISK", .red)
        }
        return HStack(spacing: 4) {
            if threat == .phishing || threat == .highRisk {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.caption2)
            }
            Text(text)
                .font(.caption)
                .fontWeight(threat == .highRisk ? .bold : .medium)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.15))
        .foregroundStyle(color)
        .clipShape(Capsule())
    }

    private var riskScoreColor: Color {
        let score = message.riskScore
        if score >= 70 { return .red }
        if score >= 50 { return .orange }
        if score >= 30 { return .yellow }
        return .green
    }

    // MARK: - Threat Details Panel

    private var threatDetailsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            if let intent = message.aiIntent {
                HStack {
                    Text("AI Intent:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(intent.rawValue)
                        .font(.caption)
                        .fontWeight(.medium)
                }
            }

            if !message.threatReasons.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reasons:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(message.threatReasons, id: \.self) { reason in
                        Text("  \u{2022} \(reason)")
                            .font(.caption)
                    }
                }
            }

            if !message.ruleHits.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(message.ruleHits, id: \.self) { hit in
                            Text(hit)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: {
                    Text("Rule Hits (\(message.ruleHits.count))")
                        .font(.caption)
                }
            }

            HStack(spacing: 12) {
                if message.aiConfidenceMalicious > 0 {
                    Text("Malicious: \(Int(message.aiConfidenceMalicious * 100))%")
                        .font(.caption2)
                        .foregroundStyle(message.aiConfidenceMalicious > 0.5 ? .red : .secondary)
                }
                if message.aiConfidenceBulk > 0 {
                    Text("Bulk: \(Int(message.aiConfidenceBulk * 100))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if message.aiConfidencePersonal > 0 {
                    Text("Personal: \(Int(message.aiConfidencePersonal * 100))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct EmailHTMLView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let styledHTML = """
        <html>
        <head>
        <style>
            body {
                font-family: -apple-system, BlinkMacSystemFont, sans-serif;
                font-size: 14px;
                line-height: 1.5;
                padding: 16px;
                color: #333;
                max-width: 100%;
                overflow-x: hidden;
            }
            @media (prefers-color-scheme: dark) {
                body { color: #e0e0e0; background: #1e1e1e; }
                a { color: #6db3f2; }
            }
            img { max-width: 100%; height: auto; }
        </style>
        </head>
        <body>\(html)</body>
        </html>
        """
        webView.loadHTMLString(styledHTML, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                return .cancel
            }
            return .allow
        }
    }
}
```

- [ ] **Step 2: Wire quick actions in EmailInboxView**

In `Gus/Views/MainWindow/EmailInboxView.swift`, update the detail view to pass quick action callbacks. Replace the detail section (around line 115-128):

```swift
        } detail: {
            if let message = viewModel.selectedMessage {
                EmailMessageDetailView(
                    message: message,
                    onArchive: { viewModel.archive(message) },
                    onDelete: { viewModel.delete(message) },
                    onStar: { viewModel.toggleStar(message) },
                    onConfirmJunk: { viewModel.confirmJunk(message) },
                    onConfirmNotJunk: { viewModel.confirmNotJunk(message) },
                    onBlockSender: { viewModel.blockSender(message) }
                )
            } else {
                ContentUnavailableView(
                    "Select an Email",
                    systemImage: "envelope",
                    description: Text("Choose an email from the list to view its contents.")
                )
            }
        }
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Components/EmailMessageDetailView.swift Gus/Views/MainWindow/EmailInboxView.swift
git commit -m "feat(email): add threat assessment panel and quick actions to email detail view"
```

---

## Chunk 5: Verification (Task 13)

### Task 13: Full Build & Test Verification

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
git commit -m "fix(email): resolve any test failures from Phase A implementation"
```

---

## Summary

| Task | Component | Files |
|------|-----------|-------|
| 1 | GusEmailCategory enum | ThreatEnums.swift |
| 2 | EmailMessage smart folder fields | EmailMessage.swift |
| 3 | EmailFolder model | EmailFolder.swift, GusApp.swift |
| 4 | Smart folder categorization tests | EmailSmartFolderTests.swift |
| 5 | Protocol new methods | EmailProviderProtocol.swift |
| 6 | OutlookProvider implementation | OutlookProvider.swift |
| 7 | GmailProvider stubs + mock update | GmailProvider.swift, EmailSyncTests.swift |
| 8 | EmailFolderService | EmailFolderService.swift |
| 9 | Sync integration (folders + auto-categorize) | EmailSyncService.swift, GusApp.swift |
| 10 | Smart folder sidebar + quick actions | EmailInboxViewModel.swift, EmailSidebarView.swift |
| 11 | Threat badge on message row | EmailMessageRow.swift |
| 12 | Threat panel + quick actions in detail | EmailMessageDetailView.swift, EmailInboxView.swift |
| 13 | Full build & test verification | — |
