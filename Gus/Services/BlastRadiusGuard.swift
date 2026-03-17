import Foundation
import os

enum BlastRadiusMatchTarget: String, Codable, Sendable {
    case command
    case filePath
    case argument
}

struct BlastRadiusPattern: Codable, Sendable {
    let pattern: String
    let matchTarget: BlastRadiusMatchTarget
    let score: Int
    let reason: String
}

struct BlastRadiusResult: Sendable {
    let score: Int          // 0 = no match, 1-5
    let reason: String
    let matchedPattern: String?
    let isLayer2Override: Bool

    static let safe = BlastRadiusResult(score: 0, reason: "No patterns matched", matchedPattern: nil, isLayer2Override: false)
}

@Observable
final class BlastRadiusGuard: @unchecked Sendable {
    private(set) var patterns: [BlastRadiusPattern] = []
    private let logger = Logger(subsystem: "com.gus", category: "BlastRadiusGuard")

    init() {
        loadPatterns()
    }

    private func loadPatterns() {
        if let url = Bundle.main.url(forResource: "blast-radius-patterns", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let loaded = try? JSONDecoder().decode([BlastRadiusPattern].self, from: data) {
            patterns = loaded
            logger.info("Loaded \(loaded.count) blast radius patterns from bundle")
            return
        }
        patterns = Self.fallbackPatterns
        logger.warning("Using fallback blast radius patterns — bundled JSON not found")
    }

    private static let fallbackPatterns: [BlastRadiusPattern] = [
        BlastRadiusPattern(pattern: "rm\\s+-rf\\s+/", matchTarget: .command, score: 5, reason: "Recursive delete from root"),
        BlastRadiusPattern(pattern: "rm\\s+-rf", matchTarget: .command, score: 4, reason: "Recursive delete"),
        BlastRadiusPattern(pattern: "push.*--force.*(main|master)", matchTarget: .command, score: 5, reason: "Force push to main"),
        BlastRadiusPattern(pattern: "drop\\s+database", matchTarget: .command, score: 5, reason: "Database destruction"),
        BlastRadiusPattern(pattern: "git\\s+push", matchTarget: .command, score: 3, reason: "Remote push"),
        BlastRadiusPattern(pattern: "\\.env$", matchTarget: .filePath, score: 4, reason: "Sensitive env file"),
    ]

    // MARK: - Layer 1: Static Pattern Evaluation

    /// Evaluate command, file paths, and arguments against the static pattern table.
    /// Returns the highest-scoring match. Zero inference cost.
    func evaluateLayer1(command: String, filePaths: [String], arguments: [String]) -> BlastRadiusResult {
        var highestScore = 0
        var highestReason = ""
        var highestPattern: String?

        for pattern in patterns {
            let targets: [String]
            switch pattern.matchTarget {
            case .command:
                targets = [command]
            case .filePath:
                targets = filePaths
            case .argument:
                targets = arguments
            }

            guard let regex = try? NSRegularExpression(pattern: pattern.pattern, options: .caseInsensitive) else {
                continue
            }

            for target in targets {
                let range = NSRange(target.startIndex..., in: target)
                if regex.firstMatch(in: target, range: range) != nil {
                    if pattern.score > highestScore {
                        highestScore = pattern.score
                        highestReason = pattern.reason
                        highestPattern = pattern.pattern
                    }
                }
            }
        }

        if highestScore == 0 {
            return .safe
        }
        return BlastRadiusResult(score: highestScore, reason: highestReason, matchedPattern: highestPattern, isLayer2Override: false)
    }

    // MARK: - Layer 2: Context-Aware Scoring

    /// Parse the LLM response from Layer 2. Falls back to Layer 1 score if parsing fails.
    func parseLayer2Response(_ response: String, fallbackScore: Int, fallbackReason: String) -> BlastRadiusResult {
        // Try JSON parse first
        if let data = response.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let score = json["score"] as? Int {
            let reason = json["reason"] as? String ?? fallbackReason
            let clamped = min(5, max(1, score))
            return BlastRadiusResult(score: clamped, reason: reason, matchedPattern: nil, isLayer2Override: true)
        }

        // Regex fallback: find {"score": N, "reason": "..."} anywhere in text
        if let regex = try? NSRegularExpression(pattern: #""score"\s*:\s*(\d+)"#),
           let match = regex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)),
           let scoreRange = Range(match.range(at: 1), in: response),
           let score = Int(response[scoreRange]) {
            let clamped = min(5, max(1, score))
            // Try to extract reason too
            var reason = fallbackReason
            if let reasonRegex = try? NSRegularExpression(pattern: #""reason"\s*:\s*"([^"]+)""#),
               let reasonMatch = reasonRegex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)),
               let reasonRange = Range(reasonMatch.range(at: 1), in: response) {
                reason = String(response[reasonRange])
            }
            return BlastRadiusResult(score: clamped, reason: reason, matchedPattern: nil, isLayer2Override: true)
        }

        // Complete failure — use Layer 1 score
        return BlastRadiusResult(score: fallbackScore, reason: fallbackReason, matchedPattern: nil, isLayer2Override: false)
    }

    /// Injectable LLM call for Layer 2. Set from GusApp wiring.
    /// In production, this wraps OllamaService.generate() with a 10-second timeout.
    var llmProvider: ((String) async -> String?)?

    /// Full evaluation: Layer 1 first, then Layer 2 if score >= 3.
    /// Uses `llmProvider` for production or `llmCall` override for tests.
    func evaluate(
        command: String,
        filePaths: [String],
        arguments: [String],
        stepTitle: String,
        workingDirectory: String,
        llmCall: ((String) async -> String?)? = nil
    ) async -> BlastRadiusResult {
        let layer1 = evaluateLayer1(command: command, filePaths: filePaths, arguments: arguments)

        // Layer 2 only if Layer 1 flags something significant
        let llm = llmCall ?? llmProvider
        guard layer1.score >= 3, let llm else {
            return layer1
        }

        let prompt = """
        Given this agent step and the command about to execute, score the blast radius 1-5.
        Consider: Is it reversible? How many files/users/systems affected? Production or development?

        Step: \(stepTitle)
        Command: \(command)
        Working directory: \(workingDirectory)
        Layer 1 score: \(layer1.score) because: \(layer1.reason)

        Output ONLY JSON: {"score": N, "reason": "brief explanation"}
        """

        if let response = await llm(prompt) {
            let result = parseLayer2Response(response, fallbackScore: layer1.score, fallbackReason: layer1.reason)
            logger.info("Layer 2 blast radius: \(result.score) (Layer 1 was \(layer1.score)) — \(result.reason)")
            return result
        }

        return layer1
    }
}
