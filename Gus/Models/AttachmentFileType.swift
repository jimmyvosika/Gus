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
