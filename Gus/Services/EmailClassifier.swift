import Foundation
import SwiftData
import os

/// AI-powered email classification using LLM structured prompts.
/// Follows the LLMExtractionService pattern: structured JSON prompt → LLM → parse response.
@Observable
final class EmailClassifier: @unchecked Sendable {
    private(set) var isClassifying: Bool = false
    private(set) var lastError: String? = nil

    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailClassifier")

    /// Max emails per batch classification call
    static let batchSize = 10

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Classify unclassified emails in batches.
    @MainActor
    func classifyUnclassified(provider: LLMProvider, apiKey: String?) async {
        guard !isClassifying else { return }
        isClassifying = true
        defer { isClassifying = false }

        let unclassified = fetchUnclassified(limit: Self.batchSize)
        guard !unclassified.isEmpty else { return }

        let prompt = buildClassificationPrompt(emails: unclassified)

        do {
            let response = try await callLLM(prompt: prompt, provider: provider, apiKey: apiKey)
            let classifications = Self.parseClassificationResponse(response)

            for (index, email) in unclassified.enumerated() {
                if index < classifications.count {
                    let c = classifications[index]
                    email.emailType = c.emailType
                    email.tone = c.tone
                    email.urgency = c.urgency
                    email.isSpam = c.isSpam
                    email.isOrderConfirmation = c.isOrderConfirmation
                    if c.hasUnsubscribeLink {
                        email.hasUnsubscribeLink = true
                    }
                }
                email.classifiedAt = Date()
            }
            try? modelContext.save()
            logger.info("Classified \(unclassified.count) emails")
            lastError = nil
        } catch {
            logger.error("Classification failed: \(error)")
            lastError = error.localizedDescription
        }
    }

    // MARK: - Prompt Construction

    static func buildClassificationPrompt(emails: [EmailSummary]) -> String {
        var prompt = """
        Classify each email below. Return a JSON array with one object per email, in order.
        Each object must have these fields:
        - "emailType": one of "personal", "business", "newsletter", "marketing", "notification", "order", "social", "spam"
        - "tone": one of "formal", "casual", "urgent", "friendly", "neutral"
        - "urgency": one of "high", "medium", "low", "none"
        - "isSpam": boolean
        - "isOrderConfirmation": boolean
        - "hasUnsubscribeLink": boolean

        Return ONLY the JSON array, no other text.

        Emails:
        """

        for (i, email) in emails.enumerated() {
            prompt += "\n\n[\(i + 1)]"
            prompt += "\nFrom: \(email.fromAddress)"
            prompt += "\nSubject: \(email.subject)"
            prompt += "\nSnippet: \(email.snippet)"
        }

        return prompt
    }

    /// Lightweight struct for prompt building (avoids passing SwiftData models to static methods)
    struct EmailSummary: Sendable {
        let fromAddress: String
        let subject: String
        let snippet: String
    }

    struct Classification {
        var emailType: EmailType?
        var tone: EmailTone?
        var urgency: EmailUrgency?
        var isSpam: Bool = false
        var isOrderConfirmation: Bool = false
        var hasUnsubscribeLink: Bool = false
    }

    // MARK: - Response Parsing

