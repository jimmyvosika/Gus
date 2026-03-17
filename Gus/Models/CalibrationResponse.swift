import Foundation
import SwiftData

@Model
final class CalibrationResponse {
    var id: UUID = UUID()
    var runID: UUID = UUID()
    var roleID: UUID = UUID()
    var roleSlug: String = ""
    var roleVersion: String = ""
    var modelID: String = ""                // "qwen2.5-coder:32b" (just the ollama model name)
    var testPromptID: UUID = UUID()
    var runNumber: Int = 1
    var responseText: String = ""
    var responseTokens: Int = 0
    var responseTimeMs: Int = 0
    var temperature: Double = 0.7
    var projectScope: String? = nil
    var createdAt: Date = Date()
    // Rule-based constraint validation results — JSON [{name: String, passed: Bool}]
    var constraintValidationsData: String = "[]"

    init() {}

    struct ConstraintResult: Codable {
        let name: String
        let passed: Bool
    }

    var constraintValidations: [ConstraintResult] {
        get { (try? JSONDecoder().decode([ConstraintResult].self, from: Data(constraintValidationsData.utf8))) ?? [] }
        set { constraintValidationsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}
