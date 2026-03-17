import Foundation
import SwiftData

@Model
final class CalibrationEvaluation {
    var id: UUID = UUID()
    var responseID: UUID = UUID()
    var judgeModelID: String = ""

    // Rubric sub-scores (1.0–5.0 each)
    var adherence: Double = 0.0
    var priorityAlignment: Double = 0.0
    var factualAccuracy: Double = 0.0
    var tone: Double = 0.0
    var formatCompliance: Double = 0.0

    // Composite (0–100)
    var compositeScore: Double = 0.0

    // Constraint checking — JSON [{constraint: String, violated: Bool}]
    var constraintViolationsData: String = "[]"
    var reasoning: String = ""
    var judgeRawOutput: String = ""
    var judgeParseSuccess: Bool = true
    var evaluatedAt: Date = Date()

    init() {}

    struct ConstraintViolation: Codable {
        let constraint: String
        let violated: Bool
    }

    var constraintViolations: [ConstraintViolation] {
        get { (try? JSONDecoder().decode([ConstraintViolation].self, from: Data(constraintViolationsData.utf8))) ?? [] }
        set { constraintViolationsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}
