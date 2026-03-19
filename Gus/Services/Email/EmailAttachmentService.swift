// Gus/Services/Email/EmailAttachmentService.swift
import Foundation
import SwiftData
import OSLog
import AppKit
import PDFKit

@Observable
@MainActor
final class EmailAttachmentService {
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
