import Foundation
import os

/// Microsoft Graph API implementation of EmailProviderProtocol.
struct OutlookProvider: EmailProviderProtocol, Sendable {
    private static let baseURL = "https://graph.microsoft.com/v1.0/me"
    private static let logger = Logger(subsystem: "com.gus", category: "OutlookProvider")

    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult {
        var urlString = "\(Self.baseURL)/messages?$top=50&$orderby=receivedDateTime desc"
        urlString += "&$select=id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders,parentFolderId,hasAttachments"

        if let since = since {
            let iso = ISO8601DateFormatter().string(from: since)
            urlString += "&$filter=receivedDateTime ge \(iso)"
        }
        if let pageToken = pageToken {
            urlString = pageToken // Microsoft uses full URL as skip token
        }

        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let response = try JSONDecoder().decode(OutlookListResponse.self, from: data)

        let messages = response.value.map { $0.toDTO() }
        return EmailFetchResult(messages: messages, nextPageToken: response.nextLink)
    }

    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let msg = try JSONDecoder().decode(OutlookMessage.self, from: data)
        return msg.toDTO()
    }

    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        try await apiPatch(url: urlString, accessToken: accessToken, json: ["isRead": isRead])
    }

    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        let flagStatus = flagged ? "flagged" : "notFlagged"
        try await apiPatch(url: urlString, accessToken: accessToken, json: ["flag": ["flagStatus": flagStatus]])
    }

    var supportsDeltaSync: Bool { true }

    func archive(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/move"
        try await apiPost(url: urlString, accessToken: accessToken, json: ["destinationId": "archive"])
    }

    func delete(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/move"
        try await apiPost(url: urlString, accessToken: accessToken, json: ["destinationId": "deleteditems"])
    }

    func star(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        let flag: [String: Any] = ["flag": ["flagStatus": "flagged"]]
        try await apiPatch(url: urlString, accessToken: accessToken, json: flag)
    }

    func send(accessToken: String, data: EmailComposeData) async throws {
        let largeAttachments = data.attachments.filter { $0.fileSize > OutlookAttachmentUploader.simpleUploadLimit }

        if largeAttachments.isEmpty {
            // Simple send
            let urlString = "\(Self.baseURL)/sendMail"
            let message = buildOutlookMessage(data: data)
            let body: [String: Any] = ["message": message]
            try await apiPost(url: urlString, accessToken: accessToken, json: body)
        } else {
            // Draft-based send for large files
            let draftURL = "\(Self.baseURL)/messages"
            let message = buildOutlookMessage(data: data)
            let draftData = try await apiPostReturningData(url: draftURL, accessToken: accessToken, json: message)
            guard let draftJSON = try? JSONSerialization.jsonObject(with: draftData) as? [String: Any],
                  let draftID = draftJSON["id"] as? String else {
                throw EmailProviderError.invalidResponse
            }

            for attachment in largeAttachments {
                try await OutlookAttachmentUploader.uploadLargeAttachment(
                    accessToken: accessToken, draftMessageID: draftID, attachment: attachment
                )
            }

            let sendURL = "\(Self.baseURL)/messages/\(draftID)/send"
            try await apiPost(url: sendURL, accessToken: accessToken, json: [:] as [String: String])
        }
    }

    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {
        let hasAttachments = !data.attachments.isEmpty || !data.inlineImages.isEmpty
        if !hasAttachments {
            let urlString = "\(Self.baseURL)/messages/\(messageID)/reply"
            let body: [String: Any] = ["comment": data.bodyText]
            try await apiPost(url: urlString, accessToken: accessToken, json: body)
        } else {
            let urlString = "\(Self.baseURL)/messages/\(messageID)/createReply"
            let replyData = try await apiPostReturningData(url: urlString, accessToken: accessToken, json: [:] as [String: String])
            guard let replyJSON = try? JSONSerialization.jsonObject(with: replyData) as? [String: Any],
                  let draftID = replyJSON["id"] as? String else {
                throw EmailProviderError.invalidResponse
            }

            let updateURL = "\(Self.baseURL)/messages/\(draftID)"
            let updateBody = buildOutlookMessage(data: data)
            try await apiPatch(url: updateURL, accessToken: accessToken, json: updateBody)

            let largeAttachments = data.attachments.filter { $0.fileSize > OutlookAttachmentUploader.simpleUploadLimit }
            for attachment in largeAttachments {
                try await OutlookAttachmentUploader.uploadLargeAttachment(
                    accessToken: accessToken, draftMessageID: draftID, attachment: attachment
                )
            }

            let sendURL = "\(Self.baseURL)/messages/\(draftID)/send"
            try await apiPost(url: sendURL, accessToken: accessToken, json: [:] as [String: String])
        }
    }

    func getUserProfile(accessToken: String) async throws -> EmailUserProfile {
        let urlString = "\(Self.baseURL)"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let profile = try JSONDecoder().decode(OutlookProfile.self, from: data)
        return EmailUserProfile(
            emailAddress: profile.mail ?? profile.userPrincipalName ?? "",
            displayName: profile.displayName ?? ""
        )
    }

    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] {
        let url = "\(Self.baseURL)/messages/\(messageID)?$select=internetMessageHeaders"
        let data = try await apiRequest(url: url, accessToken: accessToken)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let headers = json["internetMessageHeaders"] as? [[String: String]] else {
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
        let urlString = "\(Self.baseURL)/mailFolders?$top=100&$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folders = json["value"] as? [[String: Any]] else {
            return []
        }

        var result: [EmailFolderDTO] = []
        for folder in folders {
            let dto = EmailFolderDTO(
                folderID: folder["id"] as? String ?? "",
                displayName: folder["displayName"] as? String ?? "",
                parentFolderID: folder["parentFolderId"] as? String ?? "",
                totalItemCount: folder["totalItemCount"] as? Int ?? 0,
                unreadItemCount: folder["unreadItemCount"] as? Int ?? 0
            )
            result.append(dto)

            // Fetch child folders
            do {
                let childURL = "\(Self.baseURL)/mailFolders/\(dto.folderID)/childFolders?$top=50&$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount"
                if let childData = try? await apiRequest(url: childURL, accessToken: accessToken),
                   let childJSON = try? JSONSerialization.jsonObject(with: childData) as? [String: Any],
                   let children = childJSON["value"] as? [[String: Any]] {
                    for child in children {
                        result.append(EmailFolderDTO(
                            folderID: child["id"] as? String ?? "",
                            displayName: child["displayName"] as? String ?? "",
                            parentFolderID: child["parentFolderId"] as? String ?? "",
                            totalItemCount: child["totalItemCount"] as? Int ?? 0,
                            unreadItemCount: child["unreadItemCount"] as? Int ?? 0
                        ))
                    }
                }
            }
        }
        return result
    }

    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/move"
        let data = try await apiPost(url: urlString, accessToken: accessToken, json: ["destinationId": destinationFolderID])
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let newID = json["id"] as? String {
            return newID
        }
        return messageID
    }

    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws {
        if moveToJunk {
            let _ = try await moveMessage(accessToken: accessToken, messageID: messageID, destinationFolderID: "junkemail")
        }
    }

    func permanentDelete(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        try await apiDelete(url: urlString, accessToken: accessToken)
    }

    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO {
        let urlString: String
        if let parentID = parentFolderID {
            urlString = "\(Self.baseURL)/mailFolders/\(parentID)/childFolders"
        } else {
            urlString = "\(Self.baseURL)/mailFolders"
        }
        let data = try await apiPost(url: urlString, accessToken: accessToken, json: ["displayName": displayName])
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return EmailFolderDTO(
                folderID: json["id"] as? String ?? "",
                displayName: json["displayName"] as? String ?? displayName,
                parentFolderID: json["parentFolderId"] as? String ?? parentFolderID ?? "",
                totalItemCount: 0,
                unreadItemCount: 0
            )
        }
        throw EmailProviderError.invalidResponse
    }

    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult {
        let urlString: String
        if let deltaLink = deltaLink, !deltaLink.isEmpty {
            // Subsequent sync — use stored delta token
            urlString = deltaLink
        } else {
            // Initial sync — full fetch with $select and $top
            urlString = "\(Self.baseURL)/mailFolders/\(folderID)/messages/delta?$top=200&$select=id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders,parentFolderId,hasAttachments"
        }

        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        let response = try JSONDecoder().decode(OutlookDeltaResponse.self, from: data)

        var messages: [EmailMessageDTO] = []
        var removedIDs: [String] = []

        for item in response.value {
            if item.isRemoved {
                removedIDs.append(item.id)
            } else {
                messages.append(item.toDTO())
            }
        }

        return DeltaSyncResult(
            messages: messages,
            removedIDs: removedIDs,
            deltaLink: response.deltaLink ?? "",
            nextPageLink: response.nextLink
        )
    }

    func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO] {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/attachments?$select=id,name,contentType,size,isInline"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = json["value"] as? [[String: Any]] else {
            return []
        }
        return values.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String else { return nil }
            return AttachmentDTO(
                id: id,
                filename: name,
                contentType: item["contentType"] as? String ?? "application/octet-stream",
                fileSize: item["size"] as? Int ?? 0,
                isInline: item["isInline"] as? Bool ?? false
            )
        }
    }

    func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/attachments/\(attachmentID)"
        let data = try await apiRequest(url: urlString, accessToken: accessToken)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contentBytes = json["contentBytes"] as? String,
              let decoded = Data(base64Encoded: contentBytes) else {
            throw EmailProviderError.invalidResponse
        }
        return decoded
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

    @discardableResult
    private func apiPatch(url: String, accessToken: String, json: Any) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "PATCH"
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

    @discardableResult
    private func apiDelete(url: String, accessToken: String) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "DELETE"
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

    private func buildOutlookMessage(data: EmailComposeData) -> [String: Any] {
        var msg: [String: Any] = [
            "subject": data.subject,
            "body": [
                "contentType": data.bodyHTML.isEmpty ? "text" : "html",
                "content": data.bodyHTML.isEmpty ? data.bodyText : data.bodyHTML,
            ],
            "toRecipients": data.toAddresses.map {
                ["emailAddress": ["address": $0]]
            },
        ]
        if !data.ccAddresses.isEmpty {
            msg["ccRecipients"] = data.ccAddresses.map {
                ["emailAddress": ["address": $0]]
            }
        }
        if !data.bccAddresses.isEmpty {
            msg["bccRecipients"] = data.bccAddresses.map {
                ["emailAddress": ["address": $0]]
            }
        }

        var attachmentArray: [[String: Any]] = []

        // Small attachments (≤3 MB) inline as base64
        let smallAttachments = data.attachments.filter { $0.fileSize <= OutlookAttachmentUploader.simpleUploadLimit }
        for attachment in smallAttachments {
            if let fileData = try? Data(contentsOf: attachment.fileURL) {
                attachmentArray.append([
                    "@odata.type": "#microsoft.graph.fileAttachment",
                    "name": attachment.filename,
                    "contentType": attachment.contentType,
                    "contentBytes": fileData.base64EncodedString(),
                ])
            }
        }

        // Inline images
        for image in data.inlineImages {
            if let imageData = try? Data(contentsOf: image.fileURL) {
                attachmentArray.append([
                    "@odata.type": "#microsoft.graph.fileAttachment",
                    "name": image.filename,
                    "contentType": image.contentType,
                    "contentBytes": imageData.base64EncodedString(),
                    "isInline": true,
                    "contentId": image.contentID,
                ])
            }
        }

        if !attachmentArray.isEmpty {
            msg["attachments"] = attachmentArray
        }

        return msg
    }

    @discardableResult
    private func apiPostReturningData(url: String, accessToken: String, json: Any) async throws -> Data {
        guard let url = URL(string: url) else { throw EmailProviderError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw EmailProviderError.invalidResponse }
        if http.statusCode == 401 { throw EmailProviderError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw EmailProviderError.apiError(http.statusCode, body)
        }
        return data
    }
}

