// Gus/Models/ComposeAttachment.swift
import Foundation

/// A file attached to an outgoing email (compose, reply, forward).
/// Stores a fileURL pointing to a staged file on disk — NOT an in-memory Data blob.
/// Files are staged to ~/.gus/compose-staging/{composeSessionID}/{filename}.
struct ComposeAttachment: Identifiable, Sendable, Equatable {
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
    let contentID: String
    let filename: String
    let contentType: String
    let fileURL: URL
}
