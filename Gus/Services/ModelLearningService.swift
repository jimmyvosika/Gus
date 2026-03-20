import Foundation
import os

/// Records LLM call outcomes and builds model-per-task-type quality/coachability scores.
/// Persists to ~/Library/Application Support/Gus/model-skills.json.
final class ModelLearningService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ModelLearning")
    private let lock = NSLock()
    private(set) var ratings: [String: EnrichedModelRating] = [:]

    struct EnrichedModelRating: Codable, Sendable {
        var successCount: Int = 0
        var failureCount: Int = 0
        var avgQuality: Double = 0.5
        var taskTypeScores: [String: Double] = [:]
        // New fields
        var qualityScores: [String: Double] = [:]       // stepType → 0.0-1.0
        var coachabilityScore: Double = 0.5             // 0.0-1.0
        var retryImproveRate: Double = 0.0              // 0.0-1.0
        var avgCostPerToken: Double = 0.0               // dollars per token
        var totalRetries: Int = 0
        var retriesImproved: Int = 0
    }

    private var fileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("Gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        return gusDir.appendingPathComponent("model-skills.json")
    }

    init() {
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: EnrichedModelRating].self, from: data) else {
            return
        }
        ratings = decoded
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ratings) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - Record Outcome

extension ModelLearningService {
    /// Record the outcome of an LLM call with quality and retry information.
    /// Optional stepVerifierVerdict ("pass"/"warn"/"fail") and refinementScore (0.0-1.0) feed into quality learning.
    func recordOutcome(
        provider: LLMProvider,
        model: String,
        stepType: String,
        succeeded: Bool,
        qualityGrade: QualityGate.QualityGrade? = nil,
        stepVerifierVerdict: String? = nil,
        refinementScore: Double? = nil,
        didRetry: Bool = false,
        retryImproved: Bool = false,
        costCents: Double = 0,
        totalTokens: Int = 0
    ) {
        lock.lock()
        defer { lock.unlock() }

        let key = "\(provider.rawValue):\(model)"
        var rating = ratings[key] ?? EnrichedModelRating()

        // Basic success/failure tracking (backward compatible)
        if succeeded {
            rating.successCount += 1
        } else {
            rating.failureCount += 1
        }

        // Exponential moving average for overall quality
        let newValue: Double = succeeded ? 1.0 : 0.0
        rating.avgQuality = rating.avgQuality * 0.7 + newValue * 0.3

        // Per-task-type score (backward compatible)
        let currentTypeScore = rating.taskTypeScores[stepType] ?? 0.5
        rating.taskTypeScores[stepType] = currentTypeScore * 0.7 + newValue * 0.3

        // Quality grade tracking (QualityGate)
        if let grade = qualityGrade {
            let gradeValue: Double
            switch grade {
            case .pass: gradeValue = 1.0
            case .marginal: gradeValue = 0.5
            case .fail: gradeValue = 0.0
            }
            let currentQuality = rating.qualityScores[stepType] ?? 0.5
            rating.qualityScores[stepType] = currentQuality * 0.7 + gradeValue * 0.3
        }

        // StepVerifier verdict → quality (Phase D learning integration)
        if let verdict = stepVerifierVerdict?.lowercased() {
            let verdictValue: Double
            switch verdict {
            case "pass": verdictValue = 1.0
            case "warn": verdictValue = 0.7
            default: verdictValue = 0.0  // fail or unknown
            }
            let currentQuality = rating.qualityScores[stepType] ?? 0.5
            rating.qualityScores[stepType] = currentQuality * 0.7 + verdictValue * 0.3
        }

        // RefinementEvaluator score → quality (Phase D learning integration)
        if let score = refinementScore, score >= 0, score <= 1 {
            let currentQuality = rating.qualityScores[stepType] ?? 0.5
            rating.qualityScores[stepType] = currentQuality * 0.7 + score * 0.3
        }

        // Coachability tracking (new)
        if didRetry {
            rating.totalRetries += 1
            if retryImproved {
                rating.retriesImproved += 1
            }
            rating.retryImproveRate = rating.totalRetries > 0
                ? Double(rating.retriesImproved) / Double(rating.totalRetries)
                : 0.0
            rating.coachabilityScore = rating.coachabilityScore * 0.8 + (retryImproved ? 1.0 : 0.0) * 0.2
        }

        // Cost tracking (new)
        if totalTokens > 0 && costCents > 0 {
            let costPerToken = (costCents / 100.0) / Double(totalTokens)
            if rating.avgCostPerToken == 0 {
                rating.avgCostPerToken = costPerToken
            } else {
                rating.avgCostPerToken = rating.avgCostPerToken * 0.9 + costPerToken * 0.1
            }
        }

        ratings[key] = rating
        save()
    }
}

// MARK: - Query Methods

extension ModelLearningService {
    /// Get the quality score for a model on a given step type (0.0-1.0).
    func qualityScore(provider: LLMProvider, model: String, stepType: String) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(provider.rawValue):\(model)"
        return ratings[key]?.qualityScores[stepType] ?? ratings[key]?.avgQuality ?? 0.5
    }

    /// Get the coachability score for a model (0.0-1.0).
    /// High coachability = retries with better prompting usually work.
    func coachabilityScore(provider: LLMProvider, model: String) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(provider.rawValue):\(model)"
        return ratings[key]?.coachabilityScore ?? 0.5
    }

    /// Whether this model should get extra retry attempts before escalation.
    /// True if coachability > 0.6 (retries usually help).
    func shouldRetryBeforeEscalating(provider: LLMProvider, model: String) -> Bool {
        coachabilityScore(provider: provider, model: model) > 0.6
    }

    /// Cost-quality Pareto ranking: models sorted by qualityScore/costPerToken for a step type.
    /// Returns model keys sorted best-to-worst.
    func paretoRanking(stepType: String) -> [(key: String, score: Double)] {
        lock.lock()
        defer { lock.unlock() }
        return ratings.map { key, rating in
            let quality = rating.qualityScores[stepType] ?? rating.avgQuality
            let cost = max(rating.avgCostPerToken, 0.0000001) // avoid division by zero
            let paretoScore = quality / cost
            return (key: key, score: paretoScore)
        }.sorted { $0.score > $1.score }
    }

    /// Get the overall rating for backward compatibility with ModelRouter.
    func legacyRating(provider: LLMProvider, model: String) -> (avgQuality: Double, taskTypeScores: [String: Double])? {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(provider.rawValue):\(model)"
        guard let rating = ratings[key] else { return nil }
        return (avgQuality: rating.avgQuality, taskTypeScores: rating.taskTypeScores)
    }
}
