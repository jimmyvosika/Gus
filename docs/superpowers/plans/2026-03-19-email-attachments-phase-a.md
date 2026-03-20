# Email Attachments Phase A — Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add email attachment display, context-aware downloading, thumbnail previews, and Quick Look integration to GUS.

**Architecture:** New `EmailAttachment` SwiftData model linked to `EmailMessage` via local UUID. `AttachmentDownloadPolicy` struct decides download/quarantine/defer based on threat + trust. `EmailAttachmentService` orchestrates downloads. Provider protocol extended with two new methods. UI adds attachment indicators in message rows, a header badge, and a floating drawer with chips + thumbnail strip.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, macOS 15+, Microsoft Graph API, Gmail API, QuickLook framework, PDFKit

**Spec:** `docs/superpowers/specs/2026-03-19-email-attachments-phase-a-design.md`

---

## Chunk 1: Data Model + Enums + Policy

### Task 1: Create `AttachmentDownloadStatus` enum

**Files:**
- Create: `Gus/Models/AttachmentDownloadStatus.swift`

- [ ] **Step 1: Create the enum file**

```swift
// Gus/Models/AttachmentDownloadStatus.swift
import Foundation

enum AttachmentDownloadStatus: String, Codable, CaseIterable, Sendable {
    case notDownloaded
    case downloading
    case downloaded
    case quarantined
    case failed
}
```

- [ ] **Step 2: Verify it compiles**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Models/AttachmentDownloadStatus.swift
git commit -m "feat: add AttachmentDownloadStatus enum for attachment lifecycle"
```

### Task 2: Create `AttachmentFileType` helper

**Files:**
- Create: `Gus/Models/AttachmentFileType.swift`

- [ ] **Step 1: Write the test**

Create `GusTests/AttachmentFileTypeTests.swift`:

```swift
import XCTest
@testable import Gus

