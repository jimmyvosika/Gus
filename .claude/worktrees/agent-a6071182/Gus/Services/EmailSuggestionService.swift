import Foundation
import SwiftData
import os

/// Generates AI-powered reply suggestions and learns writing style from sent emails.
@Observable
final class EmailSuggestionService: @unchecked Sendable {
    private(set) var isGenerating: Bool = false
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailSuggestionService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Generate 3 reply suggestions: brief, detailed, decline.
    static func buildSuggestionPrompt(originalEmail: EmailSuggestionInput, styleProfile: EmailWritingStyle.StyleProfile?) -> String {
        var prompt = """
        You are an email assistant. Generate exactly 3 reply options for the email below.
        Return a JSON array with 3 objects, each having "label" and "body" fields.

        The 3 replies should be:
        1. A brief, concise reply
        2. A detailed, thorough reply
        3. A polite decline or deferral

        """

        if let style = styleProfile {
            prompt += "\nMatch the user's writing style:"
            if !style.commonGreetings.isEmpty {
                prompt += "\n- Greetings: \(style.commonGreetings.joined(separator: ", "))"
            }
            if !style.commonSignOffs.isEmpty {
                prompt += "\n- Sign-offs: \(style.commonSignOffs.joined(separator: ", "))"
            }
            prompt += "\n- Tone: \(style.preferredTone)"
            prompt += "\n- Formality: \(style.formalityLevel)"
        }

        prompt += """

        Original email:
        From: \(originalEmail.fromAddress)
        Subject: \(originalEmail.subject)
        Body: \(originalEmail.bodySnippet)

        Return ONLY the JSON array, no other text.
        """

        return prompt
    }

    struct EmailSuggestionInput: Sendable {
        let fromAddress: String
        let subject: String
        let bodySnippet: String
    }

    struct ReplySuggestion: Codable {
        let label: String
        let body: String
    }

    /// Parse suggestion response JSON.
    static func parseSuggestions(_ response: String) -> [ReplySuggestion] {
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
              let suggestions = try? JSONDecoder().decode([ReplySuggestion].self, from: data) else {
            return []
        }
        return suggestions
    }

    // MARK: - Style Learning

    /// Build a prompt that analyzes sent emails to extract writing style patterns.
    static func buildStyleLearningPrompt(sentEmails: [StyleLearningEmail]) -> String {
        var prompt = """
        Analyze these sent emails and extract the writer's style patterns.
        Return a JSON object with these fields:
        - "commonGreetings": array of greeting patterns used (e.g., "Hi", "Hey", "Dear")
        - "commonSignOffs": array of sign-off patterns used (e.g., "Best", "Thanks", "Cheers")
        - "averageSentenceLength": approximate average words per sentence (integer)
        - "preferredTone": one of "formal", "casual", "friendly", "neutral"
        - "usesEmojis": boolean
        - "formalityLevel": one of "casual", "moderate", "formal"

        Sent emails:
        """

        for (i, email) in sentEmails.enumerated() {
            prompt += "\n\n[\(i + 1)]"
            prompt += "\nTo: \(email.toAddress)"
            prompt += "\nSubject: \(email.subject)"
            prompt += "\nBody: \(email.bodySnippet)"
        }

        prompt += "\n\nReturn ONLY the JSON object, no other text."
        return prompt
    }

    struct StyleLearningEmail: Sendable {
        let toAddress: String
        let subject: String
        let bodySnippet: String
    }

    /// Parse style learning response into a StyleProfile.
    static func parseStyleProfile(_ response: String) -> EmailWritingStyle.StyleProfile? {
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

        guard let data = cleaned.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(EmailWritingStyle.StyleProfile.self, from: data)
    }
}
