import Foundation
import SwiftData
import os

/// Queries CalibrationMatrix to recommend the best local model for a role.
/// Returns nil when no calibration data exists — callers fall back to FallbackChainExecutor.
actor CalibratedModelSelector {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "CalibratedModelSelector")

    struct ModelRecommendation: Sendable {
        let modelID: String         // just the ollama model name, e.g. "qwen2.5-coder:32b"
        let roleSlug: String
        let score: Double           // effectiveScore (with staleness discount)
        let confidenceInterval: String  // e.g. "±8"
        let constraintPassRate: Double
        let reasoning: String
    }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Select Model

    /// Returns the best model for a role, or nil if no calibration data exists / all entries stale.
    func selectModel(
        roleSlug: String,
        projectScope: String?,
        excludeModels: [String] = [],
        preferLoaded: [String] = []
    ) -> ModelRecommendation? {
        let descriptor = FetchDescriptor<CalibrationMatrix>()
        let allEntries = (try? modelContext.fetch(descriptor)) ?? []

        // Match role + scope (prefer project-specific, fall back to global)
        var candidates = allEntries.filter { $0.roleSlug == roleSlug && $0.projectScope == projectScope }
        if candidates.isEmpty && projectScope != nil {
            candidates = allEntries.filter { $0.roleSlug == roleSlug && $0.projectScope == nil }
        }

        // Filter: minimum score, constraint pass rate, staleness
        candidates = candidates.filter { entry in
            guard entry.compositeMean >= 30.0 else { return false }
            guard (entry.constraintPassRate ?? 100.0) >= 70.0 else { return false }
            guard (entry.compositeStddev ?? 0.0) <= 20.0 else { return false }
            guard !excludeModels.contains(entry.modelID) else { return false }
            // Reject entries older than 90 days
            let days = Int(Date().timeIntervalSince(entry.lastCalibrated) / 86400)
            return days <= 90
        }

        guard !candidates.isEmpty else { return nil }

        // Compute utility for each candidate
        let ranked = candidates.map { entry -> (entry: CalibrationMatrix, utility: Double) in
            let isLoaded = preferLoaded.contains(entry.modelID)
            let uncertainty = max(0, (entry.compositeStddev ?? 10.0) - 5.0) * 0.3
            let latencyPenalty = Double(entry.avgResponseTimeMs ?? 0) / 100_000.0 * 0.1
            let constraintPenalty = max(0, 90.0 - (entry.constraintPassRate ?? 100.0)) * 0.5
            let loadedBonus: Double = isLoaded ? 5.0 : 0.0
            let utility = entry.effectiveScore - uncertainty - latencyPenalty - constraintPenalty + loadedBonus
            return (entry, utility)
        }.sorted { $0.utility > $1.utility }

        guard let best = ranked.first else { return nil }

        let ci: String
        if let lower = best.entry.compositeCILower, let upper = best.entry.compositeCIUpper {
            ci = "±\(Int((upper - lower) / 2))"
        } else {
            ci = "±?"
        }

        return ModelRecommendation(
            modelID: best.entry.modelID,
            roleSlug: roleSlug,
            score: best.entry.effectiveScore,
            confidenceInterval: ci,
            constraintPassRate: best.entry.constraintPassRate ?? 100.0,
            reasoning: "Score: \(Int(best.entry.effectiveScore)) \(ci), latency: \(best.entry.avgResponseTimeMs ?? 0)ms"
        )
    }

    /// True if the best local model scores below threshold (suggesting cloud escalation is worthwhile).
    func shouldEscalateToCloud(roleSlug: String, projectScope: String?) -> Bool {
        guard let local = selectModel(roleSlug: roleSlug, projectScope: projectScope) else {
            return true  // No data = escalate
        }
        return local.score < 40.0
    }

    // MARK: - Fill calibratedConfidence

    /// Returns the calibrated confidence (0.0–1.0) for a model-role pair, or nil if no data.
    func calibratedConfidence(modelID: String, roleSlug: String, projectScope: String?) -> Double? {
        let descriptor = FetchDescriptor<CalibrationMatrix>()
        let allEntries = (try? modelContext.fetch(descriptor)) ?? []

        var entry = allEntries.first { $0.modelID == modelID && $0.roleSlug == roleSlug && $0.projectScope == projectScope }
        if entry == nil && projectScope != nil {
            entry = allEntries.first { $0.modelID == modelID && $0.roleSlug == roleSlug && $0.projectScope == nil }
        }

        guard let e = entry else { return nil }
        // Phase E Slice 3B.1: use shared normalization (clamps pathological effectiveScore outside 0–100).
        // Selection/ranking/thresholds elsewhere still use native `effectiveScore` on 0–100 scale.
        return e.normalizedEffectiveQuality
    }
}
