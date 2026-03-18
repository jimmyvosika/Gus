import Foundation
import os

/// Empirically tests how well each available AI model embodies each personality role.
///
/// Runs the N×M matrix of (personality × model) pairs using a standardized test prompt,
/// then has a judge model score each response (1-10). Results are persisted and used
/// by CouncilOrchestrator for smarter model selection.
///
/// Inspired by the Arena per-model personality scoring system.
@Observable
final class PersonalityCalibrationEngine: @unchecked Sendable {

    // MARK: - Dependencies

    private let personalityRegistry: PersonalityRegistry
    private let modelRouter: ModelRouter
    private let logger = Logger(subsystem: "com.gus", category: "PersonalityCalibration")

    // MARK: - State

    var isRunning: Bool = false
    var progress: CalibrationProgress = CalibrationProgress()
    private(set) var scores: [CalibrationScore] = []

    // MARK: - Constants

    /// Domain-appropriate test prompt. Open-ended enough for any personality to shine,
    /// with real constraints (3 people, 6 weeks, macOS) to test specificity.
    private static let testPrompt = """
    A startup is building a macOS productivity app that uses AI agents to automate \
    developer workflows. The app runs multiple AI models locally and via cloud APIs. \
    The team of 3 needs to ship a beta in 6 weeks. Analyze this situation from your perspective.
    """

    /// Judge system prompt template — evaluates how well a model embodied a personality.
    private static func judgeSystemPrompt(for personality: AgentPersonality) -> String {
        """
        You evaluate how well an AI model embodied a specific personality role.

        Personality: \(personality.name)
        Category: \(personality.category.label)
        Thinking style: \(personality.thinkingStyle)
        Priorities: \(personality.priorities.joined(separator: ", "))

        Rate the response 1-10 on how well it matches this personality's style, priorities, and expected output format.
        1-3: Poor match, generic response ignoring the personality
        4-6: Partial match, some personality traits visible
        7-10: Strong match, clearly embodies the personality

        Output ONLY a JSON object: {"score": N, "reason": "brief explanation"}
        """
    }

    // MARK: - Init

    init(personalityRegistry: PersonalityRegistry, modelRouter: ModelRouter) {
        self.personalityRegistry = personalityRegistry
        self.modelRouter = modelRouter
        loadScores()
    }

    // MARK: - Calibrate All

    /// Runs the full N×M calibration matrix. Sequential to avoid overwhelming local models.
    @MainActor
    func calibrateAll() async {
        guard !isRunning else {
            logger.warning("Calibration already running — ignoring duplicate request")
            return
        }

        isRunning = true
        let personalities = personalityRegistry.enabledPersonalities
        let models = await modelRouter.availableModels()

        guard !personalities.isEmpty, !models.isEmpty else {
            logger.warning("No personalities (\(personalities.count)) or models (\(models.count)) available for calibration")
            isRunning = false
            return
        }

        // Pick judge model: prefer cloud premium, exclude from testing pool
        let judgeModel = pickJudgeModel(from: models)
        let testModels = models.filter { modelKey(for: $0) != modelKey(for: judgeModel) }

        let total = personalities.count * testModels.count
        progress = CalibrationProgress(completed: 0, total: total, errors: 0, startedAt: Date())
        logger.info("Starting calibration: \(personalities.count) personalities × \(testModels.count) models = \(total) pairs (judge: \(judgeModel.provider.rawValue):\(judgeModel.model))")

        for personality in personalities {
            for model in testModels {
                let result = await calibratePair(personality: personality, model: model, judge: judgeModel)
                if let result {
                    upsertScore(result)
                } else {
                    progress.errors += 1
                }
                progress.completed += 1
            }
        }

        // Update bestModelID on each personality
        updateBestModelIDs()

        saveScores()
        isRunning = false
        logger.info("Calibration complete: \(self.progress.completed)/\(self.progress.total) pairs, \(self.progress.errors) errors")
    }

    // MARK: - Single Pair Calibration

    /// Tests one (personality, model) pair: generate → judge → parse → return.
    private func calibratePair(
        personality: AgentPersonality,
        model: ModelRouter.ModelOption,
        judge: ModelRouter.ModelOption
    ) async -> CalibrationScore? {
        let key = modelKey(for: model)

        // Step 1: Generate test response using personality's system prompt
        let testResponse: String
        do {
            let result = try await modelRouter.execute(
                prompt: Self.testPrompt,
                stepType: .analysis,
                preferredProvider: model.provider,
                preferredModel: model.model,
                label: "calibrate-\(personality.id)",
                skipQualityGate: true
            )
            testResponse = String(result.output.prefix(5000))
        } catch {
            logger.warning("Calibration generate failed for \(personality.id) on \(key): \(error.localizedDescription)")
            return nil
        }

        // Step 2: Judge the response
        let judgePrompt = "Response to evaluate:\n\n\(String(testResponse.prefix(2000)))"
        let judgeText: String
        do {
            let result = try await modelRouter.execute(
                prompt: judgePrompt,
                stepType: .analysis,
                preferredProvider: judge.provider,
                preferredModel: judge.model,
                label: "calibrate-judge",
                skipQualityGate: true
            )
            judgeText = String(result.output.prefix(2000))
        } catch {
            logger.warning("Calibration judge failed for \(personality.id) on \(key): \(error.localizedDescription)")
            return nil
        }

        // Step 3: Parse score with fallback
        let score = parseJudgeScore(from: judgeText)

        logger.info("Calibrated \(personality.id) on \(key): \(score)/10")

        return CalibrationScore(
            id: UUID(),
            personalityID: personality.id,
            modelID: key,
            score: score,
            testResponse: testResponse,
            judgeResponse: judgeText,
            testedAt: Date()
        )
    }