final class AttachmentFileTypeTests: XCTestCase {
    func testImageExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "photo.jpg"), .image)
        XCTAssertEqual(AttachmentFileType.from(filename: "PHOTO.PNG"), .image)
        XCTAssertEqual(AttachmentFileType.from(filename: "file.heic"), .image)
    }

    func testPDFExtension() {
        XCTAssertEqual(AttachmentFileType.from(filename: "report.pdf"), .pdf)
    }

    func testSpreadsheetExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "data.xlsx"), .spreadsheet)
        XCTAssertEqual(AttachmentFileType.from(filename: "export.csv"), .spreadsheet)
    }

    func testDocumentExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "memo.docx"), .document)
        XCTAssertEqual(AttachmentFileType.from(filename: "notes.txt"), .document)
    }

    func testCodeExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "app.swift"), .code)
        XCTAssertEqual(AttachmentFileType.from(filename: "index.html"), .code)
    }

    func testArchiveExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "backup.zip"), .archive)
    }

    func testMediaExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "video.mp4"), .media)
        XCTAssertEqual(AttachmentFileType.from(filename: "song.mp3"), .media)
    }

    func testGenericFallback() {
        XCTAssertEqual(AttachmentFileType.from(filename: "unknown.xyz"), .generic)
        XCTAssertEqual(AttachmentFileType.from(filename: "noextension"), .generic)
    }

    func testMIMEFallback() {
        XCTAssertEqual(AttachmentFileType.from(filename: "file", contentType: "image/jpeg"), .image)
        XCTAssertEqual(AttachmentFileType.from(filename: "file", contentType: "application/pdf"), .pdf)
    }

    func testSFSymbolName() {
        XCTAssertEqual(AttachmentFileType.image.sfSymbol, "photo")
        XCTAssertEqual(AttachmentFileType.pdf.sfSymbol, "doc.richtext")
        XCTAssertEqual(AttachmentFileType.spreadsheet.sfSymbol, "tablecells")
        XCTAssertEqual(AttachmentFileType.generic.sfSymbol, "paperclip")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing GusTests/AttachmentFileTypeTests 2>&1 | tail -5`
Expected: FAIL — `AttachmentFileType` not defined

- [ ] **Step 3: Implement `AttachmentFileType`**

```swift
// Gus/Models/AttachmentFileType.swift
import Foundation

enum AttachmentFileType: String, Codable, CaseIterable, Sendable {
    case image
    case pdf
    case spreadsheet
    case document
    case presentation
    case code
    case archive
    case media
    case generic

    var sfSymbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .spreadsheet: "tablecells"
        case .document: "doc.text"
        case .presentation: "rectangle.on.rectangle"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .archive: "doc.zipper"
        case .media: "play.rectangle"
        case .generic: "paperclip"
        }
    }

    private static let extensionMap: [String: AttachmentFileType] = [
        "jpg": .image, "jpeg": .image, "png": .image, "gif": .image,
        "heic": .image, "webp": .image, "bmp": .image, "tiff": .image,
        "pdf": .pdf,
        "xlsx": .spreadsheet, "xls": .spreadsheet, "csv": .spreadsheet, "tsv": .spreadsheet,
        "docx": .document, "doc": .document, "txt": .document, "rtf": .document, "pages": .document,
        "pptx": .presentation, "ppt": .presentation, "key": .presentation,
        "js": .code, "py": .code, "php": .code, "swift": .code, "html": .code,
        "css": .code, "json": .code, "xml": .code, "yml": .code, "yaml": .code,
        "zip": .archive, "rar": .archive, "7z": .archive, "tar": .archive, "gz": .archive,
        "mp3": .media, "mp4": .media, "mov": .media, "wav": .media,
        "avi": .media, "mkv": .media, "m4a": .media,
    ]

    private static let mimeMap: [String: AttachmentFileType] = [
        "image": .image,
        "audio": .media,
        "video": .media,
    ]

    static func from(filename: String, contentType: String = "") -> AttachmentFileType {
        let ext = (filename as NSString).pathExtension.lowercased()
        if let match = extensionMap[ext] { return match }

        // MIME type fallback
        if contentType.contains("pdf") { return .pdf }
        let mimePrefix = contentType.components(separatedBy: "/").first ?? ""
        if let match = mimeMap[mimePrefix] { return match }

        return .generic
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing GusTests/AttachmentFileTypeTests 2>&1 | tail -5`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AttachmentFileType.swift GusTests/AttachmentFileTypeTests.swift
git commit -m "feat: add AttachmentFileType with SF Symbol mapping and extension/MIME detection"
```

### Task 3: Create `EmailAttachment` SwiftData model

**Files:**
- Create: `Gus/Models/EmailAttachment.swift`
- Modify: `Gus/Models/EmailMessage.swift` — add `hasAttachments: Bool = false`

- [ ] **Step 1: Create the model**

```swift
// Gus/Models/EmailAttachment.swift
import Foundation
import SwiftData

@Model
final class EmailAttachment {
    var id: UUID = UUID()
    var localMessageID: UUID = UUID()
    var providerAttachmentID: String = ""
    var filename: String = ""
    var contentType: String = ""
    var fileSize: Int = 0
    var isInline: Bool = false
    var downloadStatusRaw: String = AttachmentDownloadStatus.notDownloaded.rawValue
    var localFileURL: String = ""
    var thumbnailData: Data? = nil
    var downloadError: String = ""
    var downloadedAt: Date? = nil

    init() {}

    var downloadStatus: AttachmentDownloadStatus {
        get { AttachmentDownloadStatus(rawValue: downloadStatusRaw) ?? .notDownloaded }
        set { downloadStatusRaw = newValue.rawValue }
    }

    var fileType: AttachmentFileType {
        AttachmentFileType.from(filename: filename, contentType: contentType)
    }

    var formattedFileSize: String {
        if fileSize < 1024 { return "\(fileSize) B" }
        if fileSize < 1024 * 1024 { return "\(fileSize / 1024) KB" }
        return String(format: "%.1f MB", Double(fileSize) / (1024 * 1024))
    }

    var localURL: URL? {
        localFileURL.isEmpty ? nil : URL(fileURLWithPath: localFileURL)
    }
}
```

- [ ] **Step 2: Add `hasAttachments` to `EmailMessage`**

In `Gus/Models/EmailMessage.swift`, add after the last property (before `init()`):

```swift
var hasAttachments: Bool = false
```

- [ ] **Step 3: Add `EmailAttachment` to any SwiftData schema registrations**

Search for `Schema([` in the codebase and add `EmailAttachment.self` to each schema array. This includes:
- `GusApp.swift` (main app schema)
- Any test helpers that create `ModelContainer`

- [ ] **Step 4: Verify it compiles**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailAttachment.swift Gus/Models/EmailMessage.swift
git commit -m "feat: add EmailAttachment SwiftData model and hasAttachments flag on EmailMessage"
```

### Task 4: Create `AttachmentDownloadPolicy`

**Files:**
- Create: `Gus/Services/Email/AttachmentDownloadPolicy.swift`
- Create: `GusTests/AttachmentDownloadPolicyTests.swift`

- [ ] **Step 1: Write the tests**

```swift
// GusTests/AttachmentDownloadPolicyTests.swift
import XCTest
@testable import Gus

final class AttachmentDownloadPolicyTests: XCTestCase {

    func testPhishingAlwaysQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .phishing, senderTrust: .trusted, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testHighRiskAlwaysQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .highRisk, senderTrust: .neutral, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testSpamQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .spam, senderTrust: .neutral, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testBlockedSenderQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .blocked, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testSuspiciousTrustedDownloads() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .suspicious, senderTrust: .trusted, fileSize: 10_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testSuspiciousNeutralDefers() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .suspicious, senderTrust: .neutral, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .notDownloaded)
    }

    func testSafeTrustedDownloadsEagerly() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .trusted, fileSize: 50_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testSafeNeutralSmallFileDownloads() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .neutral, fileSize: 1_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testSafeNeutralLargeFileDefers() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .neutral, fileSize: 3_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .notDownloaded)
    }

    func testAutomationRuleOverridesSize() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .neutral, fileSize: 50_000_000, hasAutomationRule: true
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testAutomationRuleDoesNotOverridePhishing() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .phishing, senderTrust: .neutral, fileSize: 100, hasAutomationRule: true
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testNilThreatCategoryTreatedAsSafe() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: nil, senderTrust: .neutral, fileSize: 500_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing GusTests/AttachmentDownloadPolicyTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Implement the policy**

