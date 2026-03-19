import Foundation
import os

/// Gmail REST API implementation of EmailProviderProtocol.
struct GmailProvider: EmailProviderProtocol, Sendable {
    private static let baseURL = "https://gmail.googleapis.com/gmail/v1/users/me"
    private static let logger = Logger(subsystem: "com.gus", category: "GmailProvider")

    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult {
        var urlString = "\(Self.baseURL)/messages?maxResults=50"
        var query = ""
        if let since = since {
            let epoch = Int(since.timeIntervalSince1970)
            query = "after:\(epoch)"
        }
        if !query.isEmpty {
            urlString += "&q=\(query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query)"
        }
        if let pageToken = pageToken {
            urlString += "&pageToken=\(pageToken)"
        }

        let listData = try await apiRequest(url: urlString, accessToken: accessToken)
        let listResponse = try JSONDecoder().decode(GmailListResponse.self, from: listData)

        var messages: [EmailMessageDTO] = []
        for msgRef in listResponse.messages ?? [] {
            do {
                let detail = try await fetchMessageDetail(accessToken: accessToken, messageID: msgRef.id)
                messages.append(detail)
            } catch {
                Self.logger.warning("Failed to fetch message \(msgRef.id): \(error)")
            }
        }

        return EmailFetchResult(messages: messages, nextPageToken: listResponse.nextPageToken)
    }

    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO {
        let urlString = "\(Self.baseURL)/messages/\(messageID)?format=full"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let msg = try JSONDecoder().decode(GmailMessage.self, from: data)
        return msg.toDTO()
    }

    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {
        // Gmail: POST /messages/{id}/modify with addLabelIds/removeLabelIds. Deferred.
        throw EmailProviderError.apiError(501, "Gmail read state sync not yet supported")
    }

    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {
        throw EmailProviderError.apiError(501, "Gmail flag sync not yet supported")
    }

    func archive(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/modify"
        let body = ["removeLabelIds": ["INBOX"]]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    }

    func delete(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/trash"
        try await apiPost(url: urlString, accessToken: accessToken, json: [:] as [String: String])
    }

    func star(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/modify"
        let body = ["addLabelIds": ["STARRED"]]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    }

    func send(accessToken: String, data: EmailComposeData) async throws {
        let raw = buildRawMessage(data: data)
        let urlString = "\(Self.baseURL)/messages/send"
        let body = ["raw": raw]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    }

    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {
        let raw = buildRawMessage(data: data)
        let urlString = "\(Self.baseURL)/messages/send"
        let body: [String: Any] = ["raw": raw, "threadId": messageID]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    }