// MARK: - Outlook API Response Models

private struct OutlookListResponse: Codable {
    let value: [OutlookMessage]
    let nextLink: String?

    enum CodingKeys: String, CodingKey {
        case value
        case nextLink = "@odata.nextLink"
    }
}

private struct OutlookProfile: Codable {
    let displayName: String?
    let mail: String?
    let userPrincipalName: String?
}

private struct OutlookMessage: Codable {
    let id: String
    let conversationId: String?
    let from: OutlookRecipient?
    let toRecipients: [OutlookRecipient]?
    let ccRecipients: [OutlookRecipient]?
    let subject: String?
    let bodyPreview: String?
    let body: OutlookBody?
    let isRead: Bool?
    let flag: OutlookFlag?
    let receivedDateTime: String?
    let internetMessageHeaders: [OutlookHeader]?
    let parentFolderId: String?
    let hasAttachments: Bool?

    func toDTO() -> EmailMessageDTO {
        let fromAddr = from?.emailAddress?.address ?? ""
        let fromName = from?.emailAddress?.name ?? ""
        let toList = toRecipients?.compactMap { $0.emailAddress?.address } ?? []
        let ccList = ccRecipients?.compactMap { $0.emailAddress?.address } ?? []

        var receivedAt = Date()
        if var dateStr = receivedDateTime {
            // Microsoft Graph returns 7-digit fractional seconds (e.g., ".0000000")
            // which ISO8601DateFormatter can't handle (max 3 digits). Strip them.
            if let dotRange = dateStr.range(of: #"\.\d+"#, options: .regularExpression) {
                dateStr.removeSubrange(dotRange)
            }
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime]
            if let parsed = isoFormatter.date(from: dateStr) {
                receivedAt = parsed
            } else {
                // Fallback: dates without timezone info (e.g. "2025-03-19T14:30:00")
                let fallback = DateFormatter()
                fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                fallback.timeZone = TimeZone(identifier: "UTC")
                if let parsed = fallback.date(from: dateStr) {
                    receivedAt = parsed
                } else {
                    // Date parsing failed — receivedAt defaults to Date()
                    print("[OutlookProvider] WARNING: Failed to parse receivedDateTime: \(dateStr)")
                }
            }
        }