```swift
// Gus/Services/Email/AttachmentDownloadPolicy.swift
import Foundation

struct AttachmentDownloadPolicy {
    /// 2MB threshold for auto-download of neutral-sender attachments
    static let autoDownloadThreshold: Int = 2 * 1024 * 1024

    static func decide(
        threatCategory: ThreatCategory?,
        senderTrust: TrustLevel,
        fileSize: Int,
        hasAutomationRule: Bool
    ) -> AttachmentDownloadStatus {
        // Blocked senders: always quarantine
        if senderTrust == .blocked || senderTrust == .phishingReported {
            return .quarantined
        }

        // Threat-based decisions
        if let threat = threatCategory {
            switch threat {
            case .phishing, .highRisk:
                return .quarantined
            case .spam:
                return .quarantined
            case .suspicious:
                return senderTrust == .trusted ? .downloaded : .notDownloaded
            case .safe, .bulk:
                break // Fall through to trust-based logic
            }
        }

        // Trusted senders: always download
        if senderTrust == .trusted {
            return .downloaded
        }

        // Automation rule override: download regardless of size
        if hasAutomationRule {
            return .downloaded
        }

        // Neutral sender, safe email: size-based threshold
        return fileSize <= autoDownloadThreshold ? .downloaded : .notDownloaded
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing GusTests/AttachmentDownloadPolicyTests 2>&1 | tail -5`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/AttachmentDownloadPolicy.swift GusTests/AttachmentDownloadPolicyTests.swift
git commit -m "feat: add AttachmentDownloadPolicy with threat/trust-based download decisions"
```

## Chunk 2: Provider Protocol + DTO Changes

### Task 5: Add `hasAttachments` to DTOs and Codable structs

**Files:**
- Modify: `Gus/Services/Email/EmailProviderProtocol.swift` — add `hasAttachments` to `EmailMessageDTO`, add `AttachmentDTO` struct, add 2 new protocol methods
- Modify: `Gus/Services/Email/OutlookProvider.swift` — add `hasAttachments` to `OutlookMessage`, `OutlookDeltaItem`, their `toDTO()` methods, and the `$select` strings
- Modify: `Gus/Services/Email/GmailProvider.swift` — add `hasAttachments` detection in `toDTO()`
- Modify: `GusTests/EmailSyncTests.swift` — add 2 new method stubs to `MockEmailProvider`

- [ ] **Step 1: Add `hasAttachments` to `EmailMessageDTO`**

In `Gus/Services/Email/EmailProviderProtocol.swift`, add to the `EmailMessageDTO` struct:

```swift
var hasAttachments: Bool = false
```

- [ ] **Step 2: Add `AttachmentDTO` struct**

In the same file, after `EmailMessageDTO`, add:

```swift
struct AttachmentDTO: Sendable {
    let id: String
    let filename: String
    let contentType: String
    let fileSize: Int
    let isInline: Bool
}
```

- [ ] **Step 3: Add protocol methods**

In `EmailProviderProtocol`, add:

```swift
func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO]
func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data
```

- [ ] **Step 4: Add stubs to `MockEmailProvider` in `GusTests/EmailSyncTests.swift`**

```swift
var fetchAttachmentMetadataResult: [AttachmentDTO] = []
var downloadAttachmentResult: Data = Data()

