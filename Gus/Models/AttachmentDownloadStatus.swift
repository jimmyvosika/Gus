// Gus/Models/AttachmentDownloadStatus.swift
import Foundation

enum AttachmentDownloadStatus: String, Codable, CaseIterable, Sendable {
    case notDownloaded
    case downloading
    case downloaded
    case quarantined
    case failed
}
