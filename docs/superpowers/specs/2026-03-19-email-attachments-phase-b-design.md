# Email Attachments — Phase B: Compose + Attach

**Date:** 2026-03-19
**Status:** Approved
**Scope:** Attaching files to outgoing email (compose, reply, forward), inline images, drag-and-drop, clipboard paste, large file upload

## Overview

Phase A added attachment display and downloading. Phase B adds the ability to attach files to outgoing emails. The core UX principle is zone-based behavior: where you drop or paste a file determines whether it becomes a regular attachment or an inline image.

## Zone-Based Input Model

The compose window has two zones:

### Header Zone (From, To, CC, Subject + attachment bar)

Anything dropped or added here becomes a **regular attachment**, shown as a removable chip in the attachment bar. This zone also contains the "Attach File" button.

### Body Zone (rich text editor)

Images dropped or pasted here become **inline images**, rendered at the cursor position within the text. Non-image files dropped into the body zone are redirected to the attachment bar as regular attachments.

### Input Methods

| Method | Target | Result |
|--------|--------|--------|
| Attach button (paperclip in toolbar) | N/A — opens file picker | Regular attachment chip |
| Drag-and-drop file onto header/attachment bar | Header zone | Regular attachment chip |
| Drag-and-drop image onto body | Body zone | Inline image at drop point |
| Drag-and-drop non-image onto body | Body zone | Redirected → regular attachment chip |
| Cmd+V paste image while cursor in body | Body zone | Inline image at cursor |
| Right-click in body → "Insert Image..." | Body zone | File picker (images only) → inline at cursor |

### Forward Behavior

When forwarding a message with attachments, all non-inline attachments from the original message are auto-carried forward, downloading on demand if any are not yet on disk. They appear pre-populated in the attachment bar. The user can remove any before sending.

If an attachment download fails during forward preparation, the chip shows a red "Failed" state with retry and remove options.

## Data Model Changes

### Changes to `EmailComposeData`

`EmailComposeData` currently uses all `let` properties. Add two new fields with defaults so existing call sites don't break:

```swift
var attachments: [ComposeAttachment] = []
var inlineImages: [ComposeInlineImage] = []
```

**Note:** All existing `let` properties in `EmailComposeData` should remain `let`. The new attachment fields use `var` with defaults.

### New Struct: `ComposeAttachment`

```swift
struct ComposeAttachment: Identifiable, Sendable {
    let id: UUID
    let filename: String
    let contentType: String
    let fileURL: URL           // File on disk — NOT held in memory
    let fileSize: Int
    let isForwarded: Bool
}
```

**Memory management:** Attachments store a `fileURL` pointing to a temporary file on disk, NOT an in-memory `Data` blob. This avoids copying potentially large files (up to 150 MB for Outlook) through value-type structs. Files are staged to `~/.gus/compose-staging/{composeSessionID}/{filename}` when added, and cleaned up after send or discard. The actual `Data` bytes are read from disk only at send time, streamed per-attachment.

### New Struct: `ComposeInlineImage`

```swift
struct ComposeInlineImage: Identifiable, Sendable {
    let id: UUID               // Unique identifier for SwiftUI list rendering
    let contentID: String      // CID for <img src="cid:xxx"> references
    let filename: String       // e.g. "paste-001.png"
    let contentType: String    // "image/png" or "image/jpeg"
    let fileURL: URL           // Staged file on disk, same as ComposeAttachment
}
```

### Size Limits

| Provider | Total message limit | Simple upload limit | Large file strategy |
|----------|-------------------|--------------------|--------------------|
| Outlook | 150 MB | 3 MB (base64 inline) | Upload session for files > 3 MB |
| Gmail | 18 MB effective | 25 MB API limit (base64url raw) | Resumable upload for larger (future) |

**Gmail base64 overhead:** Base64 encoding inflates data by ~33%. A 25 MB API limit means ~18 MB of actual attachment data. The UI enforces the 18 MB effective limit for Gmail accounts, not the raw 25 MB API limit. This avoids silent send failures.

- If total exceeds the provider limit (18 MB Gmail, 150 MB Outlook), the Send button disables with a warning: "Attachments exceed the {limit} limit for {provider}."
- Individual files > 10 MB show a non-blocking note: "Large file — sending may take a moment."
- Running total displayed in the attachment bar: "3 files · 4.2 MB".

## Rich Body Editor

### `ComposeBodyEditor` (NSViewRepresentable wrapping NSTextView)

Replaces the plain `TextEditor` in `EmailComposeView`. NSTextView provides:

- Standard text editing (typing, selection, undo/redo, Cmd+A, spell check) for free
- Inline image display via `NSTextAttachment`
- Native drag-and-drop handling
- Paste interception for clipboard images

### Drop Behavior

- Image file dropped in body → `NSTextAttachment` inserted at drop point
- Non-image file dropped in body → the NSTextView coordinator calls an `onNonImageDrop: ([URL]) -> Void` callback, which the parent `EmailComposeView` handles by adding files to the attachment bar. This uses a direct callback rather than relying on SwiftUI `.onDrop` event bubbling, which is unreliable across NSViewRepresentable boundaries.
- Any file dropped on header/attachment area → attachment bar chip

### Context Menu

Adds "Insert Image..." to the NSTextView context menu. Opens `NSOpenPanel` filtered to image UTTypes. Inserts the selected image as `NSTextAttachment` at the current cursor position.

### Content Extraction on Send

Walk the `NSAttributedString`:
1. Text runs → HTML paragraphs
2. `NSTextAttachment` runs → generate a CID, store image data in a `ComposeInlineImage`, emit `<img src="cid:{contentID}">` in the HTML

