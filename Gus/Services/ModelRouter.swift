import Foundation
import SwiftData
import os

/// Smart model router that classifies task steps and assigns the best available
/// AI model/provider for each one.
///
/// Uses a small local Ollama model as the "router brain" to classify step complexity,
/// then applies a decision matrix considering model capabilities, learned skill ratings,
/// and cost efficiency.
///
/// **Phase E Slice 2A:** `model-skills.json` is owned by `ModelLearningService` (single writer).
/// This router loads historical ratings through `ModelSkillsFileCodec` for the rare case
/// where `learningService` is nil (e.g. some tests). It does **not** write incompatible
/// `SkillRatings` envelopes to disk anymore.
@Observable
final class ModelRouter: @unchecked Sendable {
    private let ollamaService: OllamaService
    private let logger = Logger(subsystem: "com.gus", category: "ModelRouter")
    private let modelSkillsFileURLOverride: URL?
    private(set) var skillRatings: SkillRatings = SkillRatings()

    var healthTracker: ProviderHealthTracker?
    var qualityGate: QualityGate?
    var learningService: ModelLearningService?
    var bitNetService: BitNetService?
    var sanityChecker: ModelSanityChecker?
    /// Calibration engine — when set, bestModel() uses per-personality scores.
    var calibrationEngine: PersonalityCalibrationEngine?
    /// Active personality ID — set by pipeline to influence model selection.
    var activePersonalityID: String?
    private var _fallbackExecutor: FallbackChainExecutor?

    var fallbackExecutor: FallbackChainExecutor? {
        if let existing = _fallbackExecutor { return existing }
        guard let ht = healthTracker, let qg = qualityGate, let ls = learningService else { return nil }
        let executor = FallbackChainExecutor(healthTracker: ht, qualityGate: qg, learningService: ls)
        executor.ollamaService = ollamaService
        _fallbackExecutor = executor
        return executor
    }

    // MARK: - Types

    struct ModelOption {
        let provider: LLMProvider
        let model: String
        let apiKey: String        // empty for ollama
        let tier: ModelTier
        var capabilityScore: Double // 0.0–1.0
    }

    enum ModelTier: String, Sendable {
        case local          // Ollama models
        case cloudCheap     // Gemini (fast, free/cheap)
        case cloudPremium   // OpenAI, Grok, Claude
    }

    enum StepType: String, Codable, CaseIterable, Sendable {
        case code, writing, analysis, data, simple
    }

    enum StepComplexity: String, Codable, Sendable {
        case low, medium, high
    }

    struct StepClassification: Sendable {
        let stepNumber: Int
        let type: StepType
        let complexity: StepComplexity
    }

    struct SkillRatings: Codable, Sendable {
        var ratings: [String: ModelRating] = [:]
    }

    struct ModelRating: Codable, Sendable {
        var successCount: Int = 0
        var failureCount: Int = 0
        var avgQuality: Double = 0.5
        var taskTypeScores: [String: Double] = [:]

        init() {}

        /// Maps slim persisted rows from `ModelSkillsFileCodec` / `EnrichedModelRating`.
        fileprivate init(enriched: ModelLearningService.EnrichedModelRating) {
            self.init()
            successCount = enriched.successCount
            failureCount = enriched.failureCount
            avgQuality = enriched.avgQuality
            taskTypeScores = enriched.taskTypeScores
        }
    }

    // MARK: - Init

    init(ollamaService: OllamaService, modelSkillsFileURL: URL? = nil) {
        self.ollamaService = ollamaService
        self.modelSkillsFileURLOverride = modelSkillsFileURL
        loadRatings()
    }

    // MARK: - Persistence (read-only on disk; writes go through ModelLearningService)

    private var skillRatingsURL: URL {
        modelSkillsFileURLOverride ?? ModelSkillsFileCodec.defaultFileURL()
    }

