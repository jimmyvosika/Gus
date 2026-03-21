import Foundation
import os

/// Records LLM call outcomes and builds model-per-task-type quality/coachability scores.
///
/// **Phase E Slice 2A — single writer:** This service is the only component that writes
/// `model-skills.json` in normal operation. The on-disk format is defined by
/// `ModelSkillsFileCodec` (versioned envelope). `ModelRouter` reads via the same codec and
/// does not emit incompatible schemas to this file.
final class ModelLearningService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ModelLearning")
    private let lock = NSLock()
    private(set) var ratings: [String: EnrichedModelRating] = [:]

    /// Phase E Slice 1: Dedupe `consumeDecisionRecord` when the same record is processed twice (e.g. re-persist).
    /// Ring buffer of recent IDs; not persisted across launches (acceptable for this slice).
    private var consumedDecisionRecordIDs: [UUID] = []
    private let maxConsumedDecisionRecordIDs = 512

    /// Phase E Slice 4: Dedupe `consumeOutcomeFeedback` when the same outcome record is processed multiple times.
    /// Ring buffer of recent (taskID, signal) tuples; not persisted across launches.
    private var consumedOutcomeKeys: [(taskID: UUID, signal: String)] = []
    private let maxConsumedOutcomeKeys = 512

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

    /// Override for tests; `nil` uses `ModelSkillsFileCodec.defaultFileURL()`.
    private let skillsFileURLOverride: URL?

    private var fileURL: URL {
        skillsFileURLOverride ?? ModelSkillsFileCodec.defaultFileURL()
    }

    init(skillsFileURL: URL? = nil) {
        self.skillsFileURLOverride = skillsFileURL
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return }
        do {
            ratings = try ModelSkillsFileCodec.decodeRatings(from: data)
        } catch {
            logger.warning("model-skills.json decode failed: \(error.localizedDescription)")
        }
    }

    private func save() {
        // Best-effort single backup (overwrite) before atomic main write — avoids copyItem "file exists" on .bak.
        if FileManager.default.fileExists(atPath: fileURL.path),
           let prior = try? Data(contentsOf: fileURL) {
            let backupURL = fileURL.appendingPathExtension("bak")
            try? prior.write(to: backupURL, options: .atomic)
        }
        do {
            let data = try ModelSkillsFileCodec.encodeRatings(ratings)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            logger.error("model-skills.json save failed: \(error.localizedDescription)")
        }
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

// MARK: - DecisionRecord learning bridge (Phase E Slice 1)

extension ModelLearningService {
    /// Consumes a persisted or finalized `DecisionRecord` and updates **only** per-step-type `qualityScores`
    /// via the same 0.7/0.3 EMA used for quality in `recordOutcome`. Does **not** mutate success/failure
    /// counts, `avgQuality`, `taskTypeScores`, or coachability — those remain owned by `recordOutcome` /
    /// `FallbackChainExecutor` to avoid double-counting binary outcomes.
    ///
    /// **Valid learning signal (at least one required):**
    /// - `qualityGrade`: exactly `pass`, `marginal`, or `fail` (case-insensitive); other strings ignored.
    /// - `refinementScore`: in 0...1.
    /// - `verifierOutcome`: `passed`, `failed`, or `ambiguous` (`skipped` = no verifier judgment).
    ///
    /// **Skipped (no update):** invalid/unknown provider, empty model id, `agent_scheduler` initiator,
    /// `executionOutcome == .cancelled`, or no valid signal above.
    ///
    /// A record id is deduped only **after** those gates pass, so an incomplete trace does not block
    /// a later learning update for the same id (same bounded slice: callers should pass finalized records).
    func consumeDecisionRecord(_ record: DecisionRecord) {
        lock.lock()
        defer { lock.unlock() }

        if consumedDecisionRecordIDs.contains(record.id) {
            logger.debug("consumeDecisionRecord: skip duplicate record id \(record.id.uuidString)")
            return
        }

        let providerKey = record.chosenProvider.lowercased()
        let skipProviders: Set<String> = ["skill", "policy-engine", "task_scorer", "unknown"]
        if skipProviders.contains(providerKey) { return }
        if record.initiator == "agent_scheduler" { return }
        guard let provider = LLMProvider(rawValue: providerKey) else { return }

        let modelTrimmed = record.chosenModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelTrimmed.isEmpty else { return }
        if record.executionOutcome == .cancelled { return }

        let gradeRaw = record.qualityGrade?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hasKnownGrade = gradeRaw == "pass" || gradeRaw == "marginal" || gradeRaw == "fail"
        let hasRefinement = record.refinementScore.map { (0.0 ... 1.0).contains($0) } ?? false
        let hasVerifierJudgment: Bool = {
            guard let v = record.verifierOutcome else { return false }
            switch v {
            case .passed, .failed, .ambiguous: return true
            case .skipped: return false
            }
        }()
        guard hasKnownGrade || hasRefinement || hasVerifierJudgment else { return }

        appendConsumedDecisionRecordID(record.id)

        let stepType = Self.stepTypeBucket(forInitiator: record.initiator)
        let key = "\(provider.rawValue):\(modelTrimmed)"
        var rating = ratings[key] ?? EnrichedModelRating()

        if hasKnownGrade, let g = gradeRaw {
            let gradeValue: Double
            switch g {
            case "pass": gradeValue = 1.0
            case "marginal": gradeValue = 0.5
            case "fail": gradeValue = 0.0
            default: return
            }
            applyQualityEMA(to: &rating, stepType: stepType, sample: gradeValue)
        }

        if let v = record.verifierOutcome {
            let verdictValue: Double?
            switch v {
            case .passed: verdictValue = 1.0
            case .failed: verdictValue = 0.0
            case .ambiguous: verdictValue = 0.5
            case .skipped: verdictValue = nil
            }
            if let verdictValue {
                applyQualityEMA(to: &rating, stepType: stepType, sample: verdictValue)
            }
        }

        if let score = record.refinementScore, score >= 0, score <= 1 {
            applyQualityEMA(to: &rating, stepType: stepType, sample: score)
        }

        ratings[key] = rating
        save()
    }

    private func appendConsumedDecisionRecordID(_ id: UUID) {
        consumedDecisionRecordIDs.append(id)
        if consumedDecisionRecordIDs.count > maxConsumedDecisionRecordIDs {
            consumedDecisionRecordIDs.removeFirst(consumedDecisionRecordIDs.count - maxConsumedDecisionRecordIDs)
        }
    }

    private func applyQualityEMA(to rating: inout EnrichedModelRating, stepType: String, sample: Double) {
        let current = rating.qualityScores[stepType] ?? 0.5
        rating.qualityScores[stepType] = current * 0.7 + sample * 0.3
    }

    /// Single bucket for step-type learning until initiator→stepType mapping is unified (Phase E later).
    private static func stepTypeBucket(forInitiator initiator: String) -> String {
        switch initiator {
        case "task_intake":
            return "general"
        default:
            return "general"
        }
    }
}

// MARK: - OutcomeTracker learning bridge (Phase E Slice 4)

extension ModelLearningService {
    /// Consumes user outcome feedback from `OutcomeTracker` and updates per-step-type `qualityScores`
    /// via weighted EMA. Explicit user actions (weight 1.0) have stronger influence than passive
    /// inferences (weight 0.8). Does **not** mutate success/failure counts, `avgQuality`, or
    /// `taskTypeScores` — those remain owned by `recordOutcome` / `FallbackChainExecutor`.
    ///
    /// **Signal mapping (0.0-1.0 scale):**
    /// - `accepted` → 1.0 (strong positive)
    /// - `edited` → 0.6 (moderate positive)
    /// - `ignored` → 0.5 (neutral, low confidence)
    /// - `corrected` → 0.3 (negative)
    /// - `reopened` → 0.1 (strong negative)
    ///
    /// **Weighted EMA:** `new = current * (1 - alpha) + signal * alpha` where `alpha = 0.3 * weight`.
    /// This means explicit actions (weight 1.0) contribute 0.3 to EMA, passive (0.8) contribute 0.24.
    ///
    /// **Skipped (no update):** empty modelID, invalid provider:model format, or duplicate (taskID, signal).
    ///
    /// **Dedupe:** A (taskID, signal) combination is deduped only **after** gates pass, so incomplete
    /// records do not block later learning updates for the same task/signal.
    func consumeOutcomeFeedback(
        taskID: UUID,
        modelID: String,
        signal: OutcomeSignal,
        weight: Double = 1.0,
        pipelinePhase: String = ""
    ) {
        lock.lock()
        defer { lock.unlock() }

        let signalRaw = signal.rawValue
        let dedupeKey = (taskID: taskID, signal: signalRaw)
        if consumedOutcomeKeys.contains(where: { $0.taskID == dedupeKey.taskID && $0.signal == dedupeKey.signal }) {
            logger.debug("consumeOutcomeFeedback: skip duplicate (taskID: \(taskID.uuidString), signal: \(signalRaw))")
            return
        }

        let modelTrimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelTrimmed.isEmpty else { return }

        // Parse "provider:model" format (e.g., "ollama:gemma3:12b")
        let parts = modelTrimmed.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else {
            logger.debug("consumeOutcomeFeedback: invalid modelID format '\(modelTrimmed)' (expected 'provider:model')")
            return
        }
        let providerKey = String(parts[0]).lowercased()
        let modelName = String(parts[1])

        guard let provider = LLMProvider(rawValue: providerKey) else {
            logger.debug("consumeOutcomeFeedback: unknown provider '\(providerKey)'")
            return
        }

        // Map OutcomeSignal to 0.0-1.0 quality score
        let qualityValue: Double
        switch signal {
        case .accepted: qualityValue = 1.0
        case .edited: qualityValue = 0.6
        case .ignored: qualityValue = 0.5
        case .corrected: qualityValue = 0.3
        case .reopened: qualityValue = 0.1
        }

        // Use pipelinePhase as stepType if available, otherwise "general"
        let stepType = pipelinePhase.isEmpty ? "general" : pipelinePhase

        appendConsumedOutcomeKey(dedupeKey)

        let key = "\(provider.rawValue):\(modelName)"
        var rating = ratings[key] ?? EnrichedModelRating()

        // Weighted EMA: alpha = 0.3 * weight (so explicit=0.3, passive=0.24)
        let alpha = 0.3 * max(0.0, min(1.0, weight))
        let current = rating.qualityScores[stepType] ?? 0.5
        rating.qualityScores[stepType] = current * (1.0 - alpha) + qualityValue * alpha

        ratings[key] = rating
        save()
    }

    private func appendConsumedOutcomeKey(_ key: (taskID: UUID, signal: String)) {
        consumedOutcomeKeys.append(key)
        if consumedOutcomeKeys.count > maxConsumedOutcomeKeys {
            consumedOutcomeKeys.removeFirst(consumedOutcomeKeys.count - maxConsumedOutcomeKeys)
        }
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