This produces both `bodyHTML` and the `inlineImages` array for `EmailComposeData`.

### Image Display

- Inline images are aspect-fit to the editor width (max ~500px display width)
- Large images are scaled down for display but sent at original resolution

## Attachment Bar UI

### `ComposeAttachmentBar` View

Sits between the header form fields and the body editor. Hidden when no attachments exist, slides in with animation.

**Layout:**
- Horizontal scrolling row of attachment chips
- Right side: 📎 "Attach File" button + running total ("3 files · 4.2 MB")

**Each chip shows:**
- File-type SF Symbol (reusing `AttachmentFileType` from Phase A)
- Filename (truncated)
- File size
- ✕ remove button

**Forwarded attachment chips** have a subtle "Fwd" badge to distinguish from newly added files.

**Forward auto-population flow:**
1. User clicks Forward on a message with attachments
2. Compose view opens, attachment bar pre-fills with chips for each non-inline original attachment
3. Not-yet-downloaded attachments show a spinner and "Downloading..." state
4. Download failure → chip turns red with "Failed" — user can retry or remove
5. User can remove any forwarded attachment before sending

## Provider Protocol Changes

The existing `send()` and `reply()` methods take `EmailComposeData`. Since `attachments` and `inlineImages` are added to that struct, no protocol signature changes are needed — only updated implementations.

### Forward Implementation

Forward currently uses the `send()` path (not `reply()`). This remains the same — forward is just a new message with pre-populated content and attachments. The forwarded message's original attachments are included as regular `ComposeAttachment` entries with `isForwarded: true`. No special `forward()` protocol method is needed.

For threading: forwarded messages do NOT need `In-Reply-To` or `References` headers. They are new message threads. Outlook's dedicated `POST /me/messages/{id}/forward` endpoint exists but is limited (doesn't support custom attachments well), so we use the standard `send()` path for both providers.

### Outlook Implementation

**Simple send (total ≤ 3 MB):**
Base64-encode each attachment, include in the JSON body of `POST /me/sendMail` under the `attachments` array. Inline images set `isInline: true` and `contentId` matching the CID. Read file bytes from `fileURL` at send time.

**Large attachment send (any single file > 3 MB):**
1. Create a draft: `POST /me/messages` with body + small attachments
2. For each large attachment: `POST /me/messages/{id}/attachments/createUploadSession`, then upload in 4 MB chunks via `PUT`
3. Send the draft: `POST /me/messages/{id}/send`

**Upload session error handling:**
- Individual chunk failures: retry up to 3 times with exponential backoff (1s, 2s, 4s)
- If all retries fail: cancel the upload session, delete the draft, surface error to user
- Upload sessions expire after ~1 hour (Microsoft's default). For very large files, track elapsed time and warn if approaching expiry.
- User cancels (closes compose window during upload): cancel the upload session via `DELETE` on the session URL, delete the draft
- Progress reporting: update the Send button to show "Uploading... (45%)" during multi-chunk uploads

**Reply with attachments:** `POST /me/messages/{id}/reply` with attachments in the request body, or draft-based flow for large files.

### Gmail Implementation

Build a raw RFC 2822 MIME message:
- `multipart/mixed` wrapper for the overall message
- `multipart/related` for body + inline images (with CID references)
- `multipart/alternative` for text/plain + text/html body
- Each attachment as a MIME part with `Content-Disposition: attachment`
- Each inline image as a MIME part with `Content-Disposition: inline` and `Content-ID: <cid>`

Read file bytes from `fileURL` at send time, base64url-encode the entire message. `POST /me/messages/send` with the raw body.

**Reply with attachments:** Same MIME structure, include `threadId` and `In-Reply-To` / `References` headers.

## Draft Attachment Persistence

### Storage

- `EmailDraft` model gets: `var draftAttachmentsData: Data? = nil` — JSON-encoded array of `{ filename, contentType, fileSize, storageFilename, isInline, contentID }` metadata
- `storageFilename` is a UUID-based unique name (e.g., `{UUID}.{extension}`) to avoid collisions when multiple attachments share the same `filename`. The original `filename` is preserved in the metadata for display purposes.
- File bytes saved to `~/.gus/draft-attachments/{draftID}/{storageFilename}`
- Inline images saved the same way, with their CID in the metadata

### Load (Draft Round-Trip)

On draft load:
1. Parse `draftAttachmentsData` JSON to get the metadata array
2. For each regular attachment: load file from `~/.gus/draft-attachments/{draftID}/{storageFilename}`, reconstruct `ComposeAttachment` with the file URL
3. For each inline image entry (where `isInline == true`): load file from disk, reconstruct `ComposeInlineImage`
4. Parse the draft's `bodyHTML` string, find all `<img src="cid:xxx">` tags via regex
5. Match each CID to the corresponding `ComposeInlineImage` from step 3
6. For each matched image, create an `NSTextAttachment` with the image data and insert it at the appropriate position in the `NSAttributedString`
7. Non-matched CID references (orphaned) are left as-is — they'll render as broken images, signaling data loss

**Source of truth:** During editing, the `NSAttributedString` in the NSTextView is the source of truth. On save/send, it is converted to HTML + extracted inline images. The stored `bodyHTML` is only used for draft persistence, never edited directly.

### Cleanup

On draft discard or successful send: delete `~/.gus/draft-attachments/{draftID}/` directory. Also delete compose staging files at `~/.gus/compose-staging/{composeSessionID}/`.

## Out of Scope

- **Phase C:** Virus/malware scanning before opening or sending attachments
- **Phase C:** AI/LLM analysis of attachment contents
- **Phase C:** Automated processing pipelines for attachments
- Gmail resumable upload (5–35 MB range) — can be added later if users hit the 25 MB wall
