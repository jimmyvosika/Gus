import Foundation
import SwiftData

// MARK: - OutcomeSignal

/// Quality signal from a user interaction with a completed AI task.
///
/// `qualityScore` is on the **0–100** scale for `CalibrationMatrix` aggregation. For a **0–1** comparison view, use `OutcomeSignal.qualityUnitInterval` (`ScoreNormalization`); `ModelLearningService` applies a separate 0–1 mapping for learning.
enum OutcomeSignal: String, Codable, Sendable, CaseIterable {
    case accepted   // "Looks Good" button (weight 1.0) or passive 24h no-correction (weight 0.8)
    case reopened   // task moved back from done to in_progress
    case corrected  // user explicitly corrected agent output
    case edited     // user lightly edited output (less severe than corrected)
    case ignored    // task dismissed without acknowledgment (neutral)

    /// Quality score contribution (0–100) for calibration matrix blending.
    var qualityScore: Double {
        switch self {
        case .accepted:  return 100.0
        case .edited:    return 60.0
        case .ignored:   return 50.0  // neutral — doesn't help or hurt
        case .corrected: return 30.0
        case .reopened:  return 10.0
        }
    }
}

// MARK: - OutcomeRecord

/// Persists a single quality signal for a (modelID, roleSlug) pair.
/// OutcomeTracker.aggregateOutcomes() reads un-aggregated records and
/// rolls them into CalibrationMatrix.feedbackScore.
@Model
final class OutcomeRecord {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var modelID: String = ""         // empty = unknown (can't attribute to model)
    var roleSlug: String = ""        // empty = unknown
    var projectScope: String? = nil  // nil = global scope
    var pipelinePhase: String = ""   // AgentPipeline.Phase rawValue; empty = unknown
    var signalRaw: String = OutcomeSignal.accepted.rawValue
    var weight: Double = 1.0         // 1.0 = explicit user action, 0.8 = passive inference
    var recordedAt: Date = Date()
    var isAggregated: Bool = false   // set to true after aggregateOutcomes() processes this record

    init() {}

    var signal: OutcomeSignal {
        get { OutcomeSignal(rawValue: signalRaw) ?? .accepted }
        set { signalRaw = newValue.rawValue }
    }
}
