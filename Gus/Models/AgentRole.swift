import Foundation
import SwiftData
import CryptoKit

enum RoleCategory: String, Codable, CaseIterable, Sendable {
    case investigation
    case planning
    case execution
    case review
    case communication
    case meta

    var label: String {
        switch self {
        case .investigation: "Investigation"
        case .planning: "Planning"
        case .execution: "Execution"
        case .review: "Review"
        case .communication: "Communication"
        case .meta: "Meta"
        }
    }

    var icon: String {
        switch self {
        case .investigation: "magnifyingglass"
        case .planning: "map"
        case .execution: "hammer"
        case .review: "eye"
        case .communication: "bubble.left.and.bubble.right"
        case .meta: "gearshape.2"
        }
    }
}

@Model
final class AgentRole {
    var id: UUID = UUID()
    var slug: String = ""
    var versionTag: String = "v1"
    var name: String = ""
    var summary: String = ""
    var roleDescription: String = ""
    var category: String = ""
    var systemPrompt: String = ""
    var thinkingStyle: String = ""
    // String (not Data) for debuggability — content is always simple JSON arrays.
    // ProjectTask uses Data for complex structures; simple [String] arrays are clearer as String.
    var prioritiesData: String = "[]"
    var outputFormat: String = ""
    var temperature: Double = 0.7
    var negativeConstraintsData: String = "[]"
    var pipelinePhasesData: String = "[]"
    var promptHash: String = ""
    var isBuiltin: Bool = false
    var isActive: Bool = true
    var usageCount: Int = 0
    var createdAt: Date = Date()

    init() {}

    // MARK: - Computed Accessors

    var priorities: [String] {
        get { Self.decodeStringArray(prioritiesData) }
        set { prioritiesData = Self.encodeStringArray(newValue) }
    }

    var negativeConstraints: [String] {
        get { Self.decodeStringArray(negativeConstraintsData) }
        set { negativeConstraintsData = Self.encodeStringArray(newValue) }
    }

    var pipelinePhases: [String] {
        get { Self.decodeStringArray(pipelinePhasesData) }
        set { pipelinePhasesData = Self.encodeStringArray(newValue) }
    }

    var roleCategory: RoleCategory {
        get { RoleCategory(rawValue: category) ?? .execution }
        set { category = newValue.rawValue }
    }

    // MARK: - Helpers

    static func computePromptHash(for prompt: String) -> String {
        let data = Data(prompt.utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func nextVersionTag(from current: String) -> String {
        guard current.hasPrefix("v"),
              let number = Int(current.dropFirst()) else {
            return "v1"
        }
        return "v\(number + 1)"
    }

    // MARK: - Private

    private static func decodeStringArray(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    private static func encodeStringArray(_ array: [String]) -> String {
        guard let data = try? JSONEncoder().encode(array),
              let str = String(data: data, encoding: .utf8) else { return "[]" }
        return str
    }
}
