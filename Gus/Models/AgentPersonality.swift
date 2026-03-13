import Foundation

struct AgentPersonality: Codable, Identifiable, Sendable, Hashable {
    let id: String                          // kebab-case, e.g. "systems-architect"
    var name: String
    var category: PersonalityCategory
    var mission: String
    var thinkingStyle: String
    var priorities: [String]
    var avoidances: [String]
    var outputFormat: String?
    var bestModelID: String?
    var confidence: Double                  // 0.0–1.0
    var version: Int
    var isBuiltIn: Bool
    var usageCount: Int
    var successRate: Double
    var createdAt: Date

    // MARK: - System Prompt

    var systemPrompt: String {
        var parts: [String] = []
        parts.append("ROLE: \(name)")
        parts.append("MISSION: \(mission)")
        parts.append("THINKING STYLE: \(thinkingStyle)")
        parts.append("PRIORITIES: \(priorities.joined(separator: ", "))")
        if !avoidances.isEmpty {
            parts.append("AVOID: \(avoidances.joined(separator: ", "))")
        }
        if let format = outputFormat {
            parts.append("OUTPUT: \(format)")
        }
        return parts.joined(separator: "\n")
    }

    // MARK: - Factory

    static func builtIn(
        id: String,
        name: String,
        category: PersonalityCategory,
        mission: String,
        thinkingStyle: String,
        priorities: [String],
        avoidances: [String] = [],
        outputFormat: String? = nil
    ) -> AgentPersonality {
        AgentPersonality(
            id: id,
            name: name,
            category: category,
            mission: mission,
            thinkingStyle: thinkingStyle,
            priorities: priorities,
            avoidances: avoidances,
            outputFormat: outputFormat,
            bestModelID: nil,
            confidence: 0.5,
            version: 1,
            isBuiltIn: true,
            usageCount: 0,
            successRate: 0.0,
            createdAt: Date()
        )
    }
}
