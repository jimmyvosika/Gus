# Email Attachments — Phase A: Display + Download

**Date:** 2026-03-19
**Status:** Approved
**Scope:** Attachment metadata sync, context-aware downloading, thumbnail previews, Quick Look integration, download-to-disk

## Overview

GUS currently has zero attachment handling. Emails with attachments show no indication, and there is no way to view or download attached files. This spec covers Phase A — making attachments visible, previewable, and downloadable. Future phases will cover compose (attaching files to outgoing email), security scanning, and AI-powered attachment analysis.

## Data Model

### New Model: `EmailAttachment` (SwiftData @Model)

| Property | Type | Default | Purpose |
|----------|------|---------|---------|
| `id` | `UUID` | `UUID()` | Primary key |
| `localMessageID` | `UUID` | `UUID()` | Links to `EmailMessage.id` (local UUID, stable across provider ID changes) |
| `providerAttachmentID` | `String` | `""` | Graph API / Gmail attachment ID |
| `filename` | `String` | `""` | Original filename |
| `contentType` | `String` | `""` | MIME type (`application/pdf`, `image/jpeg`, etc.) |
| `fileSize` | `Int` | `0` | Size in bytes |
| `isInline` | `Bool` | `false` | True for inline images embedded in HTML body |
| `downloadStatusRaw` | `String` | `"notDownloaded"` | Backing store for `AttachmentDownloadStatus` |
| `localFileURL` | `String` | `""` | Absolute path to downloaded file on disk. Empty string when not downloaded. |
| `thumbnailData` | `Data?` | `nil` | Cached thumbnail image data |
| `downloadError` | `String` | `""` | Error description when status is `.failed` |

All properties have defaults for lightweight migration compatibility.

