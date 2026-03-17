import Foundation
import SwiftData

@Model
final class CalibrationMatrix {
    var id: UUID = UUID()
    var roleSlug: String = ""
    var roleVersion: String = ""
    var modelID: String = ""
    var projectScope: String? = nil

    // Rubric aggregates (across all prompts × runs)
    var compositeMean: Double = 0.0         // 0–100
    var compositeStddev: Double? = nil
    var compositeCILower: Double? = nil
    var compositeCIUpper: Double? = nil
    var adherenceMean: Double? = nil
    var priorityMean: Double? = nil
    var accuracyMean: Double? = nil
    var toneMean: Double? = nil
    var complianceMean: Double? = nil

    // Constraint testing
    var constraintPassRate: Double? = nil   // 0–100%
    var constraintTestsRun: Int = 0

    // Performance
    var avgResponseTimeMs: Int? = nil
    var avgResponseTokens: Int? = nil

    // Metadata
    var runCount: Int = 0
    var promptCount: Int = 0
    var lastCalibrated: Date = Date()

    init() {}

    // Staleness discount: 1% per day, floor at 0.7
    var stalenessDiscount: Double {
        let days = Calendar.current.dateComponents([.day], from: lastCalibrated, to: Date()).day ?? 0
        return max(0.7, 1.0 - Double(days) * 0.01)
    }

    var effectiveScore: Double {
        compositeMean * stalenessDiscount
    }
}
