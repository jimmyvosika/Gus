import Foundation

/// Extracts self-reported confidence (0.0–1.0) from LLM output.
/// Tries JSON parsing first, falls back to regex, defaults to 0.5.
enum ConfidenceExtractor {
    /// Default confidence when the LLM doesn't report one.
    static let defaultConfidence: Double = 0.5

    /// Pre-compiled regex for confidence extraction (avoids recompilation per call).
    private static let confidenceRegex = try? NSRegularExpression(
        pattern: #""?confidence"?\s*:\s*(\d+\.?\d*)"#,
        options: .caseInsensitive
    )

    /// Extract confidence from LLM output text.
    /// 1. Try JSON parse for "confidence" key
    /// 2. Fall back to regex pattern matching
    /// 3. Default to 0.5 if not found
    static func extract(from output: String) -> Double {
        // Strip markdown fencing if present
        let cleaned = output
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Try JSON parse
        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let confidence = json["confidence"] as? Double {
            return clamp(confidence)
        }

        // Regex fallback: look for "confidence": 0.85 or confidence: 0.85
        if let match = confidenceRegex?.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let range = Range(match.range(at: 1), in: output),
           let value = Double(output[range]) {
            return clamp(value)
        }

        return defaultConfidence
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0.0), 1.0)
    }
}