**Note:** `localMessageID` uses the local `EmailMessage.id` UUID rather than `providerMessageID` because the provider message ID can change when emails are moved between folders (e.g., Outlook's `moveMessage()` returns a new ID). Using the stable local UUID prevents orphaning attachment records.

### New Enum: `AttachmentDownloadStatus`

```swift
enum AttachmentDownloadStatus: String, Codable, Sendable {
    case notDownloaded    // Metadata only, bytes not fetched
    case downloading      // Download in progress
    case downloaded       // File on disk, ready for preview
    case quarantined      // Threat detected, download blocked until user approves
    case failed           // Download attempted but failed (see downloadError)
}
```

### Changes to `EmailMessage`

- Add `hasAttachments: Bool = false`

Attachments are fetched via a query on `EmailAttachment` where `localMessageID == message.id`, not a SwiftData relationship (avoids migration complexity).

### Changes to `EmailMessageDTO`

- Add `hasAttachments: Bool = false`

This requires updating:
- `OutlookMessage` (private Codable struct in `OutlookProvider.swift`): add `let hasAttachments: Bool?`
- `OutlookMessage.toDTO()`: pass `hasAttachments: hasAttachments ?? false`
- `OutlookDeltaItem` (private Codable struct): add `let hasAttachments: Bool?`
- `OutlookDeltaItem.toDTO()`: pass `hasAttachments: hasAttachments ?? false`
- `GmailProvider` message parsing: check for `hasAttachment` label or non-body MIME parts

Inline attachments (`isInline == true`) are excluded from the attachment drawer UI and from the message row indicator count, as they are already rendered in the HTML body.

## Download Strategy Engine

### `AttachmentDownloadPolicy`

A pure struct (no state) that decides per-attachment whether to download, defer, or quarantine based on the email's existing threat classification and sender trust level.

```swift
struct AttachmentDownloadPolicy {
    static func decide(
        threatCategory: ThreatCategory?,
        senderTrust: TrustLevel,
        fileSize: Int,
        hasAutomationRule: Bool
    ) -> AttachmentDownloadStatus { ... }
}
```

**Decision matrix:**

| Email Threat Category | Sender Trust | Action |
|----------------------|--------------|--------|
| `.phishing`, `.highRisk` | Any | **Quarantine** — metadata only, no bytes on disk |
| `.spam` | Any | **Quarantine** |
| `.suspicious` | `.trusted` | **Download eagerly** — trust overrides suspicion |
| `.suspicious` | `.neutral` | **Metadata only** — wait for user click |
| `.safe`, `.bulk` | `.trusted` | **Download eagerly** — all attachments immediately |
| `.safe`, `.bulk` | `.neutral` | **Smart threshold** — auto-download ≤ 2MB, lazy-download larger |
| Any | `.blocked` | **Quarantine** — never download from blocked senders |

**Workflow automation override:** If an `EmailAutoRule` exists for this sender/domain where `isFullyAutonomous == true`, download the full file immediately regardless of size. The `isFullyAutonomous` flag indicates the user has explicitly promoted this rule for unattended processing, which implies attachment access is needed. The `hasAutomationRule` parameter to `decide()` encapsulates this check — the caller queries `EmailAutoRule` and passes the boolean.

### File Type Icon Mapping

| Category | SF Symbol | File Extensions |
|----------|-----------|-----------------|
| Images | `photo` | jpg, jpeg, png, gif, heic, webp, bmp, tiff |
| PDFs | `doc.richtext` | pdf |
| Spreadsheets | `tablecells` | xlsx, xls, csv, tsv |
| Documents | `doc.text` | docx, doc, txt, rtf, pages |
| Presentations | `rectangle.on.rectangle` | pptx, ppt, key |
| Code | `chevron.left.forwardslash.chevron.right` | js, py, php, swift, html, css, json, xml, yml |
| Archives | `doc.zipper` | zip, rar, 7z, tar, gz |
| Audio/Video | `play.rectangle` | mp3, mp4, mov, wav, avi, mkv, m4a |
| Generic | `paperclip` | everything else |

Mapping is determined by file extension (extracted from `filename`), with MIME `contentType` as fallback.

## Provider Protocol Changes

### New Methods on `EmailProviderProtocol`

```swift
func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO]
func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data
```

### `AttachmentDTO`

```swift
struct AttachmentDTO: Sendable {
    let id: String
    let filename: String
    let contentType: String
    let fileSize: Int
    let isInline: Bool
}
```

### Implementation Notes

**OutlookProvider (Microsoft Graph API):**
- Add `hasAttachments` to the `$select` field list in `fetchMessages()` and `fetchDelta()`. This requires modifying the private `OutlookMessage` and `OutlookDeltaItem` Codable structs to include `hasAttachments: Bool?`.
- `fetchAttachmentMetadata()` calls `GET /messages/{id}/attachments?$select=id,name,contentType,size,isInline`
- `downloadAttachment()` calls `GET /messages/{id}/attachments/{attachmentId}` and extracts `contentBytes` (base64-encoded), decoding to `Data`

**GmailProvider:**
- `fetchAttachmentMetadata()` re-uses the already-fetched message payload (or calls `GET /messages/{id}?format=full&fields=payload`) and recursively walks `payload.parts` to find parts where `filename` is non-empty and `body.attachmentId` is present, returning those as `AttachmentDTO`. The actual file bytes are NOT returned here — they must be fetched separately via `downloadAttachment()`.
- `downloadAttachment()` calls `GET /messages/{id}/attachments/{attachmentId}` and base64url-decodes the `data` field

## Sync Flow

### During Email Sync (in `EmailSyncService`)

1. When processing a new message, read `hasAttachments` from the DTO and set it on `EmailMessage`
2. If `hasAttachments == true`:
   a. Call `fetchAttachmentMetadata()` to get the attachment list
   b. Create `EmailAttachment` records with `.notDownloaded` status, setting `localMessageID = message.id`
   c. Consult `AttachmentDownloadPolicy.decide()` for each non-inline attachment (using the message's `threatCategory`, sender's `userTrustLevel`, and whether a matching fully-autonomous `EmailAutoRule` exists)
   d. For each attachment where policy returns `.downloaded` (meaning "download now"): queue for background download
   e. For each attachment where policy returns `.quarantined`: set status to `.quarantined`
   f. For each attachment where policy returns `.notDownloaded`: leave as-is
3. Attachment downloads run after the main sync loop completes — emails appear in the UI immediately, attachments trickle in asynchronously

### Background Download Task

- Processes download queue sequentially (one at a time to avoid hammering the API)
- For each attachment:
  1. Set status to `.downloading`
  2. Call `downloadAttachment()` to fetch bytes
  3. Save to `~/.gus/attachments/{accountID}/{messageID}/{filename}`
  4. Generate thumbnail (see Thumbnail Generation below)
  5. Set status to `.downloaded`, save `localFileURL`
  6. On error: set status to `.failed`, save error description in `downloadError`

### On-Demand Download (user clicks an attachment)

- New service: `EmailAttachmentService` — `@MainActor`-bound `@Observable` class, injected with the same `ModelContext` as `EmailSyncService`. Background download `Task`s are launched as `Task { @MainActor in ... }` following the established project pattern.
- Method: `download(attachment: EmailAttachment) async`
- For `.notDownloaded`: fetches bytes, saves, generates thumbnail, updates status. On failure: sets `.failed` with error detail.
- For `.quarantined`: shows confirmation dialog ("This attachment is from a suspicious email. Download anyway?"), then proceeds if user approves
- For `.failed`: retry — re-attempt download, same flow as `.notDownloaded`
- For `.downloading`: no-op (already in progress)
- For `.downloaded`: no-op (already on disk)

## Thumbnail Generation

After an attachment is downloaded, generate a thumbnail and cache it in `thumbnailData`:

| File Type | Method |
|-----------|--------|
| Images (jpg, png, gif, etc.) | `NSImage` → aspect-fit into 120×90 bounding box, encode as JPEG data |
| PDFs | `PDFDocument.page(at: 0)?.thumbnail(of: size, for: .mediaBox)` aspect-fit into 120×90 bounding box |
| Spreadsheets, code, other | No rendered thumbnail — UI shows styled file-type SF Symbol with filename |

120×90 is a bounding box, not an exact pixel size. Thumbnails are aspect-fit (no distortion, no cropping). Thumbnail data is stored on the `EmailAttachment` model for instant display without re-reading the file.

## UI Components

### 1. Message List Row Indicator (`EmailMessageRow`)

When `message.hasAttachments == true`, show a small indicator in the row:

- Fetch non-inline attachment records for the message (`isInline == false`)
- Collect distinct file type categories using the icon mapping
- **1-2 distinct types** → show their SF Symbol icons (e.g., `photo` + `tablecells`)
- **3+ distinct types** → show `paperclip` SF Symbol + total count number
- **All quarantined** → tint icons orange/red
- Positioned right-aligned in the row, same visual weight as the star icon

### 2. Email Detail Header Badge (`EmailMessageDetailView`)

In the header area, next to the subject line:

- Capsule badge: paperclip SF Symbol + non-inline attachment count
- Blue tint normally; orange tint if any attachments are quarantined
- Clicking the badge toggles the attachment drawer open/closed

### 3. Attachment Drawer (new view: `EmailAttachmentDrawer`)

Pinned to the bottom of the email detail pane, above the GUS command bar. Two states:

**Collapsed (default when non-inline attachments exist):**
- Summary bar: paperclip icon + "N attachments" label + `▼ Show` toggle
- Does NOT show individual chips — this keeps it truly thin/compact

**Expanded (user clicks ▼ Show, or clicks header badge):**
- Scrollable chip row: each chip shows file-type SF Symbol + filename + file size + ⬇ download button
- Below chips: horizontal scrolling strip of thumbnails (aspect-fit into 120×90 bounding box)
- Image thumbnails show actual image content
- PDF thumbnails show rendered page 1
- Other types show styled file-type icon with filename label
- Clicking a chip or thumbnail: if downloaded → macOS Quick Look; if not downloaded → download first, then Quick Look
- Clicking ⬇ on a chip: NSSavePanel to save the file to a user-chosen location
- `.failed` attachments show a red tint with a retry button
- Quarantined attachments show a lock icon overlay with "Click to approve download" label

### Quick Look Integration

Use `QLPreviewPanel` (AppKit) to present native Quick Look previews:
- Implement `QLPreviewPanelDataSource` and `QLPreviewPanelDelegate`
- Preview items point to the local file URL on disk
- Works automatically for PDFs, images, Office documents, text files, and most other types macOS knows about

## File Storage + Cleanup

**Directory structure:**
```
~/.gus/attachments/
  {accountID}/
    {messageID}/
      photo_evidence.jpg
      Incident_Report.pdf
```

**Cleanup rules:**
- When an email is deleted from GUS (via user action or sync removal), delete its attachment directory
- Optional cache limit setting (default: 500MB). When total attachment storage exceeds the limit, remove the oldest downloaded attachment files (by download date). When evicting: delete the file from disk, clear `localFileURL` to `""`, clear `thumbnailData` to `nil`, reset `downloadStatusRaw` to `"notDownloaded"`. Metadata records remain so files can be re-fetched on demand.

## Out of Scope (Future Phases)

- **Phase B:** Attaching files to compose/reply/forward
- **Phase C:** Virus/malware scanning before opening attachments
- **Phase C:** AI/LLM analysis of attachment contents (reading PDFs, extracting spreadsheet data, creating tasks from attachment content)
- **Phase C:** Automated processing pipelines (e.g., "every time this nightly report arrives, extract row 3 column B")
