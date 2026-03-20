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

    func stagingDirectory(for sessionID: UUID) -> URL {
        baseDirectory.appendingPathComponent(sessionID.uuidString)
    }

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

    @discardableResult
    func stageFile(data: Data, filename: String, sessionID: UUID) throws -> URL {
        let dir = stagingDirectory(for: sessionID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let destinationURL = dir.appendingPathComponent(filename)
        try data.write(to: destinationURL)
        Self.logger.info("Staged data as file: \(filename) → \(dir.lastPathComponent)")
        return destinationURL
    }

    func cleanup(sessionID: UUID) {
        let dir = stagingDirectory(for: sessionID)
        try? FileManager.default.removeItem(at: dir)
        Self.logger.info("Cleaned up staging for session \(sessionID.uuidString)")
    }

    func cleanupDraftAttachments(draftID: UUID) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus/draft-attachments")
            .appendingPathComponent(draftID.uuidString)
        try? FileManager.default.removeItem(at: dir)
    }
}
