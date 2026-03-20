# Email Attachments Phase B: Compose + Attach — Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the ability to attach files to outgoing emails — compose, reply, forward — with zone-based inline image support, drag-and-drop, clipboard paste, and provider-specific large file upload.

**Architecture:** New compose data structs (`ComposeAttachment`, `ComposeInlineImage`) use disk-backed `fileURL`s to avoid memory pressure from large files. A new `ComposeBodyEditor` (NSViewRepresentable wrapping NSTextView) replaces the plain TextEditor to support inline images via `NSTextAttachment`. Provider implementations are updated to build MIME (Gmail) or use upload sessions (Outlook) for attachments. A `ComposeStagingService` manages the staging directory lifecycle.

**Tech Stack:** Swift 6, SwiftUI, AppKit (NSTextView, NSTextAttachment, NSDraggingDestination), SwiftData, XcodeGen, Microsoft Graph API upload sessions, Gmail RFC 2822 MIME

**Spec:** `docs/superpowers/specs/2026-03-19-email-attachments-phase-b-design.md`

---

## File Structure

| File | Responsibility |
|------|---------------|
| `Gus/Models/ComposeAttachment.swift` | **Create** — `ComposeAttachment` and `ComposeInlineImage` value-type structs |
| `Gus/Services/Email/EmailProviderProtocol.swift` | **Modify:33-40** — Add `attachments` and `inlineImages` fields to `EmailComposeData` |
| `Gus/Services/Email/ComposeStagingService.swift` | **Create** — Staging directory lifecycle: stage files, cleanup on send/discard |
| `Gus/Views/Email/ComposeBodyEditor.swift` | **Create** — NSViewRepresentable wrapping NSTextView with inline images, drop, paste |
| `Gus/Views/Email/ComposeAttachmentBar.swift` | **Create** — Horizontal scrolling attachment chips with add/remove, running total |
| `Gus/Views/MainWindow/EmailComposeView.swift` | **Modify** — Integrate ComposeBodyEditor, ComposeAttachmentBar, size limit enforcement, forward auto-carry |
| `Gus/Services/Email/GmailMIMEBuilder.swift` | **Create** — RFC 2822 multipart/mixed MIME message builder for attachments + inline images |
| `Gus/Services/Email/GmailProvider.swift` | **Modify:72-84,217-235** — Use GmailMIMEBuilder when attachments present |
| `Gus/Services/Email/OutlookAttachmentUploader.swift` | **Create** — Upload session management for files >3 MB (create session, chunk upload, retry) |
| `Gus/Services/Email/OutlookProvider.swift` | **Modify:64-77,332-354** — Add attachment JSON for simple sends, upload session for large files |
| `Gus/Services/EmailComposeService.swift` | **Modify:20-52** — Add staging cleanup on send success, forward attachment prep |
| `Gus/Models/EmailDraft.swift` | **Modify** — Add `draftAttachmentsData: Data?` for attachment persistence |
| `GusTests/ComposeAttachmentTests.swift` | **Create** — Tests for staging, MIME builder, size limits, draft round-trip |
| `GusTests/EmailSyncTests.swift` | **Modify** — Update `MockEmailProvider` stubs if protocol changes |

---

## Chunk 1: Data Model + Staging Infrastructure

### Task 1: ComposeAttachment and ComposeInlineImage Structs

**Files:**
- Create: `Gus/Models/ComposeAttachment.swift`
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Write the test file with struct tests**

```swift
// GusTests/ComposeAttachmentTests.swift
import XCTest
@testable import Gus

final class ComposeAttachmentTests: XCTestCase {

    // MARK: - ComposeAttachment

    func testComposeAttachmentInit() {
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let attachment = ComposeAttachment(
            id: UUID(),
            filename: "report.pdf",
            contentType: "application/pdf",
            fileURL: url,
            fileSize: 1024,
            isForwarded: false
        )
        XCTAssertEqual(attachment.filename, "report.pdf")
        XCTAssertEqual(attachment.contentType, "application/pdf")
        XCTAssertEqual(attachment.fileSize, 1024)
        XCTAssertFalse(attachment.isForwarded)
    }

    func testComposeAttachmentFileType() {
        let url = URL(fileURLWithPath: "/tmp/photo.png")
        let attachment = ComposeAttachment(
            id: UUID(),
            filename: "photo.png",
            contentType: "image/png",
            fileURL: url,
            fileSize: 2048,
            isForwarded: false
        )
        XCTAssertEqual(attachment.fileType, .image)
    }

    func testComposeAttachmentFormattedSize() {
        let url = URL(fileURLWithPath: "/tmp/file.zip")
        let small = ComposeAttachment(id: UUID(), filename: "f.zip", contentType: "application/zip", fileURL: url, fileSize: 512, isForwarded: false)
        XCTAssertEqual(small.formattedFileSize, "512 B")

        let medium = ComposeAttachment(id: UUID(), filename: "f.zip", contentType: "application/zip", fileURL: url, fileSize: 2048, isForwarded: false)
        XCTAssertEqual(medium.formattedFileSize, "2 KB")

        let large = ComposeAttachment(id: UUID(), filename: "f.zip", contentType: "application/zip", fileURL: url, fileSize: 5_242_880, isForwarded: false)
        XCTAssertEqual(large.formattedFileSize, "5.0 MB")
    }

    // MARK: - ComposeInlineImage

    func testComposeInlineImageInit() {
        let url = URL(fileURLWithPath: "/tmp/paste-001.png")
        let img = ComposeInlineImage(
            id: UUID(),
            contentID: "cid-abc-123",
            filename: "paste-001.png",
            contentType: "image/png",
            fileURL: url
        )
        XCTAssertEqual(img.contentID, "cid-abc-123")
        XCTAssertEqual(img.filename, "paste-001.png")
        XCTAssertEqual(img.contentType, "image/png")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: FAIL — `ComposeAttachment` and `ComposeInlineImage` not found

- [ ] **Step 3: Create the ComposeAttachment.swift file**

```swift
// Gus/Models/ComposeAttachment.swift
import Foundation

/// A file attached to an outgoing email (compose, reply, forward).
/// Stores a fileURL pointing to a staged file on disk — NOT an in-memory Data blob.
/// Files are staged to ~/.gus/compose-staging/{composeSessionID}/{filename}.
struct ComposeAttachment: Identifiable, Sendable {
    let id: UUID
    let filename: String
    let contentType: String
    let fileURL: URL
    let fileSize: Int
    let isForwarded: Bool

    var fileType: AttachmentFileType {
        AttachmentFileType.from(filename: filename, contentType: contentType)
    }

    var formattedFileSize: String {
        if fileSize < 1024 { return "\(fileSize) B" }
        if fileSize < 1024 * 1024 { return "\(fileSize / 1024) KB" }
        return String(format: "%.1f MB", Double(fileSize) / (1024 * 1024))
    }
}

/// An inline image embedded in the email body via CID reference.
/// Rendered as NSTextAttachment in the ComposeBodyEditor.
struct ComposeInlineImage: Identifiable, Sendable {
    let id: UUID
    let contentID: String      // CID for <img src="cid:xxx">
    let filename: String       // e.g. "paste-001.png"
    let contentType: String    // "image/png" or "image/jpeg"
    let fileURL: URL           // Staged file on disk
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/ComposeAttachment.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add ComposeAttachment and ComposeInlineImage structs"
```

---

### Task 2: Add Attachment Fields to EmailComposeData

**Files:**
- Modify: `Gus/Services/Email/EmailProviderProtocol.swift:33-40`
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Add test for EmailComposeData attachment fields**

Append to `ComposeAttachmentTests.swift`:

```swift
    // MARK: - EmailComposeData

