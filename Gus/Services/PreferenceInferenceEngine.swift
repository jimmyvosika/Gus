import Foundation
import SwiftData
import os

/// Analyzes Q&A answers to infer user preferences that carry across tasks.
///
/// After each task's intake Q&A completes, this engine looks for patterns like
/// "I don't care" answers and repeated same-category answers to build a preference
/// profile. High-confidence preferences auto-fill future questions.
final class PreferenceInferenceEngine: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "PreferenceInference")

    /// Phrases that indicate the user doesn't care about a topic
    private static let dontCarePatterns = [
        "don't care", "dont care", "doesn't matter", "doesnt matter",
        "whatever", "i don't care", "up to you", "your call",
        "any", "default", "no preference"
    ]

    /// Maps question keywords to preference categories
    private static let categoryKeywords: [String: String] = [
        "filename": "file_naming",
        "file name": "file_naming",
        "naming": "file_naming",
        "format": "file_format",
        "file type": "file_format",
        "extension": "file_format",
        "location": "output_location",
        "folder": "output_location",
        "directory": "output_location",
        "style": "communication_style",
        "tone": "communication_style"
    ]

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Analyze answered intake questions and update preference store.
    func analyzeAnswers(_ questions: [IntakeQuestion], projectID: UUID?) {
        for question in questions where question.isAnswered {
            let answer = question.resolvedAnswer.lowercased()
            let qText = question.question.lowercased()

            // Detect "don't care" answers
            let isDontCare = Self.dontCarePatterns.contains { answer.contains($0) }

            // Determine category from question text
            let category = Self.categoryKeywords.first { qText.contains($0.key) }?.value ?? "general"

            if isDontCare {
                upsertPreference(
                    category: category,
                    key: "cares_about_\(category)",
                    value: "false",
                    source: "Answer '\(question.resolvedAnswer)' to '\(question.question)'",
                    projectID: projectID
                )
            } else if !answer.isEmpty {
                // Store the actual answer as a preference
                upsertPreference(
                    category: category,
                    key: "preferred_\(category)",
                    value: question.resolvedAnswer,
                    source: "Direct answer to '\(question.question)'",
                    projectID: projectID
                )
            }
        }
    }

    /// Get high-confidence preferences formatted for LLM prompts.
    func getPreferencesForPrompt(projectID: UUID?) -> String {
        // Note: #Predicate cannot capture local variables — must use inline literal
        let desc = FetchDescriptor<UserPreference>(
            predicate: #Predicate { $0.confidence >= 0.6 }
        )
        let allPrefs = (try? modelContext.fetch(desc)) ?? []

        // Filter: global preferences + project-specific ones
        let relevant = allPrefs.filter { pref in
            pref.projectID == nil || pref.projectID == projectID
        }

        if relevant.isEmpty { return "" }

        var lines = ["USER PREFERENCES (learned from previous tasks):"]
        for pref in relevant {
            let scope = pref.projectID != nil ? " [project-specific]" : ""
            lines.append("- \(pref.category): \(pref.key) = \(pref.value) (confidence: \(String(format: "%.0f%%", pref.confidence * 100))\(scope))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private func upsertPreference(category: String, key: String, value: String, source: String, projectID: UUID?) {
        // Check if preference already exists
        // Note: #Predicate cannot capture local variables — bind to let constants first
        let catMatch = category
        let keyMatch = key
        let desc = FetchDescriptor<UserPreference>(
            predicate: #Predicate { $0.category == catMatch && $0.key == keyMatch }
        )
        let existing = (try? modelContext.fetch(desc)) ?? []

        // Filter for matching projectID
        if let match = existing.first(where: { $0.projectID == projectID }) {
            // Bump confidence
            match.confidence = min(match.confidence + 0.2, 1.0)
            match.lastObservedAt = Date()
            match.source = source
            if match.value != value { match.value = value }
        } else {
            // Create new preference
            let pref = UserPreference(
                category: category,
                key: key,
                value: value,
                confidence: 0.5,
                source: source,
                projectID: projectID
            )
            modelContext.insert(pref)
        }
        try? modelContext.save()
        logger.info("Upserted preference: \(category)/\(key) = \(value)")
    }
}