        let listUnsubscribe = internetMessageHeaders?.first(where: { $0.name?.lowercased() == "list-unsubscribe" })?.value ?? ""

        var dto = EmailMessageDTO(
            id: id,
            threadID: conversationId ?? "",
            fromAddress: fromAddr,
            fromName: fromName,
            toAddresses: toList,
            ccAddresses: ccList,
            subject: subject ?? "",
            bodyText: bodyPreview ?? "",
            bodyHTML: body?.content ?? "",
            snippet: bodyPreview ?? "",
            isRead: isRead ?? false,
            isStarred: flag?.flagStatus == "flagged",
            receivedAt: receivedAt,
            hasUnsubscribeLink: !listUnsubscribe.isEmpty,
            unsubscribeURL: listUnsubscribe.isEmpty ? nil : listUnsubscribe,
            parentFolderID: parentFolderId ?? ""
        )
        dto.hasAttachments = hasAttachments ?? false
        return dto
    }
}

private struct OutlookRecipient: Codable {
    let emailAddress: OutlookEmailAddress?
}

private struct OutlookEmailAddress: Codable {
    let name: String?
    let address: String?
}

private struct OutlookBody: Codable {
    let contentType: String?
    let content: String?
}

private struct OutlookFlag: Codable {
    let flagStatus: String?
}