func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO] {
    if let error = shouldThrow { throw error }
    return fetchAttachmentMetadataResult
}

func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data {
    if let error = shouldThrow { throw error }
    return downloadAttachmentResult
}
```

- [ ] **Step 5: Update `OutlookMessage` Codable struct**

In `Gus/Services/Email/OutlookProvider.swift`, add to the `OutlookMessage` struct properties:

```swift
let hasAttachments: Bool?
```

In `OutlookMessage.toDTO()`, add to the DTO construction:

```swift
hasAttachments: hasAttachments ?? false
```

- [ ] **Step 6: Update `OutlookDeltaItem` Codable struct**

Same pattern — add `let hasAttachments: Bool?` to properties and pass through in `toDTO()`.

- [ ] **Step 7: Add `hasAttachments` to `$select` strings**

In `fetchMessages()` (line ~11) and `fetchDelta()` (line ~196), add `hasAttachments` to the `$select` query parameter:

```
$select=id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders,parentFolderId,hasAttachments
```

- [ ] **Step 8: Update GmailProvider**

In `GmailProvider`'s `GmailMessage.toDTO()`, detect attachments by checking MIME parts for non-body attachments with filenames. Add `hasAttachments` to the DTO construction.

- [ ] **Step 9: Implement `fetchAttachmentMetadata` in OutlookProvider**

```swift
func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO] {
    let url = URL(string: "https://graph.microsoft.com/v1.0/me/messages/\(messageID)/attachments?$select=id,name,contentType,size,isInline")!
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
        throw EmailProviderError.apiError((response as? HTTPURLResponse)?.statusCode ?? 0, "Failed to fetch attachments")
    }
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let values = json["value"] as? [[String: Any]] else {
        return []
    }
    return values.compactMap { item in
        guard let id = item["id"] as? String,
              let name = item["name"] as? String else { return nil }
        return AttachmentDTO(
            id: id,
            filename: name,
            contentType: item["contentType"] as? String ?? "application/octet-stream",
            fileSize: item["size"] as? Int ?? 0,
            isInline: item["isInline"] as? Bool ?? false
        )
    }
}
```

- [ ] **Step 10: Implement `downloadAttachment` in OutlookProvider**

```swift
func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data {
    let url = URL(string: "https://graph.microsoft.com/v1.0/me/messages/\(messageID)/attachments/\(attachmentID)")!
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
        throw EmailProviderError.apiError((response as? HTTPURLResponse)?.statusCode ?? 0, "Failed to download attachment")
    }
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let contentBytes = json["contentBytes"] as? String,
          let decoded = Data(base64Encoded: contentBytes) else {
        throw EmailProviderError.invalidResponse
    }
    return decoded
}
```

- [ ] **Step 11: Implement both methods in GmailProvider**

Stub implementations that extract from MIME parts (fetchAttachmentMetadata) and call Gmail's attachment endpoint (downloadAttachment).

- [ ] **Step 12: Verify it compiles**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 13: Run existing tests to verify nothing broke**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | grep -E "Test Suite|Executed|FAIL" | tail -10`
Expected: All existing tests pass