    func getUserProfile(accessToken: String) async throws -> EmailUserProfile {
        let urlString = "\(Self.baseURL)/profile"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let profile = try JSONDecoder().decode(GmailProfile.self, from: data)
        return EmailUserProfile(emailAddress: profile.emailAddress, displayName: profile.emailAddress)
    }

    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] {
        let metadataHeaders = "Authentication-Results,Received-SPF,Return-Path,Received,Reply-To"
        let url = "\(Self.baseURL)/messages/\(messageID)?format=metadata&metadataHeaders=\(metadataHeaders)"
        let data = try await apiRequest(url: url, accessToken: accessToken)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let headers = payload["headers"] as? [[String: String]] else {
            return [:]
        }

        var result: [String: String] = [:]
        for header in headers {
            if let name = header["name"], let value = header["value"] {
                result[name] = value
            }
        }
        return result
    }

    func listFolders(accessToken: String) async throws -> [EmailFolderDTO] {
        return []
    }

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        throw EmailProviderError.apiError(501, "Gmail folder operations not yet supported")
    }

    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {
        throw EmailProviderError.apiError(501, "Gmail junk reporting not yet supported")
    }

    func permanentDelete(accessToken: String, messageID: String) async throws {
        throw EmailProviderError.apiError(501, "Gmail permanent delete not yet supported")
    }

    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
        throw EmailProviderError.apiError(501, "Gmail folder creation not yet supported")
    }

    func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO] {
        let urlString = "\(Self.baseURL)/messages/\(messageID)?format=full"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let message = try JSONDecoder().decode(GmailMessage.self, from: data)
        var attachments: [AttachmentDTO] = []
        collectAttachments(from: message.payload, into: &attachments)
        return attachments
    }

    func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/attachments/\(attachmentID)"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base64Data = json["data"] as? String else {
            throw EmailProviderError.invalidResponse
        }
        var base64 = base64Data
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        guard let decoded = Data(base64Encoded: base64) else {
            throw EmailProviderError.invalidResponse
        }
        return decoded
    }

    private func collectAttachments(from payload: GmailPayload?, into results: inout [AttachmentDTO]) {
        guard let payload = payload else { return }
        if let filename = payload.filename, !filename.isEmpty,
           let attachmentId = payload.body?.attachmentId, !attachmentId.isEmpty {
            results.append(AttachmentDTO(
                id: attachmentId,
                filename: filename,
                contentType: payload.mimeType ?? "application/octet-stream",
                fileSize: payload.body?.size ?? 0,
                isInline: false
            ))
        }
        for part in payload.parts ?? [] {
            collectAttachments(from: part, into: &results)
        }
    }

    // MARK: - Private

    private func apiRequest(url: String, accessToken: String) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw EmailProviderError.invalidResponse
        }
        if http.statusCode == 401 {
            throw EmailProviderError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw EmailProviderError.apiError(http.statusCode, body)
        }
        return data
    }

    @discardableResult
    private func apiPost(url: String, accessToken: String, json: Any) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw EmailProviderError.invalidResponse
        }
        if http.statusCode == 401 {
            throw EmailProviderError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw EmailProviderError.apiError(http.statusCode, body)
        }
        return data
    }

    private func buildRawMessage(data: EmailComposeData) -> String {
        var lines = [String]()
        lines.append("To: \(data.toAddresses.joined(separator: ", "))")
        if !data.ccAddresses.isEmpty {
            lines.append("Cc: \(data.ccAddresses.joined(separator: ", "))")
        }
        if !data.bccAddresses.isEmpty {
            lines.append("Bcc: \(data.bccAddresses.joined(separator: ", "))")
        }
        lines.append("Subject: \(data.subject)")
        lines.append("Content-Type: text/plain; charset=utf-8")
        lines.append("")
        lines.append(data.bodyText)
        let raw = lines.joined(separator: "\r\n")
        return Data(raw.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Gmail API Response Models

private struct GmailListResponse: Codable {
    let messages: [GmailMessageRef]?
    let nextPageToken: String?
}

private struct GmailMessageRef: Codable {
    let id: String
    let threadId: String?
}

private struct GmailProfile: Codable {
    let emailAddress: String
}

private struct GmailMessage: Codable {
    let id: String
    let threadId: String?
    let labelIds: [String]?
    let payload: GmailPayload?
    let snippet: String?
    let internalDate: String?

    func toDTO() -> EmailMessageDTO {
        let headers = payload?.headers ?? []
        let from = header("From", in: headers)
        let to = header("To", in: headers)
        let cc = header("Cc", in: headers)
        let subject = header("Subject", in: headers)
        let listUnsubscribe = header("List-Unsubscribe", in: headers)

        let (name, address) = parseEmailAddress(from)
        let toList = to.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ccList = cc.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        let bodyText = extractBody(payload: payload, mimeType: "text/plain")
        let bodyHTML = extractBody(payload: payload, mimeType: "text/html")

        let isRead = !(labelIds?.contains("UNREAD") ?? true)
        let isStarred = labelIds?.contains("STARRED") ?? false

        var receivedAt = Date()
        if let dateStr = internalDate, let ms = Double(dateStr) {
            receivedAt = Date(timeIntervalSince1970: ms / 1000)
        }

        let hasAttachments = hasAttachmentParts(payload: payload)

        var dto = EmailMessageDTO(
            id: id,
            threadID: threadId ?? "",
            fromAddress: address,
            fromName: name,
            toAddresses: toList,
            ccAddresses: ccList,
            subject: subject,
            bodyText: bodyText,
            bodyHTML: bodyHTML,
            snippet: snippet ?? "",
            isRead: isRead,
            isStarred: isStarred,
            receivedAt: receivedAt,
            hasUnsubscribeLink: !listUnsubscribe.isEmpty,
            unsubscribeURL: listUnsubscribe.isEmpty ? nil : listUnsubscribe,
            parentFolderID: ""
        )
        dto.hasAttachments = hasAttachments
        return dto
    }

    private func hasAttachmentParts(payload: GmailPayload?) -> Bool {
        guard let payload = payload else { return false }
        if let attachmentId = payload.body?.attachmentId, !attachmentId.isEmpty { return true }
        for part in payload.parts ?? [] {
            if let filename = part.filename, !filename.isEmpty { return true }
            if hasAttachmentParts(payload: part) { return true }
        }
        return false
    }

    private func header(_ name: String, in headers: [GmailHeader]) -> String {
        headers.first(where: { $0.name.lowercased() == name.lowercased() })?.value ?? ""
    }

    private func parseEmailAddress(_ raw: String) -> (name: String, address: String) {
        if let angleStart = raw.firstIndex(of: "<"),
           let angleEnd = raw.firstIndex(of: ">") {
            let name = String(raw[raw.startIndex..<angleStart]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let address = String(raw[raw.index(after: angleStart)..<angleEnd])
            return (name, address)
        }
        return ("", raw.trimmingCharacters(in: .whitespaces))
    }

    private func extractBody(payload: GmailPayload?, mimeType: String) -> String {
        guard let payload = payload else { return "" }
        if payload.mimeType == mimeType, let body = payload.body?.data {
            return decodeBase64URL(body)
        }
        for part in payload.parts ?? [] {
            if part.mimeType == mimeType, let body = part.body?.data {
                return decodeBase64URL(body)
            }
            // Recurse into nested parts
            if let nested = part.parts {
                for sub in nested {
                    if sub.mimeType == mimeType, let body = sub.body?.data {
                        return decodeBase64URL(body)
                    }
                }
            }
        }
        return ""
    }

    private func decodeBase64URL(_ encoded: String) -> String {
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

private struct GmailPayload: Codable {
    let mimeType: String?
    let headers: [GmailHeader]?
    let body: GmailBody?
    let parts: [GmailPayload]?
    let filename: String?
}

private struct GmailHeader: Codable {
    let name: String
    let value: String
}

private struct GmailBody: Codable {
    let data: String?
    let size: Int?
    let attachmentId: String?
}

// MARK: - Error

enum EmailProviderError: Error, LocalizedError {
    case unauthorized
    case invalidResponse
    case apiError(Int, String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Authentication expired. Please re-authenticate."
        case .invalidResponse: "Invalid response from email provider"
        case .apiError(let code, let body): "API error (\(code)): \(body)"
        }
    }
}
