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
    ]
}