- [ ] **Step 14: Commit**

```bash
git add Gus/Services/Email/EmailProviderProtocol.swift Gus/Services/Email/OutlookProvider.swift Gus/Services/Email/GmailProvider.swift GusTests/EmailSyncTests.swift
git commit -m "feat: extend provider protocol with attachment metadata and download methods"
```

## Chunk 3: Attachment Service + Sync Integration

### Task 6: Create `EmailAttachmentService`

**Files:**
- Create: `Gus/Services/Email/EmailAttachmentService.swift`

- [ ] **Step 1: Create the service**

```swift
// Gus/Services/Email/EmailAttachmentService.swift
import Foundation
import SwiftData
import OSLog
import AppKit
import PDFKit

@Observable
@MainActor
final class EmailAttachmentService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailAttachmentService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Sync-Time Processing

    func processNewAttachments(
        message: EmailMessage,
        metadataList: [AttachmentDTO],
        threatCategory: ThreatCategory?,
        senderTrust: TrustLevel,
        hasAutomationRule: Bool,
        provider: any EmailProviderProtocol,
        accessToken: String,
        accountID: UUID
    ) async {
        for dto in metadataList {
            let attachment = EmailAttachment()
            attachment.localMessageID = message.id
            attachment.providerAttachmentID = dto.id
            attachment.filename = dto.filename
            attachment.contentType = dto.contentType
            attachment.fileSize = dto.fileSize
            attachment.isInline = dto.isInline
            modelContext.insert(attachment)

            // Skip inline attachments for download policy
            guard !dto.isInline else { continue }

            let policy = AttachmentDownloadPolicy.decide(
                threatCategory: threatCategory,
                senderTrust: senderTrust,
                fileSize: dto.fileSize,
                hasAutomationRule: hasAutomationRule
            )

            switch policy {
            case .quarantined:
                attachment.downloadStatus = .quarantined
                logger.info("Quarantined attachment: \(dto.filename) (\(dto.fileSize) bytes)")
            case .downloaded:
                // Queue for download
                await downloadAttachment(
                    attachment, provider: provider,
                    accessToken: accessToken, accountID: accountID,
                    providerMessageID: message.providerMessageID
                )
            default:
                // Leave as .notDownloaded
                logger.info("Deferred attachment: \(dto.filename) (\(dto.fileSize) bytes)")
            }
        }
        try? modelContext.save()
    }

    // MARK: - On-Demand Download

    func downloadAttachment(
        _ attachment: EmailAttachment,
        provider: any EmailProviderProtocol,
        accessToken: String,
        accountID: UUID,
        providerMessageID: String
    ) async {
        attachment.downloadStatus = .downloading
        attachment.downloadError = ""

        do {
            let data = try await provider.downloadAttachment(
                accessToken: accessToken,
                messageID: providerMessageID,
                attachmentID: attachment.providerAttachmentID
            )

            let fileURL = try saveAttachmentToDisk(
                data: data,
                accountID: accountID,
                messageID: attachment.localMessageID,
                filename: attachment.filename
            )

            attachment.localFileURL = fileURL.path
            attachment.downloadStatus = .downloaded
            attachment.downloadedAt = Date()
            attachment.thumbnailData = generateThumbnail(for: fileURL, fileType: attachment.fileType)

            try? modelContext.save()
            logger.info("Downloaded attachment: \(attachment.filename) → \(fileURL.path)")
        } catch {
            attachment.downloadStatus = .failed
            attachment.downloadError = error.localizedDescription
            try? modelContext.save()
            logger.warning("Failed to download \(attachment.filename): \(error.localizedDescription)")
        }
    }

    // MARK: - File Storage

    private func saveAttachmentToDisk(data: Data, accountID: UUID, messageID: UUID, filename: String) throws -> URL {
        let baseDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus/attachments")
            .appendingPathComponent(accountID.uuidString)
            .appendingPathComponent(messageID.uuidString)

        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        let fileURL = baseDir.appendingPathComponent(filename)
        try data.write(to: fileURL)
        return fileURL
    }

    // MARK: - Thumbnail Generation

    private func generateThumbnail(for url: URL, fileType: AttachmentFileType) -> Data? {
        switch fileType {
        case .image:
            guard let image = NSImage(contentsOf: url) else { return nil }
            let targetSize = NSSize(width: 120, height: 90)
            let thumbnail = NSImage(size: targetSize)
            thumbnail.lockFocus()
            let aspect = min(targetSize.width / image.size.width, targetSize.height / image.size.height)
            let drawSize = NSSize(width: image.size.width * aspect, height: image.size.height * aspect)
            let origin = NSPoint(x: (targetSize.width - drawSize.width) / 2, y: (targetSize.height - drawSize.height) / 2)
            image.draw(in: NSRect(origin: origin, size: drawSize))
            thumbnail.unlockFocus()
            guard let tiffData = thumbnail.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiffData),
                  let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return nil }
            return jpegData
        case .pdf:
            guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
            let thumb = page.thumbnail(of: CGSize(width: 120, height: 90), for: .mediaBox)
            guard let tiffData = thumb.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiffData),
                  let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return nil }
            return jpegData
        default:
            return nil // UI will show SF Symbol instead
        }
    }

    // MARK: - Cleanup

    func deleteAttachments(for messageID: UUID, accountID: UUID) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus/attachments")
            .appendingPathComponent(accountID.uuidString)
            .appendingPathComponent(messageID.uuidString)
        try? FileManager.default.removeItem(at: dir)

        let descriptor = FetchDescriptor<EmailAttachment>(
            predicate: #Predicate { $0.localMessageID == messageID }
        )
        if let attachments = try? modelContext.fetch(descriptor) {
            for attachment in attachments {
                modelContext.delete(attachment)
            }
        }
        try? modelContext.save()
    }

    // MARK: - Queries

    func attachments(for messageID: UUID) -> [EmailAttachment] {
        let descriptor = FetchDescriptor<EmailAttachment>(
            predicate: #Predicate { $0.localMessageID == messageID && $0.isInline == false },
            sortBy: [SortDescriptor(\.filename)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/Email/EmailAttachmentService.swift
git commit -m "feat: add EmailAttachmentService with download, thumbnail, and cleanup support"
```