    // MARK: - Score Parsing

    /// Parse the judge's JSON response with regex fallback. Default to 5 if all parsing fails.
    private func parseJudgeScore(from text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Try JSON parse first
        if let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let score = json["score"] as? Int, (1...10).contains(score) {
            return score
        }

        // Regex fallback for malformed JSON or markdown-wrapped JSON
        if let range = trimmed.range(of: #""score"\s*:\s*(\d+)"#, options: .regularExpression),
           let digitRange = trimmed[range].range(of: #"\d+"#, options: .regularExpression) {
            if let score = Int(trimmed[digitRange]), (1...10).contains(score) {
                return score
            }
        }

        // Default to middle if all parsing fails
        logger.warning("Failed to parse judge score, defaulting to 5. Text: \(String(trimmed.prefix(200)))")
        return 5
    }

    // MARK: - Judge Model Selection

    /// Pick the best available model to serve as judge. Prefers cloud premium for judgment quality.
    private func pickJudgeModel(from models: [ModelRouter.ModelOption]) -> ModelRouter.ModelOption {
        // Prefer Claude > OpenAI > Grok > Gemini > best local
        let preferred: [LLMProvider] = [.claude, .openai, .grok, .gemini]
        for provider in preferred {
            if let model = models.first(where: { $0.provider == provider }) {
                return model
            }
        }
        // Fall back to highest-capability local model
        return models
            .filter { $0.tier == .local }
            .max(by: { $0.capabilityScore < $1.capabilityScore })
            ?? models[0]
    }

    // MARK: - Query

    /// Returns the best available model for a personality based on calibration scores.
    /// When `availableModels` is provided, only returns a model that's currently available.
    /// When nil, constructs a ModelOption from the top score's model ID.
    func bestModel(for personalityID: String, availableModels: [ModelRouter.ModelOption]? = nil) -> ModelRouter.ModelOption? {
        let personalityScores = scores
            .filter { $0.personalityID == personalityID && $0.score >= 5 }
            .sorted { $0.score > $1.score }

        guard !personalityScores.isEmpty else { return nil }

        // If we have a list of currently available models, find the best one that's actually available
        if let available = availableModels {
            let availableKeys = Set(available.map { modelKey(for: $0) })
            if let bestAvailable = personalityScores.first(where: { availableKeys.contains($0.modelID) }) {
                return available.first { modelKey(for: $0) == bestAvailable.modelID }
            }
            return nil
        }

        // Without availability list, construct from top score's modelID ("provider:model")
        if let topScore = personalityScores.first {
            return modelOptionFromKey(topScore.modelID)
        }
        return nil
    }

    /// Parse a "provider:model" key back into a ModelOption.
    private func modelOptionFromKey(_ key: String) -> ModelRouter.ModelOption? {
        let parts = key.split(separator: ":", maxSplits: 1)
        guard parts.count == 2,
              let provider = LLMProvider(rawValue: String(parts[0])) else { return nil }
        let model = String(parts[1])
        let tier: ModelRouter.ModelTier
        switch provider {
        case .ollama, .bitnet: tier = .local
        case .gemini: tier = .cloudCheap
        default: tier = .cloudPremium
        }
        return ModelRouter.ModelOption(provider: provider, model: model, apiKey: "", tier: tier, capabilityScore: 0.8)
    }

    /// Returns all scores for a given personality, sorted by score descending.
    func scores(for personalityID: String) -> [CalibrationScore] {
        scores
            .filter { $0.personalityID == personalityID }
            .sorted { $0.score > $1.score }
    }

    /// Returns the score for a specific (personality, model) pair.
    func score(personalityID: String, modelID: String) -> CalibrationScore? {
        scores.first { $0.personalityID == personalityID && $0.modelID == modelID }
    }

    /// Whether calibration data exists.
    var hasCalibrationData: Bool { !scores.isEmpty }

    /// When the last calibration was run.
    var lastCalibratedAt: Date? {
        scores.map(\.testedAt).max()
    }

    // MARK: - Upsert

    /// Replace existing score for the same (personality, model) pair, or append new.
    private func upsertScore(_ score: CalibrationScore) {
        if let idx = scores.firstIndex(where: { $0.pairKey == score.pairKey }) {
            scores[idx] = score
        } else {
            scores.append(score)
        }
    }

    // MARK: - Update bestModelID

    /// After calibration, set each personality's bestModelID to its highest-scoring model.
    private func updateBestModelIDs() {
        let grouped = Dictionary(grouping: scores, by: \.personalityID)
        for (personalityID, personalityScores) in grouped {
            if let best = personalityScores.max(by: { $0.score < $1.score }), best.score >= 5 {
                personalityRegistry.setBestModel(id: personalityID, modelID: best.modelID)
            }
        }
    }

    // MARK: - Helpers

    private func modelKey(for option: ModelRouter.ModelOption) -> String {
        "\(option.provider.rawValue):\(option.model)"
    }

    // MARK: - Persistence

    private var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("GUS")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        return gusDir.appendingPathComponent("personality-calibration.json")
    }

    private func loadScores() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        scores = (try? decoder.decode([CalibrationScore].self, from: data)) ?? []
        logger.info("Loaded \(self.scores.count) calibration scores")
    }

    private func saveScores() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(scores) else { return }
        try? data.write(to: storageURL, options: .atomic)
        logger.info("Saved \(self.scores.count) calibration scores")
    }
}
