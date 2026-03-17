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
}