    private func loadRatings() {
        guard let data = try? Data(contentsOf: skillRatingsURL), !data.isEmpty else { return }
        guard let map = try? ModelSkillsFileCodec.decodeRatings(from: data) else { return }
        skillRatings = SkillRatings(ratings: Dictionary(uniqueKeysWithValues: map.map { key, enriched in
            (key, ModelRating(enriched: enriched))
        }))
    }

    // MARK: - Model Discovery

    /// Returns all available models (local + cloud) sorted by capability score.
    func availableModels() async -> [ModelOption] {
        var models: [ModelOption] = []

        // 1. Local Ollama models
        if !ollamaService.isRunning {
            await ollamaService.checkStatus()
        }
        if ollamaService.isRunning {
            for installed in ollamaService.installedModels {
                // Skip quarantined models
                if let checker = sanityChecker, checker.isQuarantined(installed.name) {
                    continue
                }
                let baseScore: Double
                if let catalogEntry = ModelCatalogEntry.catalog.first(where: { installed.name.hasPrefix($0.id) }) {
                    switch catalogEntry.tier {
                    case .good: baseScore = 0.3
                    case .better: baseScore = 0.5
                    case .best: baseScore = 0.7
                    }
                } else {
                    // Unknown model — estimate from size
                    baseScore = installed.sizeGB > 4.0 ? 0.7 : (installed.sizeGB > 2.0 ? 0.5 : 0.3)
                }
                models.append(ModelOption(
                    provider: .ollama, model: installed.name, apiKey: "", tier: .local,
                    capabilityScore: baseScore
                ))
            }
        }

        // 1b. BitNet local models
        if let bitnet = bitNetService, case .installed = bitnet.installState {
            for installed in bitnet.installedModels {
                models.append(ModelOption(
                    provider: .bitnet, model: installed.id, apiKey: "", tier: .local,
                    capabilityScore: 0.3
                ))
            }
        }

        // 2. Cloud providers with API keys
        let cloudProviders: [(LLMProvider, KeychainHelper.Key, ModelTier)] = [
            (.gemini, .geminiAPIKey, .cloudCheap),
            (.openai, .openaiAPIKey, .cloudPremium),
            (.grok, .grokAPIKey, .cloudPremium),
        ]
        // Also check Claude
        if let key = KeychainHelper.load(key: .claudeAPIKey), !key.isEmpty {
            models.append(ModelOption(
                provider: .claude, model: LLMProvider.claude.defaultModel, apiKey: key,
                tier: .cloudPremium, capabilityScore: 0.95
            ))
        }
        for (provider, keychainKey, tier) in cloudProviders {
            if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                let baseScore: Double = tier == .cloudPremium ? 0.9 : 0.6
                models.append(ModelOption(
                    provider: provider, model: provider.defaultModel, apiKey: key,
                    tier: tier, capabilityScore: baseScore
                ))
            }
        }

        // 3. Adjust scores using learned skill ratings
        for i in models.indices {
            let key = "\(models[i].provider.rawValue):\(models[i].model)"
            if let ls = learningService {
                let quality = ls.qualityScore(provider: models[i].provider, model: models[i].model, stepType: "general")
                let adjustment = (quality - 0.5) * 0.2
                models[i].capabilityScore = min(1.0, max(0.1, models[i].capabilityScore + adjustment))
            } else if let rating = skillRatings.ratings[key] {
                let adjustment = (rating.avgQuality - 0.5) * 0.2
                models[i].capabilityScore = min(1.0, max(0.1, models[i].capabilityScore + adjustment))
            }
        }

