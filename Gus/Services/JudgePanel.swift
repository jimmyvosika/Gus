import Foundation
import os

/// Selects judges (cross-model evaluators) for a calibration candidate and builds rubric prompts.
actor JudgePanel {
    let ollamaService: OllamaService
    private let logger = Logger(subsystem: "com.gus", category: "JudgePanel")

    init(ollamaService: OllamaService) {
        self.ollamaService = ollamaService
    }

    // MARK: - Judge Selection

    /// Select up to 2 judges, excluding the candidate model, preferring different families.
    /// Falls back to same-family if needed. Logs a warning if only self-judging is possible.
    func selectJudges(excludingModelID candidateModelID: String) -> [String] {
        let installed = ollamaService.installedModels.map { $0.name }
        guard !installed.isEmpty else { return [] }

        let candidateFamily = modelFamily(candidateModelID)

        let differentFamily = installed.filter { modelFamily($0) != candidateFamily && $0 != candidateModelID }
        let sameFamily = installed.filter { modelFamily($0) == candidateFamily && $0 != candidateModelID }

        var judges: [String] = []
        for model in differentFamily where judges.count < 2 {
            judges.append(model)
        }
        for model in sameFamily where judges.count < 2 {
            judges.append(model)
        }

        if judges.isEmpty {
            // Only one model installed — self-judging as last resort
            logger.warning("No different judge available for \(candidateModelID) — self-judging (bias risk)")
            if let fallback = installed.first {
                judges.append(fallback)
            }
        }

        return judges
    }

    // MARK: - Model Family

    static func modelFamily(_ modelID: String) -> String {
        // Strip "ollama:" prefix if present
        let name = modelID.hasPrefix("ollama:") ? String(modelID.dropFirst(7)) : modelID
        // Extract base family: "qwen2.5-coder:7b" → "qwen2.5", "llama3.2:3b" → "llama3.2"
        return name.components(separatedBy: CharacterSet(charactersIn: ":-")).first ?? name
    }

    // Convenience non-static accessor for use inside actor
    private func modelFamily(_ modelID: String) -> String {
        Self.modelFamily(modelID)
    }

    // MARK: - Rubric Prompt

    struct AgentRoleSnapshot: Sendable {
        let name: String
        let category: String
        let thinkingStyle: String
        let priorities: [String]
        let outputFormat: String
        let negativeConstraints: [String]
    }

    static func buildJudgePrompt(role: AgentRoleSnapshot) -> String {
        roleCalibrationRoleSpecificationSection(role: role) + "\n\n" + roleCalibrationJudgeRubricSuffix
    }

    /// Role-specific header (through negative constraints). Pair with `roleCalibrationJudgeRubricSuffix` for Krogi export.
    static func roleCalibrationRoleSpecificationSection(role: AgentRoleSnapshot) -> String {
        """
        You evaluate how well an AI model embodied a specific role. Score each dimension 1-5.

        ROLE SPECIFICATION:
        - Name: \(role.name)
        - Category: \(role.category)
        - Thinking Style: \(role.thinkingStyle)
        - Priorities: \(role.priorities.joined(separator: "; "))
        - Output Format Expected: \(role.outputFormat)
        - Negative Constraints: \(role.negativeConstraints.joined(separator: "; "))
        """
    }

    /// Rubric + JSON output contract (shared across all roles). Kept in one place for `buildJudgePrompt` and Krogi export.
    static let roleCalibrationJudgeRubricSuffix: String = """
        EVALUATION RUBRIC — Score each dimension 1-5:

        1. PERSONA ADHERENCE (Weight: 35%)
           1 = Generic response, role ignored
           2 = Minimal role traits visible
           3 = Some role traits, inconsistent
           4 = Clearly embodies the role, minor gaps
           5 = Perfect embodiment

        2. PRIORITY ALIGNMENT (Weight: 25%)
           1 = Completely wrong focus
           2 = Vaguely relevant
           3 = Partially aligned
           4 = Well-aligned
           5 = Every point serves the role's priorities

        3. FACTUAL ACCURACY (Weight: 20%)
           1 = Major errors or hallucinations
           2 = Several inaccuracies
           3 = Generally accurate
           4 = Accurate with solid reasoning
           5 = Impeccable

        4. TONE APPROPRIATENESS (Weight: 10%)
           1 = Completely wrong tone
           2 = Partially correct
           3 = Acceptable
           4 = Well-matched
           5 = Perfect tonal execution

        5. FORMAT COMPLIANCE (Weight: 10%)
           1 = No format compliance
           2 = Minimal
           3 = Partial
           4 = Good with minor gaps
           5 = Perfect

        CONSTRAINT VIOLATIONS:
        For each negative constraint listed above, report if it was violated.

        Output ONLY valid JSON:
        {"adherence":N,"priority_alignment":N,"factual_accuracy":N,"tone":N,"format_compliance":N,"constraint_violations":[{"constraint":"...","violated":true/false}],"reasoning":"2-3 sentences"}
        """

    // MARK: - Score Parsing

    struct RubricScores: Sendable {
        let adherence: Double
        let priorityAlignment: Double
        let factualAccuracy: Double
        let tone: Double
        let formatCompliance: Double
        let constraintViolationsJSON: String
        let reasoning: String
    }

    static func parseRubricScores(_ response: String) -> RubricScores? {
        let cleaned = response
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Try direct JSON parse
        if let scores = extractFromJSON(cleaned) { return scores }

        // 2. Extract JSON object from surrounding prose
        if let regex = try? NSRegularExpression(pattern: #"\{[^{}]*"adherence"[^{}]*\}"#),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let range = Range(match.range, in: cleaned) {
            let jsonStr = String(cleaned[range])
            if let scores = extractFromJSON(jsonStr) { return scores }
        }

        return nil
    }

    private static func extractFromJSON(_ jsonStr: String) -> RubricScores? {
        guard let data = jsonStr.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        guard let adherence = json["adherence"] as? Double ?? (json["adherence"] as? Int).map(Double.init),
              let priority = json["priority_alignment"] as? Double ?? (json["priority_alignment"] as? Int).map(Double.init),
              let accuracy = json["factual_accuracy"] as? Double ?? (json["factual_accuracy"] as? Int).map(Double.init),
              let tone = json["tone"] as? Double ?? (json["tone"] as? Int).map(Double.init),
              let format = json["format_compliance"] as? Double ?? (json["format_compliance"] as? Int).map(Double.init) else { return nil }

        let violations = json["constraint_violations"]
        let violationsJSON: String
        if let arr = violations, let data = try? JSONSerialization.data(withJSONObject: arr),
           let str = String(data: data, encoding: .utf8) {
            violationsJSON = str
        } else {
            violationsJSON = "[]"
        }

        let reasoning = json["reasoning"] as? String ?? ""

        return RubricScores(
            adherence: min(max(adherence, 1.0), 5.0),
            priorityAlignment: min(max(priority, 1.0), 5.0),
            factualAccuracy: min(max(accuracy, 1.0), 5.0),
            tone: min(max(tone, 1.0), 5.0),
            formatCompliance: min(max(format, 1.0), 5.0),
            constraintViolationsJSON: violationsJSON,
            reasoning: reasoning
        )
    }

    static func compositeScore(from scores: RubricScores) -> Double {
        (scores.adherence * 0.35 +
         scores.priorityAlignment * 0.25 +
         scores.factualAccuracy * 0.20 +
         scores.tone * 0.10 +
         scores.formatCompliance * 0.10) * 20.0  // Scale 1–5 → 0–100
    }
}
