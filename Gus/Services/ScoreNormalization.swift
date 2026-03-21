import Foundation
import SwiftData

// MARK: - Score normalization (Phase E Slice 3A)

/// Explicit normalization for **cross-subsystem comparison** only.
///
/// **Canonical comparison scale:** unit interval **0.0–1.0** when reasoning about or blending
/// quality-like signals that originate from different parts of Gus.
///
/// **Native storage stays intentionally heterogeneous** for backward compatibility:
/// - Role calibration matrices use **0–100** (`CalibrationMatrix`, `CalibrationEvaluation.compositeScore`).
/// - Outcome aggregation for matrices uses **0–100** (`OutcomeSignal.qualityScore`).
/// - Personality judge calibration uses **1–10** (`CalibrationScore.score`).
/// - `ModelLearningService` and many router signals already use **0–1** on disk — do not re-normalize those as “percent.”
///
/// **Do not mix raw numbers** from different domains without converting through these helpers (or
/// equivalent documented logic). In particular, **task pickup scores** (`TaskScorer` points) are not
/// the same kind of quantity as calibration percent or model quality; they are scheduling utilities.
enum ScoreNormalization {

    /// Maps a value on a **0–100** scale to **0–1**. Values outside `0...100` are clamped.
    static func unitIntervalFromPercent100(_ value: Double) -> Double {
        let clamped = min(100.0, max(0.0, value))
        return clamped / 100.0
    }

    /// Maps an optional **0–100** value to **0–1**; `nil` stays `nil`.
    static func unitIntervalFromOptionalPercent100(_ value: Double?) -> Double? {
        value.map { unitIntervalFromPercent100($0) }
    }

    /// Maps judge / personality calibration scores on **1...10** to **0–1** via `(score - 1) / 9`.
    /// Out-of-range integers are clamped to `1...10` first.
    static func unitIntervalFromJudgeScore1To10(_ score: Int) -> Double {
        let clamped = min(10, max(1, score))
        return Double(clamped - 1) / 9.0
    }

    /// Maps role-calibration rubric dimensions on **1.0...5.0** to **0–1** via `(x - 1) / 4`.
    /// Out-of-range values are clamped to `1...5` first.
    static func unitIntervalFromRubric1To5(_ value: Double) -> Double {
        let clamped = min(5.0, max(1.0, value))
        return (clamped - 1.0) / 4.0
    }
}

// MARK: - CalibrationMatrix

extension CalibrationMatrix {
    /// `effectiveScore` (0–100 domain, including staleness discount) as **0–1** for comparison with other unit-interval quality signals. Read-only; does not change stored fields.
    var normalizedEffectiveQuality: Double {
        ScoreNormalization.unitIntervalFromPercent100(effectiveScore)
    }

    /// `compositeMean` (**0–100**) as **0–1**.
    var normalizedCompositeMean: Double {
        ScoreNormalization.unitIntervalFromPercent100(compositeMean)
    }

    /// `feedbackScore` (**0–100**) as **0–1** when present.
    var normalizedFeedbackQuality: Double? {
        ScoreNormalization.unitIntervalFromOptionalPercent100(feedbackScore)
    }

    /// `blendedScore` (**0–100**) as **0–1** when present.
    var normalizedBlendedQuality: Double? {
        ScoreNormalization.unitIntervalFromOptionalPercent100(blendedScore)
    }

    /// Constraint pass rate as a fraction **0–1** when present (**0–100** % scale on disk).
    var normalizedConstraintPassRate: Double? {
        ScoreNormalization.unitIntervalFromOptionalPercent100(constraintPassRate)
    }
}

// MARK: - OutcomeSignal

extension OutcomeSignal {
    /// User-outcome quality contribution for **CalibrationMatrix** aggregation (**0–100**) as **0–1**.
    /// For learning-bridge semantics (`ModelLearningService`), see separate 0–1 mapping there.
    var qualityUnitInterval: Double {
        ScoreNormalization.unitIntervalFromPercent100(qualityScore)
    }
}

// MARK: - CalibrationScore (personality judge)

extension CalibrationScore {
    /// Judge score **1...10** as **0–1** (linear map with endpoints 1 → 0, 10 → 1).
    var normalizedJudgeScore: Double {
        ScoreNormalization.unitIntervalFromJudgeScore1To10(score)
    }
}

// MARK: - CalibrationEvaluation (role calibration)

extension CalibrationEvaluation {
    /// Rubric composite (**0–100**) as **0–1**.
    var normalizedCompositeScore: Double {
        ScoreNormalization.unitIntervalFromPercent100(compositeScore)
    }

    /// Rubric dimension (**1.0–5.0**) as **0–1** when the stored value is in range; values outside `1...5` are clamped.
    var normalizedAdherence: Double {
        ScoreNormalization.unitIntervalFromRubric1To5(adherence)
    }

    var normalizedPriorityAlignment: Double {
        ScoreNormalization.unitIntervalFromRubric1To5(priorityAlignment)
    }

    var normalizedFactualAccuracy: Double {
        ScoreNormalization.unitIntervalFromRubric1To5(factualAccuracy)
    }

    var normalizedTone: Double {
        ScoreNormalization.unitIntervalFromRubric1To5(tone)
    }

    var normalizedFormatCompliance: Double {
        ScoreNormalization.unitIntervalFromRubric1To5(formatCompliance)
    }
}
