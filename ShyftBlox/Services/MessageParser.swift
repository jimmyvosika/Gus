import Foundation

// MARK: - Parsed Command

enum ParsedCommandType: Sendable {
    case taskAdd(title: String, projectName: String, recurring: String?, estimatedMinutes: Int?, isAITask: Bool)
    case statusQuery(projectName: String?)
    case unknown
}

struct ParsedCommand: Sendable {
    let type: ParsedCommandType
    let rawText: String
}

// MARK: - MessageParser

/// Parses natural language WhatsApp messages into structured commands
struct MessageParser {

    /// Parse a message string into a command
    func parse(_ text: String) -> ParsedCommand {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()

        // Status queries
        if lowered == "status" {
            return ParsedCommand(type: .statusQuery(projectName: nil), rawText: trimmed)
        }
        if lowered.hasPrefix("status ") {
            let projectName = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            return ParsedCommand(type: .statusQuery(projectName: projectName.isEmpty ? nil : projectName), rawText: trimmed)
        }

        // Task add: "add <title> to <project>[, every <schedule>][ <duration>m|min][, AI task]"
        if lowered.hasPrefix("add ") {
            let body = String(trimmed.dropFirst(4))
            let result = parseAddCommand(body)
            // Preserve the full original text
            return ParsedCommand(type: result.type, rawText: trimmed)
        }

        return ParsedCommand(type: .unknown, rawText: trimmed)
    }

    // MARK: - Add Command Parsing

    private func parseAddCommand(_ text: String) -> ParsedCommand {
        var remaining = text
        var isAITask = false
        var recurring: String? = nil
        var estimatedMinutes: Int? = nil

        // Check for "AI task" flag (case insensitive)
        if let aiRange = remaining.range(of: ",?\\s*AI\\s+task", options: [.regularExpression, .caseInsensitive]) {
            isAITask = true
            remaining.removeSubrange(aiRange)
        }

        // Extract duration: "30m", "30 min", "30 minutes", "1h", "1 hour"
        if let durationMatch = remaining.range(
            of: ",?\\s*(\\d+)\\s*(m|min|minutes|h|hour|hours)\\b",
            options: [.regularExpression, .caseInsensitive]
        ) {
            let durationStr = String(remaining[durationMatch])
            if let numberMatch = durationStr.range(of: "\\d+", options: .regularExpression) {
                let number = Int(durationStr[numberMatch]) ?? 0
                let isHours = durationStr.lowercased().contains("h")
                estimatedMinutes = isHours ? number * 60 : number
            }
            remaining.removeSubrange(durationMatch)
        }

        // Extract recurring: "every <schedule>"
        if let everyRange = remaining.range(of: ",?\\s*every\\s+(.+?)(?:,|$)", options: [.regularExpression, .caseInsensitive]) {
            let match = String(remaining[everyRange])
            // Extract the schedule part after "every"
            if let scheduleRange = match.range(of: "every\\s+", options: [.regularExpression, .caseInsensitive]) {
                var schedule = String(match[scheduleRange.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: ","))
                    .trimmingCharacters(in: .whitespaces)
                if schedule.isEmpty { schedule = "weekly" }
                recurring = schedule
            }
            remaining.removeSubrange(everyRange)
        }

        // Split on " to " to get title and project
        remaining = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ","))
            .trimmingCharacters(in: .whitespaces)

        // Find the last occurrence of " to " to split title from project
        guard let toRange = remaining.range(of: " to ", options: [.backwards, .caseInsensitive]) else {
            return ParsedCommand(type: .unknown, rawText: text)
        }

        let title = String(remaining[remaining.startIndex..<toRange.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        let projectName = String(remaining[toRange.upperBound...])
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ","))
            .trimmingCharacters(in: .whitespaces)

        guard !title.isEmpty, !projectName.isEmpty else {
            return ParsedCommand(type: .unknown, rawText: text)
        }

        return ParsedCommand(
            type: .taskAdd(
                title: title,
                projectName: projectName,
                recurring: recurring,
                estimatedMinutes: estimatedMinutes,
                isAITask: isAITask
            ),
            rawText: text
        )
    }
}