    func testEmailComposeDataDefaultsNoAttachments() {
        let data = EmailComposeData(
            toAddresses: ["test@test.com"],
            ccAddresses: [],
            bccAddresses: [],
            subject: "Hello",
            bodyText: "Body",
            bodyHTML: ""
        )
        XCTAssertTrue(data.attachments.isEmpty)
        XCTAssertTrue(data.inlineImages.isEmpty)
    }

    func testEmailComposeDataWithAttachments() {
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let attachment = ComposeAttachment(
            id: UUID(), filename: "test.pdf", contentType: "application/pdf",
            fileURL: url, fileSize: 1024, isForwarded: false
        )
        var data = EmailComposeData(
            toAddresses: ["test@test.com"],
            ccAddresses: [],
            bccAddresses: [],
            subject: "Hello",
            bodyText: "Body",
            bodyHTML: ""
        )
        data.attachments = [attachment]
        XCTAssertEqual(data.attachments.count, 1)
        XCTAssertEqual(data.attachments[0].filename, "test.pdf")
    }

    func testEmailComposeDataTotalAttachmentSize() {
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let a1 = ComposeAttachment(id: UUID(), filename: "a.pdf", contentType: "application/pdf", fileURL: url, fileSize: 1000, isForwarded: false)
        let a2 = ComposeAttachment(id: UUID(), filename: "b.pdf", contentType: "application/pdf", fileURL: url, fileSize: 2000, isForwarded: false)
        var data = EmailComposeData(
            toAddresses: ["test@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Hello", bodyText: "Body", bodyHTML: ""
        )
        data.attachments = [a1, a2]
        XCTAssertEqual(data.totalAttachmentSize, 3000)
    }
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `attachments`, `inlineImages`, `totalAttachmentSize` not found on `EmailComposeData`

- [ ] **Step 3: Modify EmailComposeData**

In `Gus/Services/Email/EmailProviderProtocol.swift`, change `EmailComposeData` from:

```swift
struct EmailComposeData: Sendable {
    let toAddresses: [String]
    let ccAddresses: [String]
    let bccAddresses: [String]
    let subject: String
    let bodyText: String
    let bodyHTML: String
}
```

To:

```swift
struct EmailComposeData: Sendable {
    let toAddresses: [String]
    let ccAddresses: [String]
    let bccAddresses: [String]
    let subject: String
    let bodyText: String
    let bodyHTML: String
    var attachments: [ComposeAttachment] = []
    var inlineImages: [ComposeInlineImage] = []

    /// Total size of all regular attachments in bytes.
    var totalAttachmentSize: Int {
        attachments.reduce(0) { $0 + $1.fileSize }
    }
}
```

**Note:** Existing `let` properties remain `let`. New fields use `var` with defaults so all existing call sites compile without changes.

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS (all existing tests still pass since defaults are provided)

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailProviderProtocol.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add attachments and inlineImages to EmailComposeData"
```

---

### Task 3: ComposeStagingService

**Files:**
- Create: `Gus/Services/Email/ComposeStagingService.swift`
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Add staging service tests**

Append to `ComposeAttachmentTests.swift`:

```swift
    // MARK: - ComposeStagingService

    func testStagingServiceCreatesDirectory() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let stagingDir = service.stagingDirectory(for: sessionID)
        XCTAssertTrue(stagingDir.path.contains(".gus/compose-staging/\(sessionID.uuidString)"))
    }

    func testStageFileFromURL() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()

        // Create a temp source file
        let tempDir = FileManager.default.temporaryDirectory
        let sourceURL = tempDir.appendingPathComponent("test-source.txt")
        try "Hello World".data(using: .utf8)!.write(to: sourceURL)

        let staged = try service.stageFile(
            sourceURL: sourceURL,
            filename: "test-source.txt",
            sessionID: sessionID
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        let content = try String(contentsOf: staged, encoding: .utf8)
        XCTAssertEqual(content, "Hello World")

        // Cleanup
        service.cleanup(sessionID: sessionID)
        try? FileManager.default.removeItem(at: sourceURL)
    }

    func testStageFileFromData() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let data = "Test Data".data(using: .utf8)!

        let staged = try service.stageFile(
            data: data,
            filename: "pasted-image.png",
            sessionID: sessionID
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        let readBack = try Data(contentsOf: staged)
        XCTAssertEqual(readBack, data)

        service.cleanup(sessionID: sessionID)
    }

    func testCleanupRemovesDirectory() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let data = "Test".data(using: .utf8)!
        _ = try service.stageFile(data: data, filename: "f.txt", sessionID: sessionID)

