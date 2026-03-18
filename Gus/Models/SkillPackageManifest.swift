import Foundation

struct SkillPackageManifest: Codable, Identifiable {
    var id: String { name }
    var name: String
    var version: String
    var description: String
    var author: String
    var projectScope: String?
    var domain: String?
    var roles: [String]
    var createdAt: Date
    var gusMinVersion: String

    private enum CodingKeys: String, CodingKey {
        case name, version, description, author, projectScope, domain, roles, createdAt, gusMinVersion
    }
}

enum CollisionStrategy: String, CaseIterable, Identifiable {
    case skip
    case replace
    case rename

    var id: String { rawValue }
    var label: String {
        switch self {
        case .skip:    "Skip (keep existing)"
        case .replace: "Replace (deactivate existing)"
        case .rename:  "Rename (add -imported suffix)"
        }
    }
}

struct ImportResult {
    var rolesImported: Int = 0
    var rolesSkipped: Int = 0
    var rolesReplaced: Int = 0
    var testPromptsImported: Int = 0
    var warnings: [String] = []
}

/// Codable snapshot of a CalibrationTestPrompt for skill package serialization.
struct TestPromptCodable: Codable {
    var domain: String
    var promptText: String
    var expectedBehavior: String?
    var targetRoleSlugs: [String]
    var projectScope: String?
    var difficulty: Int

    init(from prompt: CalibrationTestPrompt) {
        domain = prompt.domain
        promptText = prompt.promptText
        expectedBehavior = prompt.expectedBehavior
        targetRoleSlugs = prompt.targetRoleSlugs
        projectScope = prompt.projectScope
        difficulty = prompt.difficulty
    }

    func toPrompt() -> CalibrationTestPrompt {
        let p = CalibrationTestPrompt()
        p.domain = domain
        p.promptText = promptText
        p.expectedBehavior = expectedBehavior
        p.targetRoleSlugs = targetRoleSlugs
        p.projectScope = projectScope
        p.difficulty = difficulty
        return p
    }
}
