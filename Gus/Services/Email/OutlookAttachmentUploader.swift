// Gus/Services/Email/OutlookAttachmentUploader.swift
import Foundation
import os

struct OutlookAttachmentUploader: Sendable {
    private static let logger = Logger(subsystem: "com.gus", category: "OutlookAttachmentUploader")
    static let chunkSize = 4 * 1024 * 1024 // 4 MB
    static let simpleUploadLimit = 3 * 1024 * 1024 // 3 MB
    private static let maxRetries = 3

    static func uploadLargeAttachment(
        accessToken: String,
        draftMessageID: String,
        attachment: ComposeAttachment,
        onProgress: @Sendable (Double) -> Void = { _ in }
    ) async throws {
        let fileData = try Data(contentsOf: attachment.fileURL)
        let fileSize = fileData.count

        let sessionURL = try await createUploadSession(
            accessToken: accessToken, draftMessageID: draftMessageID,
            filename: attachment.filename, contentType: attachment.contentType, fileSize: fileSize
        )

        let ranges = chunkRanges(fileSize: fileSize, chunkSize: chunkSize)
        for (index, range) in ranges.enumerated() {
            let chunkData = fileData[range.lowerBound...range.upperBound]
            try await uploadChunk(sessionURL: sessionURL, chunkData: Data(chunkData), range: range, totalSize: fileSize)
            onProgress(Double(index + 1) / Double(ranges.count))
        }
        logger.info("Large attachment upload complete: \(attachment.filename)")
    }

    static func cancelSession(sessionURL: String) async {
        guard let url = URL(string: sessionURL) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        _ = try? await URLSession.shared.data(for: request)
    }

    // Exposed for testing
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

    // MARK: - Private API

    private static func createUploadSession(accessToken: String, draftMessageID: String, filename: String, contentType: String, fileSize: Int) async throws -> String {
        let urlString = "https://graph.microsoft.com/v1.0/me/messages/\(draftMessageID)/attachments/createUploadSession"
        guard let url = URL(string: urlString) else { throw EmailProviderError.invalidResponse }

        let body: [String: Any] = [
            "AttachmentItem": [
                "@odata.type": "#microsoft.graph.fileAttachment",
                "name": filename, "contentType": contentType, "size": fileSize
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw EmailProviderError.apiError((response as? HTTPURLResponse)?.statusCode ?? 500, String(data: data, encoding: .utf8) ?? "")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uploadURL = json["uploadUrl"] as? String else {
            throw EmailProviderError.invalidResponse
        }
        return uploadURL
    }

    private static func uploadChunk(sessionURL: String, chunkData: Data, range: ClosedRange<Int>, totalSize: Int) async throws {
        guard let url = URL(string: sessionURL) else { throw EmailProviderError.invalidResponse }

        var lastError: Error?
        for attempt in 0..<maxRetries {
            do {
                var request = URLRequest(url: url)
                request.httpMethod = "PUT"
                request.setValue(contentRangeHeader(range: range, totalSize: totalSize), forHTTPHeaderField: "Content-Range")
                request.setValue("\(chunkData.count)", forHTTPHeaderField: "Content-Length")
                request.httpBody = chunkData

                let (_, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw EmailProviderError.apiError((response as? HTTPURLResponse)?.statusCode ?? 500, "Chunk upload failed")
                }
                return
            } catch {
                lastError = error
                let delay = pow(2.0, Double(attempt))
                logger.warning("Chunk upload attempt \(attempt + 1) failed, retrying in \(delay)s")
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
        throw lastError ?? EmailProviderError.apiError(500, "Upload failed after \(maxRetries) retries")
    }
}
