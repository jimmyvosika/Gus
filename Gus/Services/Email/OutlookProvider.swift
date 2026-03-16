import Foundation
import os

/// Microsoft Graph API implementation of EmailProviderProtocol.
struct OutlookProvider: EmailProviderProtocol, Sendable {
    private static let baseURL = "https://graph.microsoft.com/v1.0/me"
    private static let logger = Logger(subsystem: "com.gus", category: "OutlookProvider")

    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult {
        var urlString = "\(Self.baseURL)/messages?$top=50&$orderby=receivedDateTime desc"
        urlString += "&$select=id,conversationId,from,toRecipients,ccRecipients,subject,bodyPreview,body,isRead,flag,receivedDateTime,internetMessageHeaders"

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

    func markAsRead(accessToken: String, messageID: String) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)"
        try await apiPatch(url: urlString, accessToken: accessToken, json: ["isRead": true])
    }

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
        let urlString = "\(Self.baseURL)/sendMail"
        let message = buildOutlookMessage(data: data)
        let body: [String: Any] = ["message": message]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
    }

    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws {
        let urlString = "\(Self.baseURL)/messages/\(messageID)/reply"
        let body: [String: Any] = [
            "comment": data.bodyText
        ]
        try await apiPost(url: urlString, accessToken: accessToken, json: body)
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
        return msg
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

    func toDTO() -> EmailMessageDTO {
        let fromAddr = from?.emailAddress?.address ?? ""
        let fromName = from?.emailAddress?.name ?? ""
        let toList = toRecipients?.compactMap { $0.emailAddress?.address } ?? []
        let ccList = ccRecipients?.compactMap { $0.emailAddress?.address } ?? []

        var receivedAt = Date()
        if let dateStr = receivedDateTime {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            receivedAt = formatter.date(from: dateStr) ?? Date()
        }

        let listUnsubscribe = internetMessageHeaders?.first(where: { $0.name?.lowercased() == "list-unsubscribe" })?.value ?? ""

        return EmailMessageDTO(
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
            unsubscribeURL: listUnsubscribe.isEmpty ? nil : listUnsubscribe
        )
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
