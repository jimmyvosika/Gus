import Foundation

/// A single calibration result for a (personality, model) pair.
///
/// Stores the score (1-10) plus the full test and judge responses
/// for auditability — you can inspect exactly why a model scored what it did.
struct CalibrationScore: Codable, Identifiable, Sendable {
    let id: UUID
    let personalityID: String
    let modelID: String             // "provider:model" format, e.g. "ollama:qwen2.5-coder:7b"
    let score: Int                  // 1-10
    let testResponse: String        // what the model actually said (capped at 5000 chars)
    let judgeResponse: String       // judge's JSON with score + reason (capped at 2000 chars)
    let testedAt: Date

    /// Unique key for upsert — one score per (personality, model) pair.
    var pairKey: String { "\(personalityID)|\(modelID)" }
}

/// Progress tracking for a calibration run.
struct CalibrationProgress: Sendable {
    var completed: Int = 0
    var total: Int = 0
    var errors: Int = 0
    var startedAt: Date?

    var fraction: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    var isActive: Bool { startedAt != nil && completed < total }
}
