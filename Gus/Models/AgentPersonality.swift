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
    var isEnabled: Bool
    var usageCount: Int
    var successRate: Double
    var createdAt: Date

    // MARK: - Codable (decodeIfPresent for isEnabled so existing JSON without the key still decodes)

    enum CodingKeys: String, CodingKey {
        case id, name, category, mission, thinkingStyle, priorities, avoidances
        case outputFormat, bestModelID, confidence, version, isBuiltIn, isEnabled
        case usageCount, successRate, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decode(PersonalityCategory.self, forKey: .category)
        mission = try c.decode(String.self, forKey: .mission)
        thinkingStyle = try c.decode(String.self, forKey: .thinkingStyle)
        priorities = try c.decode([String].self, forKey: .priorities)
        avoidances = try c.decode([String].self, forKey: .avoidances)
        outputFormat = try c.decodeIfPresent(String.self, forKey: .outputFormat)
        bestModelID = try c.decodeIfPresent(String.self, forKey: .bestModelID)
        confidence = try c.decode(Double.self, forKey: .confidence)
        version = try c.decode(Int.self, forKey: .version)
        isBuiltIn = try c.decode(Bool.self, forKey: .isBuiltIn)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        usageCount = try c.decode(Int.self, forKey: .usageCount)
        successRate = try c.decode(Double.self, forKey: .successRate)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    init(
        id: String, name: String, category: PersonalityCategory,
        mission: String, thinkingStyle: String,
        priorities: [String], avoidances: [String],
        outputFormat: String? = nil, bestModelID: String? = nil,
        confidence: Double, version: Int, isBuiltIn: Bool,
        isEnabled: Bool = true,
        usageCount: Int, successRate: Double, createdAt: Date
    ) {
        self.id = id; self.name = name; self.category = category
        self.mission = mission; self.thinkingStyle = thinkingStyle
        self.priorities = priorities; self.avoidances = avoidances
        self.outputFormat = outputFormat; self.bestModelID = bestModelID
        self.confidence = confidence; self.version = version
        self.isBuiltIn = isBuiltIn; self.isEnabled = isEnabled
        self.usageCount = usageCount; self.successRate = successRate
        self.createdAt = createdAt
    }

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
            isEnabled: true,
            usageCount: 0,
            successRate: 0.0,
            createdAt: Date()
        )
    }
}