### Task 7: Integrate attachment sync into `EmailSyncService`

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift` — add attachment processing after new message insertion

- [ ] **Step 1: Add `attachmentService` property to `EmailSyncService`**

Add a lazy property or init-injected `EmailAttachmentService` instance.

- [ ] **Step 2: After `msg.assignGusCategory()` in the sync loop, add attachment processing**

After the existing threat assessment and category assignment block (around line 478), add:

```swift
// Attachment sync: fetch metadata and apply download policy
if dto.hasAttachments {
    msg.hasAttachments = true
    do {
        let attachmentMeta = try await provider.fetchAttachmentMetadata(
            accessToken: accessToken,
            messageID: dto.id
        )
        let senderContact = try? modelContext.fetch(
            FetchDescriptor<EmailContact>(
                predicate: #Predicate { $0.emailAddress == senderAddr }
            )
        ).first
        let trust = senderContact?.userTrustLevel ?? .neutral
        let hasAutoRule = findFullyAutonomousRule(senderAddress: dto.fromAddress, accountID: accountID)

        await attachmentService.processNewAttachments(
            message: msg,
            metadataList: attachmentMeta,
            threatCategory: msg.threatCategory,
            senderTrust: trust,
            hasAutomationRule: hasAutoRule,
            provider: provider,
            accessToken: accessToken,
            accountID: accountID
        )
    } catch {
        logger.warning("Failed to fetch attachment metadata for \(dto.id): \(error.localizedDescription)")
    }
}
```

- [ ] **Step 3: Add helper method `findFullyAutonomousRule`**

```swift
private func findFullyAutonomousRule(senderAddress: String, accountID: UUID) -> Bool {
    let desc = FetchDescriptor<EmailAutoRule>(
        predicate: #Predicate { $0.accountID == accountID && $0.isEnabled == true && $0.isFullyAutonomous == true }
    )
    guard let rules = try? modelContext.fetch(desc) else { return false }
    return rules.contains { $0.matches(senderAddress: senderAddress) }
}
```

- [ ] **Step 4: Verify it compiles**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat: integrate attachment metadata sync and context-aware downloading into email sync loop"
```