        let dir = service.stagingDirectory(for: sessionID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))

        service.cleanup(sessionID: sessionID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: FAIL — `ComposeStagingService` not found

- [ ] **Step 3: Create ComposeStagingService**

```swift
// Gus/Services/Email/ComposeStagingService.swift
import Foundation
import os

/// Manages temporary file staging for email compose sessions.
/// Files are staged to ~/.gus/compose-staging/{sessionID}/ when added as attachments,
/// and cleaned up after send or discard.
struct ComposeStagingService: Sendable {
    private static let logger = Logger(subsystem: "com.gus", category: "ComposeStagingService")

    private var baseDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus/compose-staging")
    }

    /// Returns the staging directory path for a compose session.
    func stagingDirectory(for sessionID: UUID) -> URL {
        baseDirectory.appendingPathComponent(sessionID.uuidString)
    }

    /// Stage a file from a source URL (e.g., drag-and-drop, file picker).
    /// Copies the file into the staging directory and returns the staged URL.
    @discardableResult
    func stageFile(sourceURL: URL, filename: String, sessionID: UUID) throws -> URL {
        let dir = stagingDirectory(for: sessionID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let destinationURL = dir.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        Self.logger.info("Staged file: \(filename) → \(dir.lastPathComponent)")
        return destinationURL
    }

    /// Stage a file from raw data (e.g., clipboard paste).
    @discardableResult
    func stageFile(data: Data, filename: String, sessionID: UUID) throws -> URL {
        let dir = stagingDirectory(for: sessionID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let destinationURL = dir.appendingPathComponent(filename)
        try data.write(to: destinationURL)
        Self.logger.info("Staged data as file: \(filename) → \(dir.lastPathComponent)")
        return destinationURL
    }

    /// Delete the staging directory for a compose session.
    func cleanup(sessionID: UUID) {
        let dir = stagingDirectory(for: sessionID)
        try? FileManager.default.removeItem(at: dir)
        Self.logger.info("Cleaned up staging for session \(sessionID.uuidString)")
    }

    /// Delete the draft attachments directory for a draft.
    func cleanupDraftAttachments(draftID: UUID) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus/draft-attachments")
            .appendingPathComponent(draftID.uuidString)
        try? FileManager.default.removeItem(at: dir)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/ComposeStagingService.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add ComposeStagingService for compose file staging"
```

---

## Chunk 2: Rich Body Editor (ComposeBodyEditor)

### Task 4: ComposeBodyEditor — NSViewRepresentable with NSTextView

**Files:**
- Create: `Gus/Views/Email/ComposeBodyEditor.swift`

This is a UI component wrapping NSTextView. It cannot be unit-tested directly — it will be integration-tested when wired into EmailComposeView.

- [ ] **Step 1: Create ComposeBodyEditor**

```swift
// Gus/Views/Email/ComposeBodyEditor.swift
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Rich text editor for email compose body.
/// Wraps NSTextView to support inline images via NSTextAttachment,
/// drag-and-drop, and clipboard paste.
struct ComposeBodyEditor: NSViewRepresentable {
    @Binding var attributedText: NSAttributedString
    var onNonImageDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ComposeTextView()
        textView.minSize = NSSize(width: 0, height: 200)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.delegate = context.coordinator
        textView.nonImageDropHandler = context.coordinator

        // Register for drag types
        textView.registerForDraggedTypes([.fileURL, .png, .tiff])

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.attributedString() != attributedText && !context.coordinator.isEditing {
            textView.textStorage?.setAttributedString(attributedText)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    // MARK: - Coordinator

    class Coordinator: NSObject, NSTextViewDelegate, NonImageDropHandler {
        let parent: ComposeBodyEditor
        var isEditing = false

        init(parent: ComposeBodyEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            isEditing = true
            parent.attributedText = textView.attributedString()
            isEditing = false
        }

        func handleNonImageDrop(urls: [URL]) {
            parent.onNonImageDrop(urls)
        }
    }
}

// MARK: - Protocol for non-image drop callback

protocol NonImageDropHandler: AnyObject {
    func handleNonImageDrop(urls: [URL])
}

// MARK: - Custom NSTextView with drag-and-drop + paste support

class ComposeTextView: NSTextView {
    weak var nonImageDropHandler: NonImageDropHandler?

    private static let imageUTTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier,
        UTType.gif.identifier, UTType.tiff.identifier,
        UTType.bmp.identifier, UTType.heic.identifier,
        UTType.webP.identifier
    ]

    // MARK: - Drag and Drop

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let items = sender.draggingPasteboard.pasteboardItems else { return false }

        var imageURLs: [URL] = []
        var nonImageURLs: [URL] = []

        for item in items {
            if let urlString = item.string(forType: .fileURL),
               let url = URL(string: urlString) {
                let uti = UTType(filenameExtension: url.pathExtension) ?? .data
                if uti.conforms(to: .image) {
                    imageURLs.append(url)
                } else {
                    nonImageURLs.append(url)
                }
            }
        }

        // Insert images inline at drop point
        for url in imageURLs {
            insertImageAtCursor(url: url)
        }

        // Redirect non-images to attachment bar
        if !nonImageURLs.isEmpty {
            nonImageDropHandler?.handleNonImageDrop(nonImageURLs)
        }

        return !imageURLs.isEmpty || !nonImageURLs.isEmpty
    }

    // MARK: - Paste Override

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general

        // Check for image data on clipboard
        if let imageData = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            if let image = NSImage(data: imageData) {
                insertImageAtCursor(image: image, filename: generatePasteFilename())
                return
            }
        }

        // Check for image file URLs
        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL] {
            let imageURLs = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            if !imageURLs.isEmpty {
                for url in imageURLs {
                    insertImageAtCursor(url: url)
                }
                return
            }
        }

        // Fall through to default paste behavior (text)
        super.paste(sender)
    }

    // MARK: - Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let insertImageItem = NSMenuItem(
            title: "Insert Image...",
            action: #selector(insertImageFromPicker),
            keyEquivalent: ""
        )
        insertImageItem.target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(insertImageItem)
        return menu
    }

    @objc private func insertImageFromPicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            insertImageAtCursor(url: url)
        }
    }

    // MARK: - Image Insertion Helpers

    private func insertImageAtCursor(url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        insertImageAtCursor(image: image, filename: url.lastPathComponent)
    }

    private func insertImageAtCursor(image: NSImage, filename: String) {
        // Scale down for display (max ~500px width) but store original
        let maxWidth: CGFloat = 500
        let displayImage: NSImage
        if image.size.width > maxWidth {
            let scale = maxWidth / image.size.width
            let newSize = NSSize(width: maxWidth, height: image.size.height * scale)
            displayImage = NSImage(size: newSize)
            displayImage.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: newSize))
            displayImage.unlockFocus()
        } else {
            displayImage = image
        }

        let attachment = NSTextAttachment()
        let cell = NSTextAttachmentCell(imageCell: displayImage)
        attachment.attachmentCell = cell

        // Store original image data in attachment for send-time extraction
        if let tiffData = image.tiffRepresentation {
            attachment.contents = tiffData
            attachment.fileType = UTType.tiff.identifier
        }

        let attrString = NSAttributedString(attachment: attachment)
        let insertion = NSMutableAttributedString(attributedString: attrString)
        insertion.append(NSAttributedString(string: "\n"))

        textStorage?.insert(insertion, at: selectedRange().location)
    }

    private func generatePasteFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "paste-\(formatter.string(from: Date())).png"
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Email/ComposeBodyEditor.swift
git commit -m "feat: add ComposeBodyEditor — NSTextView with inline image support"
```

---

### Task 5: Content Extraction from NSAttributedString

**Files:**
- Modify: `Gus/Views/Email/ComposeBodyEditor.swift` — add static extraction method
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Add extraction tests**

Append to `ComposeAttachmentTests.swift`:

```swift
    // MARK: - Content Extraction

    func testExtractPlainTextFromAttributedString() {
        let attrString = NSAttributedString(string: "Hello, this is a test email.")
        let result = ComposeBodyExtractor.extract(from: attrString, sessionID: UUID(), stagingService: ComposeStagingService())
        XCTAssertEqual(result.bodyText, "Hello, this is a test email.")
        XCTAssertTrue(result.bodyHTML.contains("Hello, this is a test email."))
        XCTAssertTrue(result.inlineImages.isEmpty)
    }

    func testExtractPreservesNewlines() {
        let attrString = NSAttributedString(string: "Line 1\nLine 2\nLine 3")
        let result = ComposeBodyExtractor.extract(from: attrString, sessionID: UUID(), stagingService: ComposeStagingService())
        XCTAssertTrue(result.bodyText.contains("Line 1"))
        XCTAssertTrue(result.bodyText.contains("Line 2"))
        XCTAssertTrue(result.bodyHTML.contains("<br>") || result.bodyHTML.contains("<p>"))
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: FAIL — `ComposeBodyExtractor` not found

- [ ] **Step 3: Create ComposeBodyExtractor**

Add a new file or append to `ComposeBodyEditor.swift`. Prefer a separate focused file:

```swift
// Gus/Services/Email/ComposeBodyExtractor.swift
import Foundation
import AppKit

/// Extracts bodyText, bodyHTML, and inline images from the NSAttributedString
/// produced by ComposeBodyEditor.
struct ComposeBodyExtractor {
    struct ExtractionResult {
        let bodyText: String
        let bodyHTML: String
        let inlineImages: [ComposeInlineImage]
    }

    /// Walk the NSAttributedString, converting text to HTML paragraphs
    /// and NSTextAttachment runs to CID-referenced inline images.
    static func extract(
        from attributedString: NSAttributedString,
        sessionID: UUID,
        stagingService: ComposeStagingService
    ) -> ExtractionResult {
        var htmlParts: [String] = []
        var plainTextParts: [String] = []
        var inlineImages: [ComposeInlineImage] = []
        var imageCounter = 0

        attributedString.enumerateAttributes(
            in: NSRange(location: 0, length: attributedString.length),
            options: []
        ) { attrs, range, _ in
            if let attachment = attrs[.attachment] as? NSTextAttachment,
               let imageData = attachment.contents ?? attachment.fileWrapper?.regularFileContents {

                imageCounter += 1
                let cid = "\(sessionID.uuidString)-img-\(imageCounter)"
                let filename = "inline-\(imageCounter).png"

                // Convert to PNG for consistency
                if let nsImage = NSImage(data: imageData),
                   let tiffData = nsImage.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiffData),
                   let pngData = rep.representation(using: .png, properties: [:]) {

                    let fileURL = (try? stagingService.stageFile(
                        data: pngData,
                        filename: filename,
                        sessionID: sessionID
                    )) ?? URL(fileURLWithPath: "/dev/null")

                    let inlineImage = ComposeInlineImage(
                        id: UUID(),
                        contentID: cid,
                        filename: filename,
                        contentType: "image/png",
                        fileURL: fileURL
                    )
                    inlineImages.append(inlineImage)
                    htmlParts.append("<img src=\"cid:\(cid)\" alt=\"\(filename)\">")
                    plainTextParts.append("[Image: \(filename)]")
                }
            } else {
                let text = attributedString.attributedSubstring(from: range).string
                let escaped = text
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                let htmlText = escaped.replacingOccurrences(of: "\n", with: "<br>\n")
                htmlParts.append(htmlText)
                plainTextParts.append(text)
            }
        }

        let bodyHTML = "<html><body>\(htmlParts.joined())</body></html>"
        let bodyText = plainTextParts.joined()

        return ExtractionResult(
            bodyText: bodyText,
            bodyHTML: bodyHTML,
            inlineImages: inlineImages
        )
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/ComposeBodyExtractor.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add ComposeBodyExtractor — HTML and inline image extraction"
```

---

## Chunk 3: Attachment Bar UI

### Task 6: ComposeAttachmentBar View

**Files:**
- Create: `Gus/Views/Email/ComposeAttachmentBar.swift`

UI component — visual testing only, no unit tests needed.

- [ ] **Step 1: Create ComposeAttachmentBar**

```swift
// Gus/Views/Email/ComposeAttachmentBar.swift
import SwiftUI
import UniformTypeIdentifiers

/// Horizontal scrolling bar showing attachment chips for outgoing emails.
/// Sits between the header form and the body editor in EmailComposeView.
struct ComposeAttachmentBar: View {
    @Binding var attachments: [ComposeAttachment]
    var onAttachFile: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(attachments) { attachment in
                        attachmentChip(attachment)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if !attachments.isEmpty {
                    Text(summaryText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Button(action: onAttachFile) {
                    Label("Attach", systemImage: "paperclip")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial)
    }

    // MARK: - Chip

    private func attachmentChip(_ attachment: ComposeAttachment) -> some View {
        HStack(spacing: 4) {
            Image(systemName: attachment.fileType.sfSymbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Text(attachment.filename)
                .font(.system(size: 11))
                .lineLimit(1)

            Text(attachment.formattedFileSize)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)

            if attachment.isForwarded {
                Text("Fwd")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }

            Button {
                removeAttachment(attachment)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Helpers

    private var summaryText: String {
        let count = attachments.count
        let totalSize = attachments.reduce(0) { $0 + $1.fileSize }
        let sizeStr: String
        if totalSize < 1024 {
            sizeStr = "\(totalSize) B"
        } else if totalSize < 1024 * 1024 {
            sizeStr = "\(totalSize / 1024) KB"
        } else {
            sizeStr = String(format: "%.1f MB", Double(totalSize) / (1024 * 1024))
        }
        return "\(count) file\(count == 1 ? "" : "s") · \(sizeStr)"
    }

    private func removeAttachment(_ attachment: ComposeAttachment) {
        attachments.removeAll { $0.id == attachment.id }
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Email/ComposeAttachmentBar.swift
git commit -m "feat: add ComposeAttachmentBar — attachment chip UI for compose"
```

---

## Chunk 4: EmailComposeView Integration

### Task 7: Integrate ComposeBodyEditor, ComposeAttachmentBar, and Size Limits into EmailComposeView

**Files:**
- Modify: `Gus/Views/MainWindow/EmailComposeView.swift`

This task replaces the plain TextEditor with ComposeBodyEditor, adds the attachment bar, file picker, drop zone on header, size limit enforcement, and forward attachment auto-carry. This is the largest single task.

- [ ] **Step 1: Rewrite EmailComposeView with attachment support**

Replace the body of `EmailComposeView.swift` with the following changes (preserve all existing functionality):

Key changes:
1. Replace `@State private var bodyText: String` with `@State private var bodyAttributedText: NSAttributedString = NSAttributedString()`
2. Add: `@State private var composeAttachments: [ComposeAttachment] = []`
3. Add: `@State private var composeSessionID = UUID()`
4. Add: `private let stagingService = ComposeStagingService()`
5. Replace `TextEditor(text: $bodyText)` with `ComposeBodyEditor(attributedText: $bodyAttributedText, onNonImageDrop: handleNonImageDrop)`
6. Insert `ComposeAttachmentBar` between the form and body editor (visible only when attachments exist or always with the attach button)
7. Add `.onDrop(of: [.fileURL], ...)` on the header Form for regular attachment drops
8. Add file picker via `NSOpenPanel` triggered by the Attach button
9. Size limit check: disable Send when total exceeds provider limit (18 MB Gmail, 150 MB Outlook)
10. On send: use `ComposeBodyExtractor.extract(...)` to get HTML + inline images
11. Forward auto-carry: in `.onAppear`, if `isForward` and `replyToMessage?.hasAttachments`, download original attachments

**Important architectural notes:**
- The `bodyText` `@State` is still needed for the forward header text and suggestion chips. Keep it as a fallback for the plain text body. The `ComposeBodyEditor` owns the rich content.
- Provider limit detection: check `accounts.first(where: { $0.id == selectedAccountID })?.provider` to determine Gmail vs Outlook limit.
- Forward attachment prep is async — show a loading state on chips while downloading.

The full rewrite is complex. The implementer should:
1. Read the current `EmailComposeView.swift` (190 lines)
2. Read the spec sections on "Zone-Based Input Model", "Attachment Bar UI", and "Size Limits"
3. Preserve all existing behavior (From/To/CC/BCC/Subject, reply prefill, forward prefill, suggestion chips, send/reply logic)
4. Add the new attachment state and UI
5. Wire `sendEmail()` to include attachments and inline images in `EmailComposeData`
6. Add size limit validation with provider-aware limits

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Run existing tests to verify nothing is broken**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: All existing tests pass

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/MainWindow/EmailComposeView.swift
git commit -m "feat: integrate attachment bar, body editor, and size limits into compose view"
```

---

## Chunk 5: Provider Implementations

### Task 8: Gmail MIME Builder

**Files:**
- Create: `Gus/Services/Email/GmailMIMEBuilder.swift`
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Add MIME builder tests**

Append to `ComposeAttachmentTests.swift`:

```swift
    // MARK: - GmailMIMEBuilder

    func testMIMEBuilderPlainTextOnly() {
        let data = EmailComposeData(
            toAddresses: ["to@test.com"],
            ccAddresses: [],
            bccAddresses: [],
            subject: "Hello",
            bodyText: "Plain body",
            bodyHTML: ""
        )
        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        // Should produce valid base64url string
        XCTAssertFalse(raw.isEmpty)
        XCTAssertFalse(raw.contains("+"))
        XCTAssertFalse(raw.contains("/"))
        XCTAssertFalse(raw.contains("="))
    }

    func testMIMEBuilderWithHTMLBody() {
        let data = EmailComposeData(
            toAddresses: ["to@test.com"],
            ccAddresses: [],
            bccAddresses: [],
            subject: "Hello",
            bodyText: "Plain fallback",
            bodyHTML: "<html><body>Rich body</body></html>"
        )
        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        XCTAssertFalse(raw.isEmpty)
        // Decode and verify it contains multipart/alternative
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("multipart/alternative"))
        }
    }

    func testMIMEBuilderWithAttachment() throws {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("test-attachment.txt")
        try "file content".data(using: .utf8)!.write(to: fileURL)

        let attachment = ComposeAttachment(
            id: UUID(), filename: "test-attachment.txt",
            contentType: "text/plain", fileURL: fileURL,
            fileSize: 12, isForwarded: false
        )
        var data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "With Attachment", bodyText: "Body", bodyHTML: ""
        )
        data.attachments = [attachment]

        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("multipart/mixed"))
            XCTAssertTrue(str.contains("Content-Disposition: attachment"))
            XCTAssertTrue(str.contains("test-attachment.txt"))
        }

        try? FileManager.default.removeItem(at: fileURL)
    }

    func testMIMEBuilderWithInlineImage() throws {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("inline-1.png")
        // Create a minimal valid PNG (1x1 pixel)
        let pngData = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x00, 0x02, 0x00, 0x01, 0xE2, 0x21, 0xBC,
            0x33, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
        try pngData.write(to: fileURL)

        let inlineImage = ComposeInlineImage(
            id: UUID(), contentID: "cid-123",
            filename: "inline-1.png", contentType: "image/png",
            fileURL: fileURL
        )
        var data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "With Inline", bodyText: "Body",
            bodyHTML: "<html><body>Hello <img src=\"cid:cid-123\"></body></html>"
        )
        data.inlineImages = [inlineImage]

        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("multipart/related"))
            XCTAssertTrue(str.contains("Content-ID: <cid-123>"))
            XCTAssertTrue(str.contains("Content-Disposition: inline"))
        }

        try? FileManager.default.removeItem(at: fileURL)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: FAIL — `GmailMIMEBuilder` not found

- [ ] **Step 3: Create GmailMIMEBuilder**

```swift
// Gus/Services/Email/GmailMIMEBuilder.swift
import Foundation

/// Builds RFC 2822 MIME messages for Gmail API send.
/// Produces multipart/mixed (attachments), multipart/related (inline images),
/// and multipart/alternative (text + HTML) structures as needed.
struct GmailMIMEBuilder {

    /// Build a complete raw MIME message and return it as a base64url-encoded string.
    static func buildRawMessage(
        data: EmailComposeData,
        inReplyTo: String? = nil,
        references: String? = nil
    ) -> String {
        let hasAttachments = !data.attachments.isEmpty
        let hasInlineImages = !data.inlineImages.isEmpty
        let hasHTML = !data.bodyHTML.isEmpty

        var message: String

        if hasAttachments || hasInlineImages {
            message = buildMultipartMessage(
                data: data,
                hasAttachments: hasAttachments,
                hasInlineImages: hasInlineImages,
                hasHTML: hasHTML,
                inReplyTo: inReplyTo,
                references: references
            )
        } else if hasHTML {
            message = buildAlternativeMessage(data: data, inReplyTo: inReplyTo, references: references)
        } else {
            message = buildPlainMessage(data: data, inReplyTo: inReplyTo, references: references)
        }

        return base64urlEncode(Data(message.utf8))
    }

    /// Decode base64url — exposed for testing.
    static func base64urlDecode(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }

    // MARK: - Private

    private static func commonHeaders(
        data: EmailComposeData,
        inReplyTo: String?,
        references: String?
    ) -> String {
        var lines = [String]()
        lines.append("To: \(data.toAddresses.joined(separator: ", "))")
        if !data.ccAddresses.isEmpty {
            lines.append("Cc: \(data.ccAddresses.joined(separator: ", "))")
        }
        if !data.bccAddresses.isEmpty {
            lines.append("Bcc: \(data.bccAddresses.joined(separator: ", "))")
        }
        lines.append("Subject: \(data.subject)")
        lines.append("MIME-Version: 1.0")
        if let inReplyTo = inReplyTo {
            lines.append("In-Reply-To: \(inReplyTo)")
        }
        if let references = references {
            lines.append("References: \(references)")
        }
        return lines.joined(separator: "\r\n")
    }

    private static func buildPlainMessage(
        data: EmailComposeData,
        inReplyTo: String?,
        references: String?
    ) -> String {
        var lines = commonHeaders(data: data, inReplyTo: inReplyTo, references: references)
        lines += "\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n"
        lines += data.bodyText
        return lines
    }

    private static func buildAlternativeMessage(
        data: EmailComposeData,
        inReplyTo: String?,
        references: String?
    ) -> String {
        let boundary = generateBoundary("alt")
        var msg = commonHeaders(data: data, inReplyTo: inReplyTo, references: references)
        msg += "\r\nContent-Type: multipart/alternative; boundary=\"\(boundary)\"\r\n\r\n"
        msg += "--\(boundary)\r\n"
        msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n"
        msg += data.bodyText
        msg += "\r\n--\(boundary)\r\n"
        msg += "Content-Type: text/html; charset=utf-8\r\n\r\n"
        msg += data.bodyHTML
        msg += "\r\n--\(boundary)--"
        return msg
    }

    private static func buildMultipartMessage(
        data: EmailComposeData,
        hasAttachments: Bool,
        hasInlineImages: Bool,
        hasHTML: Bool,
        inReplyTo: String?,
        references: String?
    ) -> String {
        let mixedBoundary = generateBoundary("mixed")
        let relatedBoundary = generateBoundary("related")
        let altBoundary = generateBoundary("alt")

        var msg = commonHeaders(data: data, inReplyTo: inReplyTo, references: references)
        msg += "\r\nContent-Type: multipart/mixed; boundary=\"\(mixedBoundary)\"\r\n\r\n"

        // Body part (potentially with inline images)
        msg += "--\(mixedBoundary)\r\n"

        if hasInlineImages {
            msg += "Content-Type: multipart/related; boundary=\"\(relatedBoundary)\"\r\n\r\n"

            // HTML + text alternative
            msg += "--\(relatedBoundary)\r\n"
            if hasHTML {
                msg += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n\r\n"
                msg += "--\(altBoundary)\r\n"
                msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n"
                msg += data.bodyText
                msg += "\r\n--\(altBoundary)\r\n"
                msg += "Content-Type: text/html; charset=utf-8\r\n\r\n"
                msg += data.bodyHTML
                msg += "\r\n--\(altBoundary)--\r\n"
            } else {
                msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n"
                msg += data.bodyText
            }

            // Inline image parts
            for image in data.inlineImages {
                if let imageData = try? Data(contentsOf: image.fileURL) {
                    msg += "\r\n--\(relatedBoundary)\r\n"
                    msg += "Content-Type: \(image.contentType); name=\"\(image.filename)\"\r\n"
                    msg += "Content-Disposition: inline; filename=\"\(image.filename)\"\r\n"
                    msg += "Content-Transfer-Encoding: base64\r\n"
                    msg += "Content-ID: <\(image.contentID)>\r\n\r\n"
                    msg += imageData.base64EncodedString(options: .lineLength76Characters)
                }
            }
            msg += "\r\n--\(relatedBoundary)--\r\n"
        } else if hasHTML {
            msg += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n\r\n"
            msg += "--\(altBoundary)\r\n"
            msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n"
            msg += data.bodyText
            msg += "\r\n--\(altBoundary)\r\n"
            msg += "Content-Type: text/html; charset=utf-8\r\n\r\n"
            msg += data.bodyHTML
            msg += "\r\n--\(altBoundary)--\r\n"
        } else {
            msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n"
            msg += data.bodyText
        }

        // Attachment parts
        for attachment in data.attachments {
            if let fileData = try? Data(contentsOf: attachment.fileURL) {
                msg += "\r\n--\(mixedBoundary)\r\n"
                msg += "Content-Type: \(attachment.contentType); name=\"\(attachment.filename)\"\r\n"
                msg += "Content-Disposition: attachment; filename=\"\(attachment.filename)\"\r\n"
                msg += "Content-Transfer-Encoding: base64\r\n\r\n"
                msg += fileData.base64EncodedString(options: .lineLength76Characters)
            }
        }

        msg += "\r\n--\(mixedBoundary)--"
        return msg
    }

    private static func generateBoundary(_ prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString.prefix(12))"
    }

    private static func base64urlEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/GmailMIMEBuilder.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add GmailMIMEBuilder — RFC 2822 MIME message construction"
```

---

### Task 9: Update GmailProvider to Use MIME Builder

**Files:**
- Modify: `Gus/Services/Email/GmailProvider.swift:72-84,217-235`

- [ ] **Step 1: Replace buildRawMessage with GmailMIMEBuilder**

In `GmailProvider.swift`:

1. Change `send()` (line 72-77) to use `GmailMIMEBuilder.buildRawMessage(data:)` instead of the private `buildRawMessage(data:)`
2. Change `reply()` (line 79-84) to use `GmailMIMEBuilder.buildRawMessage(data:inReplyTo:references:)` — the `messageID` parameter is the `threadId`, but we also need `In-Reply-To` for proper threading. For now, pass `threadId` as before, use the MIME builder for the raw message.
3. Delete the private `buildRawMessage` method (lines 217-235) since it's replaced by `GmailMIMEBuilder`

Updated `send()`:
```swift
func send(accessToken: String, data: EmailComposeData) async throws {
    let raw = GmailMIMEBuilder.buildRawMessage(data: data)
    let urlString = "\(Self.baseURL)/messages/send"
    let body = ["raw": raw]
    try await apiPost(url: urlString, accessToken: accessToken, json: body)
}
```

Updated `reply()`:
```swift
func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {
    let raw = GmailMIMEBuilder.buildRawMessage(data: data)
    let urlString = "\(Self.baseURL)/messages/send"
    let body: [String: Any] = ["raw": raw, "threadId": messageID]
    try await apiPost(url: urlString, accessToken: accessToken, json: body)
}
```

- [ ] **Step 2: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: BUILD SUCCEEDED, all tests pass

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/Email/GmailProvider.swift
git commit -m "refactor: use GmailMIMEBuilder for Gmail send/reply"
```

---

### Task 10: Outlook Attachment Uploader

**Files:**
- Create: `Gus/Services/Email/OutlookAttachmentUploader.swift`
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Add upload session tests**

Append to `ComposeAttachmentTests.swift`:

```swift
    // MARK: - OutlookAttachmentUploader

    func testChunkRangesCalculation() {
        let ranges = OutlookAttachmentUploader.chunkRanges(fileSize: 10_000_000, chunkSize: 4_194_304)
        // 10 MB / 4 MB chunks = 3 chunks (4MB, 4MB, ~1.8MB)
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges[0].lowerBound, 0)
        XCTAssertEqual(ranges[0].upperBound, 4_194_303)
        XCTAssertEqual(ranges[1].lowerBound, 4_194_304)
        XCTAssertEqual(ranges[2].upperBound, 9_999_999)
    }

    func testChunkRangesExactMultiple() {
        let ranges = OutlookAttachmentUploader.chunkRanges(fileSize: 8_388_608, chunkSize: 4_194_304)
        XCTAssertEqual(ranges.count, 2)
        XCTAssertEqual(ranges[0].upperBound, 4_194_303)
        XCTAssertEqual(ranges[1].upperBound, 8_388_607)
    }

    func testContentRangeHeader() {
        let header = OutlookAttachmentUploader.contentRangeHeader(
            range: 0...4_194_303,
            totalSize: 10_000_000
        )
        XCTAssertEqual(header, "bytes 0-4194303/10000000")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: FAIL — `OutlookAttachmentUploader` not found

- [ ] **Step 3: Create OutlookAttachmentUploader**

```swift
// Gus/Services/Email/OutlookAttachmentUploader.swift
import Foundation
import os

/// Handles Microsoft Graph API upload sessions for large attachments (>3 MB).
/// Uses chunked PUT uploads with retry and progress reporting.
struct OutlookAttachmentUploader: Sendable {
    private static let logger = Logger(subsystem: "com.gus", category: "OutlookAttachmentUploader")
    static let chunkSize = 4 * 1024 * 1024 // 4 MB per Microsoft recommendation
    static let simpleUploadLimit = 3 * 1024 * 1024 // 3 MB — above this, use upload session
    private static let maxRetries = 3

    /// Upload a large attachment to a draft message via upload session.
    /// Returns when the upload is complete.
    static func uploadLargeAttachment(
        accessToken: String,
        draftMessageID: String,
        attachment: ComposeAttachment,
        onProgress: @Sendable (Double) -> Void = { _ in }
    ) async throws {
        let fileData = try Data(contentsOf: attachment.fileURL)
        let fileSize = fileData.count

        // Step 1: Create upload session
        let sessionURL = try await createUploadSession(
            accessToken: accessToken,
            draftMessageID: draftMessageID,
            filename: attachment.filename,
            contentType: attachment.contentType,
            fileSize: fileSize
        )

        // Step 2: Upload chunks
        let ranges = chunkRanges(fileSize: fileSize, chunkSize: chunkSize)
        for (index, range) in ranges.enumerated() {
            let chunkData = fileData[range.lowerBound...range.upperBound]
            try await uploadChunk(
                sessionURL: sessionURL,
                chunkData: Data(chunkData),
                range: range,
                totalSize: fileSize
            )

            let progress = Double(index + 1) / Double(ranges.count)
            onProgress(progress)
        }

        logger.info("Large attachment upload complete: \(attachment.filename) (\(fileSize) bytes)")
    }

    /// Cancel an in-progress upload session.
    static func cancelSession(sessionURL: String) async {
        guard let url = URL(string: sessionURL) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        _ = try? await URLSession.shared.data(for: request)
        logger.info("Cancelled upload session")
    }

    // MARK: - Chunk Calculation (exposed for testing)

    static func chunkRanges(fileSize: Int, chunkSize: Int) -> [ClosedRange<Int>] {
        var ranges: [ClosedRange<Int>] = []
        var offset = 0
        while offset < fileSize {
            let end = min(offset + chunkSize - 1, fileSize - 1)
            ranges.append(offset...end)
            offset = end + 1
        }
        return ranges
    }

    static func contentRangeHeader(range: ClosedRange<Int>, totalSize: Int) -> String {
        "bytes \(range.lowerBound)-\(range.upperBound)/\(totalSize)"
    }

    // MARK: - Private API Calls

    private static func createUploadSession(
        accessToken: String,
        draftMessageID: String,
        filename: String,
        contentType: String,
        fileSize: Int
    ) async throws -> String {
        let baseURL = "https://graph.microsoft.com/v1.0/me"
        let urlString = "\(baseURL)/messages/\(draftMessageID)/attachments/createUploadSession"
        guard let url = URL(string: urlString) else {
            throw EmailProviderError.invalidResponse
        }

        let body: [String: Any] = [
            "AttachmentItem": [
                "@odata.type": "#microsoft.graph.fileAttachment",
                "name": filename,
                "contentType": contentType,
                "size": fileSize,
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw EmailProviderError.apiError((response as? HTTPURLResponse)?.statusCode ?? 500, body)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uploadURL = json["uploadUrl"] as? String else {
            throw EmailProviderError.invalidResponse
        }

        return uploadURL
    }

    private static func uploadChunk(
        sessionURL: String,
        chunkData: Data,
        range: ClosedRange<Int>,
        totalSize: Int
    ) async throws {
        guard let url = URL(string: sessionURL) else {
            throw EmailProviderError.invalidResponse
        }

        var lastError: Error?
        for attempt in 0..<maxRetries {
            do {
                var request = URLRequest(url: url)
                request.httpMethod = "PUT"
                request.setValue(
                    contentRangeHeader(range: range, totalSize: totalSize),
                    forHTTPHeaderField: "Content-Range"
                )
                request.setValue("\(chunkData.count)", forHTTPHeaderField: "Content-Length")
                request.httpBody = chunkData

                let (_, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode) else {
                    throw EmailProviderError.apiError(
                        (response as? HTTPURLResponse)?.statusCode ?? 500,
                        "Chunk upload failed"
                    )
                }
                return // Success
            } catch {
                lastError = error
                let delay = pow(2.0, Double(attempt)) // 1s, 2s, 4s
                logger.warning("Chunk upload attempt \(attempt + 1) failed, retrying in \(delay)s")
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }

        throw lastError ?? EmailProviderError.apiError(500, "Upload failed after \(maxRetries) retries")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/OutlookAttachmentUploader.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add OutlookAttachmentUploader — chunked upload sessions for large files"
```

---

### Task 11: Update OutlookProvider for Attachments

**Files:**
- Modify: `Gus/Services/Email/OutlookProvider.swift:64-77,332-354`

- [ ] **Step 1: Update buildOutlookMessage to include attachments**

In `OutlookProvider.swift`, modify `buildOutlookMessage`:

```swift
private func buildOutlookMessage(data: EmailComposeData) -> [String: Any] {
    var msg: [String: Any] = [
        "subject": data.subject,
        "body": [
            "contentType": data.bodyHTML.isEmpty ? "text" : "html",
            "content": data.bodyHTML.isEmpty ? data.bodyText : data.bodyHTML,
        ],
        "toRecipients": data.toAddresses.map {
            ["emailAddress": ["address": $0]]
        },
    ]
    if !data.ccAddresses.isEmpty {
        msg["ccRecipients"] = data.ccAddresses.map {
            ["emailAddress": ["address": $0]]
        }
    }
    if !data.bccAddresses.isEmpty {
        msg["bccRecipients"] = data.bccAddresses.map {
            ["emailAddress": ["address": $0]]
        }
    }

    // Small attachments (≤3 MB each) — inline as base64
    var attachmentArray: [[String: Any]] = []
    let smallAttachments = data.attachments.filter { $0.fileSize <= OutlookAttachmentUploader.simpleUploadLimit }
    for attachment in smallAttachments {
        if let fileData = try? Data(contentsOf: attachment.fileURL) {
            attachmentArray.append([
                "@odata.type": "#microsoft.graph.fileAttachment",
                "name": attachment.filename,
                "contentType": attachment.contentType,
                "contentBytes": fileData.base64EncodedString(),
            ])
        }
    }

    // Inline images
    for image in data.inlineImages {
        if let imageData = try? Data(contentsOf: image.fileURL) {
            attachmentArray.append([
                "@odata.type": "#microsoft.graph.fileAttachment",
                "name": image.filename,
                "contentType": image.contentType,
                "contentBytes": imageData.base64EncodedString(),
                "isInline": true,
                "contentId": image.contentID,
            ])
        }
    }

    if !attachmentArray.isEmpty {
        msg["attachments"] = attachmentArray
    }

    return msg
}
```

- [ ] **Step 2: Update send() for large file upload sessions**

Replace the `send()` method:

```swift
func send(accessToken: String, data: EmailComposeData) async throws {
    let largeAttachments = data.attachments.filter {
        $0.fileSize > OutlookAttachmentUploader.simpleUploadLimit
    }

    if largeAttachments.isEmpty {
        // Simple send — all attachments inline in JSON
        let urlString = "\(Self.baseURL)/sendMail"
        let message = buildOutlookMessage(data: data)
        let body: [String: Any] = ["message": message]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    } else {
        // Draft-based send with upload sessions for large files
        // Step 1: Create draft (with small attachments + inline images)
        let draftURL = "\(Self.baseURL)/messages"
        let message = buildOutlookMessage(data: data)
        let draftData = try await apiPostReturningData(url: draftURL, accessToken: accessToken, json: message)
        guard let draftJSON = try? JSONSerialization.jsonObject(with: draftData) as? [String: Any],
              let draftID = draftJSON["id"] as? String else {
            throw EmailProviderError.invalidResponse
        }

        // Step 2: Upload large attachments via sessions
        for attachment in largeAttachments {
            try await OutlookAttachmentUploader.uploadLargeAttachment(
                accessToken: accessToken,
                draftMessageID: draftID,
                attachment: attachment
            )
        }

        // Step 3: Send the draft
        let sendURL = "\(Self.baseURL)/messages/\(draftID)/send"
        try await apiPost(url: sendURL, accessToken: accessToken, json: [:] as [String: String])
    }
}
```

- [ ] **Step 3: Update reply() to include attachments**

```swift
func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {
    let hasAttachments = !data.attachments.isEmpty || !data.inlineImages.isEmpty
    if !hasAttachments {
        // Simple reply — no attachments
        let urlString = "\(Self.baseURL)/messages/\(messageID)/reply"
        let body: [String: Any] = ["comment": data.bodyText]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    } else {
        // Reply with attachments uses draft-based flow
        let urlString = "\(Self.baseURL)/messages/\(messageID)/createReply"
        let replyData = try await apiPostReturningData(url: urlString, accessToken: accessToken, json: [:] as [String: String])
        guard let replyJSON = try? JSONSerialization.jsonObject(with: replyData) as? [String: Any],
              let draftID = replyJSON["id"] as? String else {
            throw EmailProviderError.invalidResponse
        }

        // Update draft body and add small attachments
        let updateURL = "\(Self.baseURL)/messages/\(draftID)"
        let updateBody = buildOutlookMessage(data: data)
        try await apiPatch(url: updateURL, accessToken: accessToken, json: updateBody)

        // Upload large attachments
        let largeAttachments = data.attachments.filter {
            $0.fileSize > OutlookAttachmentUploader.simpleUploadLimit
        }
        for attachment in largeAttachments {
            try await OutlookAttachmentUploader.uploadLargeAttachment(
                accessToken: accessToken,
                draftMessageID: draftID,
                attachment: attachment
            )
        }

        // Send the draft
        let sendURL = "\(Self.baseURL)/messages/\(draftID)/send"
        try await apiPost(url: sendURL, accessToken: accessToken, json: [:] as [String: String])
    }
}
```

- [ ] **Step 4: Add apiPostReturningData helper**

The existing `apiPost` doesn't return response data. Add a variant that does (needed for draft creation):

```swift
@discardableResult
private func apiPostReturningData(url: String, accessToken: String, json: Any) async throws -> Data {
    guard let url = URL(string: url) else { throw EmailProviderError.invalidResponse }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: json)
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw EmailProviderError.invalidResponse }
    if http.statusCode == 401 { throw EmailProviderError.unauthorized }
    guard (200...299).contains(http.statusCode) else {
        let body = String(data: data, encoding: .utf8) ?? ""
        throw EmailProviderError.apiError(http.statusCode, body)
    }
    return data
}
```

- [ ] **Step 5: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: BUILD SUCCEEDED, all tests pass

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/Email/OutlookProvider.swift
git commit -m "feat: update OutlookProvider — attachment support with upload sessions"
```

---

## Chunk 6: Draft Persistence + Compose Service Updates

### Task 12: Add Draft Attachment Persistence to EmailDraft

**Files:**
- Modify: `Gus/Models/EmailDraft.swift`
- Test: `GusTests/ComposeAttachmentTests.swift`

- [ ] **Step 1: Add draft attachment persistence tests**

Append to `ComposeAttachmentTests.swift`:

```swift
    // MARK: - Draft Attachment Persistence

    func testDraftAttachmentMetadataRoundTrip() {
        let metadata = [
            DraftAttachmentMetadata(
                filename: "report.pdf",
                contentType: "application/pdf",
                fileSize: 1024,
                storageFilename: "abc-123.pdf",
                isInline: false,
                contentID: nil
            ),
            DraftAttachmentMetadata(
                filename: "photo.png",
                contentType: "image/png",
                fileSize: 2048,
                storageFilename: "def-456.png",
                isInline: true,
                contentID: "cid-789"
            ),
        ]

        let encoded = try? JSONEncoder().encode(metadata)
        XCTAssertNotNil(encoded)

        let decoded = try? JSONDecoder().decode([DraftAttachmentMetadata].self, from: encoded!)
        XCTAssertEqual(decoded?.count, 2)
        XCTAssertEqual(decoded?[0].filename, "report.pdf")
        XCTAssertFalse(decoded?[0].isInline ?? true)
        XCTAssertTrue(decoded?[1].isInline ?? false)
        XCTAssertEqual(decoded?[1].contentID, "cid-789")
    }
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL — `DraftAttachmentMetadata` not found

- [ ] **Step 3: Add DraftAttachmentMetadata and update EmailDraft**

Create `Gus/Models/DraftAttachmentMetadata.swift`:

```swift
// Gus/Models/DraftAttachmentMetadata.swift
import Foundation

/// Metadata for a single attachment stored with a draft.
/// JSON-encoded into EmailDraft.draftAttachmentsData.
struct DraftAttachmentMetadata: Codable, Sendable {
    let filename: String
    let contentType: String
    let fileSize: Int
    let storageFilename: String  // UUID-based name to avoid collisions
    let isInline: Bool
    let contentID: String?       // CID for inline images
}
```

Modify `EmailDraft.swift` — add after `updatedAt`:

```swift
var draftAttachmentsData: Data? = nil
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/DraftAttachmentMetadata.swift Gus/Models/EmailDraft.swift GusTests/ComposeAttachmentTests.swift
git commit -m "feat: add draft attachment metadata persistence"
```

---

### Task 13: Update EmailComposeService for Staging Cleanup and Forward Prep

**Files:**
- Modify: `Gus/Services/EmailComposeService.swift`

- [ ] **Step 1: Add staging cleanup to send/reply success paths**

Add `ComposeStagingService` usage and cleanup:

```swift
// Add to EmailComposeService:

private let stagingService = ComposeStagingService()

/// Send a new email, then clean up staging files.
@MainActor
func send(account: EmailAccount, data: EmailComposeData, sessionID: UUID) async throws {
    guard !isSending else { return }
    isSending = true
    defer {
        isSending = false
        stagingService.cleanup(sessionID: sessionID)
    }

    guard let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
        throw ComposeError.noToken
    }

    let provider = syncService.providerFor(account)
    try await provider.send(accessToken: token, data: data)
    logger.info("Sent email to \(data.toAddresses.joined(separator: ", "))")
    lastError = nil
}

/// Reply to an existing message, then clean up staging files.
@MainActor
func reply(account: EmailAccount, messageID: String, data: EmailComposeData, sessionID: UUID) async throws {
    guard !isSending else { return }
    isSending = true
    defer {
        isSending = false
        stagingService.cleanup(sessionID: sessionID)
    }

    guard let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
        throw ComposeError.noToken
    }

    let provider = syncService.providerFor(account)
    try await provider.reply(accessToken: token, messageID: messageID, data: data)
    logger.info("Replied to message \(messageID)")
    lastError = nil
}
```

**Note:** Keep the old `send(account:data:)` and `reply(account:messageID:data:)` signatures as convenience overloads (calling the new version with a dummy sessionID) to avoid breaking existing call sites until EmailComposeView is updated. OR update EmailComposeView to pass `sessionID`. The implementer should choose the approach that compiles cleanly.

- [ ] **Step 2: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: PASS (existing tests still use old signatures or updated as needed)

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/EmailComposeService.swift
git commit -m "feat: add staging cleanup to EmailComposeService send/reply"
```

---

### Task 14: Update MockEmailProvider (Test Stubs)

**Files:**
- Modify: `GusTests/EmailSyncTests.swift` — update MockEmailProvider if needed

- [ ] **Step 1: Check if MockEmailProvider needs updates**

If the protocol signatures haven't changed (they shouldn't — `send()` and `reply()` still take `EmailComposeData`), no mock changes are needed. But verify the build still passes.

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

If there are compilation errors in `EmailSyncTests.swift`, add empty stubs for any new protocol methods.

- [ ] **Step 2: Commit if changes were needed**

```bash
git add GusTests/EmailSyncTests.swift
git commit -m "fix: update MockEmailProvider stubs for attachment support"
```

---

## Verification

After all tasks are complete:

1. `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build` — builds clean
2. `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test` — all tests pass
3. Launch app → compose new email → TextEditor is replaced by rich editor → drag an image into body → appears inline
4. Drag a non-image file into body → redirected to attachment bar as chip
5. Click Attach → file picker → selected file appears as chip
6. Remove chip via ✕ → disappears
7. Attachment count and size total updates live
8. Forward a message with attachments → original attachments auto-populate in bar
9. Exceed provider size limit → Send button disables with warning
10. Send email with attachments → completes without error
11. Ctrl+click in body → "Insert Image..." context menu → opens picker → inserts inline
12. Cmd+V paste image → appears inline at cursor
