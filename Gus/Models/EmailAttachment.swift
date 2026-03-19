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