## Chunk 4: UI — Message Row Indicator + Header Badge + Attachment Drawer

### Task 8: Add attachment indicator to `EmailMessageRow`

**Files:**
- Modify: `Gus/Views/Components/EmailMessageRow.swift`

- [ ] **Step 1: Add `attachments` parameter or use `@Query` to fetch attachments for the message**

Since `EmailMessageRow` receives an `EmailMessage`, add a computed view that fetches attachment metadata. Use a lightweight approach — pass `hasAttachments` and attachment summary data from the parent, or use a helper view with `@Query`.

- [ ] **Step 2: Add the indicator view**

Create an `AttachmentIndicator` view that takes a list of `AttachmentFileType` values and renders 1-2 SF Symbol icons or paperclip + count:

```swift
struct AttachmentIndicator: View {
    let fileTypes: [AttachmentFileType]
    let hasQuarantined: Bool

    var body: some View {
        let distinct = Array(Set(fileTypes))
        let tint: Color = hasQuarantined ? .orange : .secondary

        HStack(spacing: 2) {
            if distinct.count <= 2 {
                ForEach(distinct, id: \.self) { type in
                    Image(systemName: type.sfSymbol)
                        .font(.system(size: 10))
                        .foregroundStyle(tint)
                }
            } else {
                Image(systemName: "paperclip")
                    .font(.system(size: 10))
                    .foregroundStyle(tint)
                Text("\(fileTypes.count)")
                    .font(.system(size: 9))
                    .foregroundStyle(tint)
            }
        }
    }
}
```

- [ ] **Step 3: Integrate into the message row layout**

Position right-aligned near the star/timestamp area, only shown when `message.hasAttachments == true`.

- [ ] **Step 4: Verify it compiles and looks correct**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Components/EmailMessageRow.swift
git commit -m "feat: add file-type-aware attachment indicator to email message rows"
```

### Task 9: Add header badge to `EmailMessageDetailView`

**Files:**
- Modify: `Gus/Views/Components/EmailMessageDetailView.swift`

- [ ] **Step 1: Add attachment count badge next to subject**

In the header section, next to the subject `Text`, add a capsule badge:

```swift
if message.hasAttachments {
    Label("\(nonInlineAttachmentCount)", systemImage: "paperclip")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(hasQuarantinedAttachments ? .orange : .blue)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background((hasQuarantinedAttachments ? Color.orange : Color.blue).opacity(0.12))
        .clipShape(Capsule())
        .onTapGesture { showAttachmentDrawer.toggle() }
}
```

- [ ] **Step 2: Add `@State private var showAttachmentDrawer = false`**

- [ ] **Step 3: Verify it compiles**

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Components/EmailMessageDetailView.swift
git commit -m "feat: add attachment count badge to email detail header"
```

