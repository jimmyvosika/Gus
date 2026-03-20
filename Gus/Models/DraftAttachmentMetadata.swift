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