private struct OutlookHeader: Codable {
    let name: String?
    let value: String?
}

// MARK: - Delta Sync

private struct OutlookDeltaResponse: Codable {
    let value: [OutlookDeltaItem]
    let nextLink: String?
    let deltaLink: String?

    enum CodingKeys: String, CodingKey {
        case value
        case nextLink = "@odata.nextLink"
        case deltaLink = "@odata.deltaLink"
    }
}

private struct OutlookDeltaItem: Codable {
    // Standard message fields (present for new/modified messages)
    let id: String
    let conversationId: String?
    let from: OutlookRecipient?
    let toRecipients: [OutlookRecipient]?
    let ccRecipients: [OutlookRecipient]?
    let subject: String?
    let bodyPreview: String?
    let body: OutlookBody?
    let isRead: Bool?
    let flag: OutlookFlag?
    let receivedDateTime: String?
    let internetMessageHeaders: [OutlookHeader]?
    let parentFolderId: String?
    let hasAttachments: Bool?

    // Removal marker (present when message was removed from folder)
    let removed: OutlookRemovedMarker?

    var isRemoved: Bool { removed != nil }

    enum CodingKeys: String, CodingKey {
        case id, conversationId, from, toRecipients, ccRecipients
        case subject, bodyPreview, body, isRead, flag
        case receivedDateTime, internetMessageHeaders, parentFolderId, hasAttachments
        case removed = "@removed"
    }