### Task 10: Create `EmailAttachmentDrawer` view

**Files:**
- Create: `Gus/Views/Email/EmailAttachmentDrawer.swift`

- [ ] **Step 1: Create the drawer view**

A view with collapsed/expanded states, pinned to the bottom of the detail pane:

- Collapsed: thin summary bar with attachment count and "▼ Show" toggle
- Expanded: scrollable chip row + thumbnail strip below
- Each chip: file-type SF Symbol + filename + size + ⬇ download button
- Thumbnails: 120×90 bounding box, actual image for images/PDFs, SF Symbol for others
- Click chip/thumbnail → Quick Look (if downloaded) or download first
- ⬇ button → NSSavePanel
- Quarantined items → lock overlay with "Click to approve"
- Failed items → red tint with retry button

```swift
struct EmailAttachmentDrawer: View {
    let attachments: [EmailAttachment]
    @State private var isExpanded = false
    var onDownload: ((EmailAttachment) -> Void)? = nil
    var onQuickLook: ((EmailAttachment) -> Void)? = nil
    var onSave: ((EmailAttachment) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Summary bar (always visible)
            summaryBar
            if isExpanded {
                Divider()
                chipRow
                thumbnailStrip
            }
        }
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }
    // ... (sub-views for summaryBar, chipRow, thumbnailStrip, attachmentChip, thumbnailCard)
}
```

- [ ] **Step 2: Wire into `EmailMessageDetailView`**

Show the drawer at the bottom of the detail view when `message.hasAttachments == true`:

```swift
if message.hasAttachments {
    EmailAttachmentDrawer(
        attachments: attachments,
        onDownload: { attachment in /* trigger download */ },
        onQuickLook: { attachment in /* open QLPreviewPanel */ },
        onSave: { attachment in /* NSSavePanel */ }
    )
}
```

- [ ] **Step 3: Verify it compiles**

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Email/EmailAttachmentDrawer.swift Gus/Views/Components/EmailMessageDetailView.swift
git commit -m "feat: add EmailAttachmentDrawer with chip row, thumbnails, and download actions"
```

### Task 11: Add Quick Look integration

**Files:**
- Create: `Gus/Views/Email/AttachmentQuickLookCoordinator.swift`

- [ ] **Step 1: Create a Quick Look coordinator**

```swift
import AppKit
import QuickLook

@MainActor
final class AttachmentQuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var previewItems: [QLPreviewItem] = []

    func preview(fileURL: URL) {
        previewItems = [fileURL as NSURL]
        if let panel = QLPreviewPanel.shared() {
            panel.dataSource = self
            panel.delegate = self
            panel.makeKeyAndOrderFront(nil)
            panel.reloadData()
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> any QLPreviewItem { previewItems[index] }
}
```

- [ ] **Step 2: Wire into the drawer's `onQuickLook` callback**

- [ ] **Step 3: Verify it compiles and Quick Look opens when clicking a downloaded attachment**

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Email/AttachmentQuickLookCoordinator.swift
git commit -m "feat: add Quick Look integration for email attachment previews"
```

### Task 12: Final integration test + cleanup

- [ ] **Step 1: Run full test suite**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | grep -E "Test Suite|Executed|FAIL" | tail -10`
Expected: All tests pass

- [ ] **Step 2: Run full build**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Verify `.superpowers/` is in `.gitignore`**

```bash
grep -q "superpowers" .gitignore || echo ".superpowers/" >> .gitignore
```

- [ ] **Step 4: Final commit**

```bash
git add -A
git commit -m "feat: complete email attachment Phase A — display, download, thumbnails, Quick Look"
```