        return models.sorted { $0.capabilityScore > $1.capabilityScore }
    }

    // MARK: - Task Classification

    /// Classify each step's type and complexity using a fast local model.
    func classifySteps(_ steps: [AgentStep]) async -> [StepClassification] {
        let defaultClassifications = steps.map {
            StepClassification(stepNumber: $0.stepNumber, type: .simple, complexity: .medium)
        }
        guard ollamaService.isRunning, !ollamaService.installedModels.isEmpty else {
            return defaultClassifications
        }

        // Pick smallest installed model as router
        let preferredRouters = ["llama3.2:1b", "phi4-mini", "gemma3:4b"]
        let routerModel = preferredRouters.first { name in
            ollamaService.installedModels.contains { $0.name.hasPrefix(name) }
        } ?? ollamaService.installedModels
            .sorted { $0.size < $1.size }
            .first?.name

        guard let model = routerModel else { return defaultClassifications }

        // Build compact prompt
        let stepList = steps.map { step in
            "\(step.stepNumber). \(step.title): \(String(step.instruction.prefix(100)))"
        }.joined(separator: "\n")

        let prompt = """
        Classify each task step. Return ONLY a JSON array, no other text.
        Types: code, writing, analysis, data, simple
        Complexity: low, medium, high

        Steps:
        \(stepList)

        JSON:
        """

        do {
            let result = try await withTimeout(seconds: 30) {
                try await self.ollamaService.generate(model: model, prompt: prompt)
            }

            // Parse JSON response
            let cleaned = result.response
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let data = cleaned.data(using: .utf8),
                  let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                logger.warning("Failed to parse classification response")
                return defaultClassifications
            }

            return steps.map { step in
                let match = array.first { ($0["step"] as? Int) == step.stepNumber }
                let typeStr = match?["type"] as? String ?? "simple"
                let complexityStr = match?["complexity"] as? String ?? "medium"
                return StepClassification(
                    stepNumber: step.stepNumber,
                    type: StepType(rawValue: typeStr) ?? .simple,
                    complexity: StepComplexity(rawValue: complexityStr) ?? .medium
                )
            }
        } catch {
            logger.warning("Classification failed: \(error.localizedDescription)")
            return defaultClassifications
        }
    }

    // MARK: - Provider Assignment

    /// Assigns the best provider and model to each step based on classification and available models.
    func assignProviders(steps: [AgentStep], taskScope: TaskScope, modelContext: ModelContext, personalityID: String? = nil) async {
        let models = await availableModels()
        guard !models.isEmpty else {
            logger.info("No models available — steps will use default provider chain")
            return
        }

        let classifications = await classifySteps(steps)

        for step in steps {
            let classification = classifications.first { $0.stepNumber == step.stepNumber }
                ?? StepClassification(stepNumber: step.stepNumber, type: .simple, complexity: .medium)

            if let best = bestModel(for: classification, from: models, personalityID: personalityID) {
                step.providerRaw = best.provider.rawValue
                step.model = best.model
                logger.info("Step \(step.stepNumber) '\(step.title)' → \(best.provider.rawValue):\(best.model) (type=\(classification.type.rawValue), complexity=\(classification.complexity.rawValue), score=\(String(format: "%.2f", best.capabilityScore)))")
            }
        }

        try? modelContext.save()
    }

    /// Execute a prompt with automatic fallback, quality gating, and retry.
    /// This is the main entry point for all LLM calls going through the router.
    func execute(
        prompt: String,
        stepType: StepType = .simple,
        preferredProvider: LLMProvider? = nil,
        preferredModel: String? = nil,
        label: String = "router",
        skipQualityGate: Bool = false
    ) async throws -> FallbackChainExecutor.CallResult {
        guard let executor = fallbackExecutor else {
            // Fallback: direct call without quality gating
            let providers = AgentPipeline.resolveProviders()
            guard let first = providers.first else {
                throw FallbackChainExecutor.CallError.noProvidersAvailable
            }
            let result = try await APIProviderExecutor.execute(
                provider: first.provider, prompt: prompt, model: nil,
                apiKey: first.apiKey, outputPath: "", outputFormat: .plain, label: label
            )
            return FallbackChainExecutor.CallResult(
                output: result.output, provider: first.provider,
                model: first.provider.defaultModel, usage: result.usage,
                qualityGrade: .pass, didRetry: false, retryImproved: false, attemptCount: 1
            )
        }

        var preferred: (provider: LLMProvider, model: String, apiKey: String)?
        if let prov = preferredProvider {
            let apiKey: String
            if prov == .ollama || prov == .bitnet {
                apiKey = ""
            } else if let keychainKey = prov.apiKeychainKey, let key = KeychainHelper.load(key: keychainKey) {
                apiKey = key
            } else {
                apiKey = ""
            }
            preferred = (prov, preferredModel ?? prov.defaultModel, apiKey)
        }

        return try await executor.execute(
            prompt: prompt, stepType: stepType, preferred: preferred,
            label: label, skipQualityGate: skipQualityGate
        )
    }

    // MARK: - Routing skill reads (Brain Unification — learning / routing alignment)

    /// Same cutoff as legacy `taskTypeScores > 0.8` for the step-type “skilled” branch.
    /// When `learningService` is set, strength comes from `qualityScore` (live `qualityScores[stepType]` with `avgQuality` fallback — see `ModelLearningService.qualityScore`).
    private static let skilledRoutingThreshold: Double = 0.8

    /// Step-type routing strength: **live** `ModelLearningService` when attached, else in-memory `skillRatings` (init snapshot / legacy `recordOutcome`).
    private func routingSkillExceedsSkilledThreshold(provider: LLMProvider, model: String, stepType: String) -> Bool {
        if let ls = learningService {
            return ls.qualityScore(provider: provider, model: model, stepType: stepType) > Self.skilledRoutingThreshold
        }
        let key = "\(provider.rawValue):\(model)"
        return legacyTaskTypeSkillExceedsThreshold(modelKey: key, stepType: stepType)
    }

    /// `hasSkillRating(for:)` uses `provider:model` keys; parse and delegate to MLS or legacy map.
    private func routingSkillExceedsSkilledThreshold(modelKey: String, stepType: String) -> Bool {
        if let ls = learningService {
            let parts = modelKey.split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                  let provider = LLMProvider(rawValue: String(parts[0]).lowercased()) else {
                return legacyTaskTypeSkillExceedsThreshold(modelKey: modelKey, stepType: stepType)
            }
            let modelName = String(parts[1])
            return ls.qualityScore(provider: provider, model: modelName, stepType: stepType) > Self.skilledRoutingThreshold
        }
        return legacyTaskTypeSkillExceedsThreshold(modelKey: modelKey, stepType: stepType)
    }

    private func legacyTaskTypeSkillExceedsThreshold(modelKey: String, stepType: String) -> Bool {
        (skillRatings.ratings[modelKey]?.taskTypeScores[stepType] ?? 0) > Self.skilledRoutingThreshold
    }

    /// Returns preferred provider tiers for each step type.
    /// Writing/analysis benefit from premium models; data/simple can use cheaper ones.
    private func preferredTiers(for stepType: StepType) -> [ModelTier] {
        switch stepType {
        case .writing:  return [.cloudPremium, .cloudCheap, .local]
        case .analysis: return [.cloudPremium, .cloudCheap, .local]
        case .code:     return [.cloudPremium, .cloudCheap, .local]
        case .data:     return [.cloudCheap, .local, .cloudPremium]
        case .simple:   return [.cloudCheap, .local, .cloudPremium]
        }
    }

    /// Select best model for a step classification (public API for ModelOrchestrator integration).
    /// Checks calibration scores first, then learned skill ratings, then step-type tier preferences.
    func bestModelForClassification(
        classification: StepClassification,
        from models: [ModelOption],
        personalityID: String? = nil
    ) -> ModelOption? {
        return bestModel(for: classification, from: models, personalityID: personalityID)
    }
    
    /// Whether routing treats this model as “skilled” for the step type (for trace / orchestrator reasoning).
    /// When `learningService` is set, uses live `qualityScore`; otherwise legacy `skillRatings.taskTypeScores`.
    func hasSkillRating(for modelKey: String, stepType: String) -> Bool {
        routingSkillExceedsSkilledThreshold(modelKey: modelKey, stepType: stepType)
    }
    
    /// Pick the best model for a given classification.
    /// Checks calibration scores first, then learned skill ratings, then step-type tier preferences.
    private func bestModel(
        for classification: StepClassification,
        from models: [ModelOption],
        personalityID: String? = nil
    ) -> ModelOption? {
        // 1. Calibration-aware: if we have scores for this personality, use the best-calibrated model
        if let pid = personalityID ?? activePersonalityID,
           let calibration = calibrationEngine,
           let best = calibration.bestModel(for: pid, availableModels: models) {
            logger.info("Calibration pick for \(pid): \(best.provider.rawValue):\(best.model)")
            return best
        }

        // 2. Check learned skill for this step type (live MLS when available — avoids stale skillRatings)
        let typeKey = classification.type.rawValue
        let skilled = models.filter { m in
            routingSkillExceedsSkilledThreshold(provider: m.provider, model: m.model, stepType: typeKey)
        }
        if let best = skilled.max(by: { $0.capabilityScore < $1.capabilityScore }) {
            return best
        }

        // 3. Step-type-aware tier preferences (replaces old "always cloudCheap for medium")
        let tierOrder = preferredTiers(for: classification.type)

        switch classification.complexity {
        case .low:
            // Try local first for cost savings
            let localModels = models.filter { $0.tier == .local }
            let minScore: Double = (classification.type == .simple || classification.type == .data) ? 0.3 : 0.5
            if let local = localModels.first(where: { $0.capabilityScore >= minScore }) {
                return local
            }
            for tier in tierOrder {
                if let match = models.first(where: { $0.tier == tier }) { return match }
            }
            return models.first

        case .medium:
            // Use step-type tier preferences instead of always cloudCheap
            for tier in tierOrder {
                if let match = models.first(where: { $0.tier == tier }) { return match }
            }
            return models.max(by: { $0.capabilityScore < $1.capabilityScore })

        case .high:
            return models.first { $0.tier == .cloudPremium }
                ?? models.max(by: { $0.capabilityScore < $1.capabilityScore })
        }
    }

    // MARK: - Learning

    /// Record the outcome of a step execution to improve future routing.
    /// Optional stepVerifierVerdict and refinementScore feed into quality learning when learningService is set.
    func recordOutcome(
        stepProvider: LLMProvider,
        stepModel: String,
        taskType: String,
        succeeded: Bool,
        qualityGrade: QualityGate.QualityGrade? = nil,
        stepVerifierVerdict: String? = nil,
        refinementScore: Double? = nil,
        didRetry: Bool = false,
        retryImproved: Bool = false,
        costCents: Double = 0,
        totalTokens: Int = 0
    ) {
        // Delegate to ModelLearningService if available
        if let ls = learningService {
            ls.recordOutcome(
                provider: stepProvider, model: stepModel, stepType: taskType,
                succeeded: succeeded, qualityGrade: qualityGrade,
                stepVerifierVerdict: stepVerifierVerdict,
                refinementScore: refinementScore,
                didRetry: didRetry, retryImproved: retryImproved,
                costCents: costCents, totalTokens: totalTokens
            )
            return
        }

        // Legacy in-memory fallback when no `ModelLearningService` (e.g. isolated tests).
        // Intentionally does not write `model-skills.json` — only `ModelLearningService` may persist.
        let key = "\(stepProvider.rawValue):\(stepModel)"
        var rating = skillRatings.ratings[key] ?? ModelRating()
        if succeeded { rating.successCount += 1 } else { rating.failureCount += 1 }
        let newValue: Double = succeeded ? 1.0 : 0.0
        rating.avgQuality = rating.avgQuality * 0.7 + newValue * 0.3
        let currentTypeScore = rating.taskTypeScores[taskType] ?? 0.5
        rating.taskTypeScores[taskType] = currentTypeScore * 0.7 + newValue * 0.3
        skillRatings.ratings[key] = rating
    }

    // MARK: - Helpers

    /// Run an async operation with a timeout.
    private func withTimeout<T: Sendable>(seconds: TimeInterval, operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw CancellationError()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}