    /// Convert to DTO (only valid for non-removed items)
    func toDTO() -> EmailMessageDTO {
        let fromAddr = from?.emailAddress?.address ?? ""
        let fromName = from?.emailAddress?.name ?? ""
        let toList = toRecipients?.compactMap { $0.emailAddress?.address } ?? []
        let ccList = ccRecipients?.compactMap { $0.emailAddress?.address } ?? []

        var receivedAt = Date()
        if var dateStr = receivedDateTime {
            // Microsoft Graph returns 7-digit fractional seconds (e.g., ".0000000")
            // which ISO8601DateFormatter can't handle (max 3 digits). Strip them.
            if let dotRange = dateStr.range(of: #"\.\d+"#, options: .regularExpression) {
                dateStr.removeSubrange(dotRange)
            }
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime]
            if let parsed = isoFormatter.date(from: dateStr) {
                receivedAt = parsed
            } else {
                // Fallback: dates without timezone info (e.g. "2025-03-19T14:30:00")
                let fallback = DateFormatter()
                fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                fallback.timeZone = TimeZone(identifier: "UTC")
                if let parsed = fallback.date(from: dateStr) {
                    receivedAt = parsed
                } else {
                    // Date parsing failed — receivedAt defaults to Date()
                    print("[OutlookProvider] WARNING: Failed to parse receivedDateTime: \(dateStr)")
                }
            }
        }

        let listUnsubscribe = internetMessageHeaders?.first(where: { $0.name?.lowercased() == "list-unsubscribe" })?.value ?? ""

        var dto = EmailMessageDTO(
            id: id,
            threadID: conversationId ?? "",
            fromAddress: fromAddr,
            fromName: fromName,
            toAddresses: toList,
            ccAddresses: ccList,
            subject: subject ?? "",
            bodyText: bodyPreview ?? "",
            bodyHTML: body?.content ?? "",
            snippet: bodyPreview ?? "",
            isRead: isRead ?? false,
            isStarred: flag?.flagStatus == "flagged",
            receivedAt: receivedAt,
            hasUnsubscribeLink: !listUnsubscribe.isEmpty,
            unsubscribeURL: listUnsubscribe.isEmpty ? nil : listUnsubscribe,
            parentFolderID: parentFolderId ?? ""
        )
        dto.hasAttachments = hasAttachments ?? false
        return dto
    }
}

private struct OutlookRemovedMarker: Codable {
    let reason: String?
}