    static func parseClassificationResponse(_ response: String) -> [Classification] {
        // Strip markdown code fences if present
        var cleaned = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```json") {
            cleaned = String(cleaned.dropFirst(7))
        } else if cleaned.hasPrefix("```") {
            cleaned = String(cleaned.dropFirst(3))
        }
        if cleaned.hasSuffix("```") {
            cleaned = String(cleaned.dropLast(3))
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8),
              let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return jsonArray.map { dict in
            var c = Classification()
            if let typeStr = dict["emailType"] as? String {
                c.emailType = EmailType(rawValue: typeStr)
            }
            if let toneStr = dict["tone"] as? String {
                c.tone = EmailTone(rawValue: toneStr)
            }
            if let urgencyStr = dict["urgency"] as? String {
                c.urgency = EmailUrgency(rawValue: urgencyStr)
            }
            c.isSpam = dict["isSpam"] as? Bool ?? false
            c.isOrderConfirmation = dict["isOrderConfirmation"] as? Bool ?? false
            c.hasUnsubscribeLink = dict["hasUnsubscribeLink"] as? Bool ?? false
            return c
        }
    }

    // MARK: - Private

    private func buildClassificationPrompt(emails: [EmailMessage]) -> String {
        let summaries = emails.map {
            EmailSummary(fromAddress: $0.fromAddress, subject: $0.subject, snippet: $0.snippet)
        }
        return Self.buildClassificationPrompt(emails: summaries)
    }

    private func fetchUnclassified(limit: Int) -> [EmailMessage] {
        var descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.classifiedAt == nil &&
                ($0.threatCategoryRaw == "" || $0.threatCategoryRaw == "safe" || $0.threatCategoryRaw == "bulk")
            },
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func callLLM(prompt: String, provider: LLMProvider, apiKey: String?) async throws -> String {
        guard let apiKey = apiKey, !apiKey.isEmpty else {
            throw ClassificationError.noAPIKey
        }

        let (url, headers, body) = buildAPIRequest(prompt: prompt, provider: provider, apiKey: apiKey)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw ClassificationError.apiError(body)
        }

        return extractContent(from: data, provider: provider)
    }

    private func buildAPIRequest(prompt: String, provider: LLMProvider, apiKey: String) -> (URL, [(String, String)], Data) {
        switch provider {
        case .gemini:
            let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(provider.defaultModel):generateContent?key=\(apiKey)")!
            let body: [String: Any] = [
                "contents": [["parts": [["text": prompt]]]]
            ]
            return (url, [("Content-Type", "application/json")], try! JSONSerialization.data(withJSONObject: body))

        case .openai:
            let url = URL(string: "https://api.openai.com/v1/chat/completions")!
            let body: [String: Any] = [
                "model": provider.defaultModel,
                "messages": [["role": "user", "content": prompt]],
                "temperature": 0.1,
            ]
            return (url, [
                ("Content-Type", "application/json"),
                ("Authorization", "Bearer \(apiKey)"),
            ], try! JSONSerialization.data(withJSONObject: body))

        case .claude:
            let url = URL(string: "https://api.anthropic.com/v1/messages")!
            let body: [String: Any] = [
                "model": provider.defaultModel,
                "max_tokens": 2048,
                "messages": [["role": "user", "content": prompt]],
            ]
            return (url, [
                ("Content-Type", "application/json"),
                ("x-api-key", apiKey),
                ("anthropic-version", "2023-06-01"),
            ], try! JSONSerialization.data(withJSONObject: body))

        default:
            // Fallback to OpenAI-compatible format
            let url = URL(string: "https://api.openai.com/v1/chat/completions")!
            let body: [String: Any] = [
                "model": provider.defaultModel,
                "messages": [["role": "user", "content": prompt]],
                "temperature": 0.1,
            ]
            return (url, [
                ("Content-Type", "application/json"),
                ("Authorization", "Bearer \(apiKey)"),
            ], try! JSONSerialization.data(withJSONObject: body))
        }
    }

    private func extractContent(from data: Data, provider: LLMProvider) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }

        switch provider {
        case .gemini:
            if let candidates = json["candidates"] as? [[String: Any]],
               let content = candidates.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]],
               let text = parts.first?["text"] as? String {
                return text
            }
        case .claude:
            if let content = json["content"] as? [[String: Any]],
               let text = content.first?["text"] as? String {
                return text
            }
        default:
            if let choices = json["choices"] as? [[String: Any]],
               let message = choices.first?["message"] as? [String: Any],
               let content = message["content"] as? String {
                return content
            }
        }
        return ""
    }
}

enum ClassificationError: Error, LocalizedError {
    case noAPIKey
    case apiError(String)

    var errorDescription: String? {
        switch self {
        case .noAPIKey: "No API key configured for classification"
        case .apiError(let msg): "Classification API error: \(msg)"
        }
    }
}
