import Foundation
import SwiftData

@Model
final class CalibrationTestPrompt {
    var id: UUID = UUID()
    var domain: String = "general"          // "general", "engineering", "research", "business", "creative", "negative_constraint"
    var promptText: String = ""
    var expectedBehavior: String? = nil     // For negative constraint tests
    var targetRoleSlugsData: String = "[]"  // JSON [String] — empty = all roles
    var projectScope: String? = nil
    var difficulty: Int = 3                 // 1–5
    var version: Int = 1
    var isActive: Bool = true
    var createdAt: Date = Date()

    init() {}

    var targetRoleSlugs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: Data(targetRoleSlugsData.utf8))) ?? [] }
        set { targetRoleSlugsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}
