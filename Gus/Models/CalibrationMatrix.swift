import Foundation
import SwiftData

/// Stored routing/calibration metrics use native **0–100** scales where noted. For **0–1** comparison-only accessors (`normalizedEffectiveQuality`, etc.), see `ScoreNormalization`.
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

    // Passive outcome feedback (populated by OutcomeTracker.aggregateOutcomes())
    var feedbackScore: Double? = nil    // weighted quality score from user outcomes (0–100), nil = no data
    var feedbackCount: Int = 0          // total OutcomeRecords aggregated into feedbackScore
    var blendedScore: Double? = nil     // feedbackWeight*feedbackScore + (1-weight)*compositeMean

    init() {}

    // Staleness discount: 1% per day, floor at 0.7
    var stalenessDiscount: Double {
        let days = Int(Date().timeIntervalSince(lastCalibrated) / 86400)
        return max(0.7, 1.0 - Double(days) * 0.01)
    }

    /// Recomputes blendedScore from current feedbackScore + compositeMean.
    /// feedbackWeight = min(0.6, feedbackCount / 100). Requires >= 10 outcomes.
    func recomputeBlendedScore() {
        guard feedbackCount >= 10, let fs = feedbackScore else {
            blendedScore = nil
            return
        }
        let feedbackWeight = min(0.6, Double(feedbackCount) / 100.0)
        blendedScore = feedbackWeight * fs + (1.0 - feedbackWeight) * compositeMean
    }

    var effectiveScore: Double {
        (blendedScore ?? compositeMean) * stalenessDiscount
    }
}
