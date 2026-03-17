import Foundation

/// Parses LLM output for [WAITING: ...] tags and extracts structured waiting state suggestions.
/// This is a pure parser — it does not set any state. The pipeline decides what to do with the result.
struct WaitingStateDetector: Sendable {

    struct Detection: Sendable, Equatable {
        let type: String        // "human", "external", or "schedule"
        let name: String        // who/what we're waiting on
        let reason: String      // why
    }

    /// Scan LLM output for a [WAITING: ...] tag. Returns nil if not found.
    func detect(in text: String) -> Detection? {
        guard let range = text.range(of: #"\[WAITING:\s*type\s*=\s*(\w+)\s*,\s*name\s*=\s*"([^"]*)"\s*,\s*reason\s*=\s*"([^"]*)"\s*\]"#, options: .regularExpression) else {
            return nil
        }

        let match = String(text[range])

        guard let typeMatch = extractField(from: match, pattern: #"type\s*=\s*(\w+)"#),
              let nameMatch = extractField(from: match, pattern: #"name\s*=\s*"([^"]*)""#),
              let reasonMatch = extractField(from: match, pattern: #"reason\s*=\s*"([^"]*)""#) else {
            return nil
        }

        let validTypes = ["human", "external", "schedule"]
        guard validTypes.contains(typeMatch) else { return nil }

        return Detection(type: typeMatch, name: nameMatch, reason: reasonMatch)
    }

    /// Build a suggested WaitingState from a detection. Returns nil for invalid types.
    func buildWaitingState(from detection: Detection) -> WaitingState? {
        switch detection.type {
        case "human":
            return .waitingOnHuman(name: detection.name, emailAddress: nil)
        case "external":
            return .waitingOnExternal(description: detection.reason, emailAddress: nil, emailThreadID: nil)
        case "schedule":
            return .waitingOnSchedule(date: parseDate(detection.name) ?? Date().addingTimeInterval(86400), reason: detection.reason)
        default:
            return nil
        }
    }

    // MARK: - Private

    private func extractField(from text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    private func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: string) { return date }

        let fallback = DateFormatter()
        fallback.dateFormat = "yyyy-MM-dd"
        return fallback.date(from: string)
    }
}
