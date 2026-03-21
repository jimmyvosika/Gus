import Foundation
import os

/// Orchestrates LLM calls with automatic fallback, quality gating, and retry logic.
/// Replaces the manual `for entry in availableProviders` loops in AgentPipeline.
final class FallbackChainExecutor: @unchecked Sendable {
    /// Hard cap on structured same-model quality retries per chain entry: initial `-retry` plus at most one coachability `-retry2`.
    static let maxStructuredQualityRetriesPerEntry = 2

    private let logger = Logger(subsystem: "com.gus", category: "FallbackChain")
    private let healthTracker: ProviderHealthTracker
    private let qualityGate: QualityGate
    private let learningService: ModelLearningService
    /// When set, local Ollama models are included in the fallback chain.
    var ollamaService: OllamaService?

    struct CallResult: Sendable {
        let output: String
        let provider: LLMProvider
        let model: String
        let usage: APIProviderExecutor.TokenUsage
        let qualityGrade: QualityGate.QualityGrade
        let didRetry: Bool
        let retryImproved: Bool
        let attemptCount: Int
    }

    enum CallError: LocalizedError, Sendable {
        case noProvidersAvailable
        case allProvidersFailed(lastError: String)

        var errorDescription: String? {
            switch self {
            case .noProvidersAvailable: "No LLM providers available (no API keys configured and no local models running)"
            case .allProvidersFailed(let err): "All providers failed. Last error: \(err)"
            }
        }
    }

    init(healthTracker: ProviderHealthTracker, qualityGate: QualityGate, learningService: ModelLearningService) {
        self.healthTracker = healthTracker
        self.qualityGate = qualityGate
        self.learningService = learningService
    }
}

// MARK: - Build Chain

extension FallbackChainExecutor {
    struct ChainEntry: Sendable {
        let provider: LLMProvider
        let model: String
        let apiKey: String
        let tier: ModelRouter.ModelTier
    }

    private static func tierFor(_ provider: LLMProvider) -> ModelRouter.ModelTier {
        switch provider {
        case .ollama, .bitnet: return .local
        case .gemini: return .cloudCheap
        default: return .cloudPremium
        }
    }

    /// Build an ordered fallback chain starting from the preferred provider.
    /// Skips dead providers.
    ///
    /// Default behavior: **local models first** for all step types. Cloud APIs are escalation only.
    /// Set `forceCloud = true` for steps that genuinely need cloud access (current events, web research).
    func buildChain(
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        stepType: ModelRouter.StepType = .simple,
        forceCloud: Bool = false,
        localOnly: Bool = false
    ) -> [ChainEntry] {
        var chain: [ChainEntry] = []
        var seen: Set<String> = []  // "provider:model" dedup

        // Helper to add if not duplicate and not dead
        func tryAdd(provider: LLMProvider, model: String?, apiKey: String, tier: ModelRouter.ModelTier) {
            let effectiveModel = model ?? provider.defaultModel
            let key = "\(provider.rawValue):\(effectiveModel)"
            guard !seen.contains(key) else { return }
            guard healthTracker.healthState(for: provider) != .dead else {
                logger.info("Skipping \(provider.rawValue) — marked dead")
                return
            }
            seen.insert(key)
            chain.append(ChainEntry(provider: provider, model: effectiveModel, apiKey: apiKey, tier: tier))
        }

        // 1. Preferred provider first (personality-calibrated model or explicit assignment)
        if let pref = preferred {
            tryAdd(provider: pref.provider, model: pref.model, apiKey: pref.apiKey,
                   tier: Self.tierFor(pref.provider))
        }

        // Helper: add all running Ollama models (free, local)
        func addOllamaModels() {
            if let ollama = ollamaService, ollama.isRunning {
                for installed in ollama.installedModels {
                    tryAdd(provider: .ollama, model: installed.name, apiKey: "", tier: .local)
                }
            }
        }

        // Helper: add cloud providers in cost order
        func addCloudProviders() {
            for (provider, keychainKey) in [
                (LLMProvider.gemini, KeychainHelper.Key.geminiAPIKey),
                (.openai, .openaiAPIKey),
                (.grok, .grokAPIKey),
            ] {
                if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                    tryAdd(provider: provider, model: nil, apiKey: key, tier: Self.tierFor(provider))
                }
            }
        }

        // 2. Build chain: local models are the primary workers.
        //    Cloud APIs are escalation only — unless forceCloud is set.
        //    localOnly restricts to Ollama only — no cloud providers at all.
        if localOnly {
            // Local models only — no cloud providers at all
            addOllamaModels()
        } else if forceCloud {
            // Step genuinely needs cloud (current events, web research, etc.)
            // Cloud first, local as last resort
            addCloudProviders()
            addOllamaModels()
        } else {
            // Default: local team handles it. Cloud is fallback if local fails.
            addOllamaModels()
            addCloudProviders()
        }

        // Claude always last — most expensive (skip if localOnly)
        if !localOnly, let key = KeychainHelper.load(key: .claudeAPIKey), !key.isEmpty {
            tryAdd(provider: .claude, model: nil, apiKey: key, tier: .cloudPremium)
        }

        return chain
    }
}

// MARK: - Execute

extension FallbackChainExecutor {
    /// Execute a prompt with automatic fallback, quality gating, and retry.
    ///
    /// Flow: try provider → grade quality → if poor, retry same model with better prompt
    /// → optionally **one** extra same-model quality retry when `ModelLearningService.shouldRetryBeforeEscalating` is true (coachability; max **two** quality retries per chain entry)
    /// → if still poor, escalate to next provider in chain.
    ///
    /// Coachability branch: trades +1 LLM call + 1 grade on some failure paths for models that historically improve after retries; cold models (default coachability 0.5) skip it.
    func execute(
        prompt: String,
        stepType: ModelRouter.StepType = .simple,
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        label: String = "fallback",
        skipQualityGate: Bool = false,
        forceCloud: Bool = false,
        localOnly: Bool = false
    ) async throws -> CallResult {
        let chain = buildChain(preferred: preferred, stepType: stepType, forceCloud: forceCloud, localOnly: localOnly)

        guard !chain.isEmpty else {
            throw CallError.noProvidersAvailable
        }

        var lastError = ""
        var totalAttempts = 0

        for entry in chain {
            let callStart = Date()
            totalAttempts += 1

            // First attempt
            let firstResult: APIProviderExecutor.Result
            do {
                firstResult = try await APIProviderExecutor.execute(
                    provider: entry.provider,
                    prompt: prompt,
                    model: entry.model,
                    apiKey: entry.apiKey,
                    outputPath: "",
                    outputFormat: .plain,
                    label: label
                )
            } catch {
                // Note: APIProviderExecutor catches HTTP errors internally and returns exitCode=1,
                // so this catch block only fires for serialization or response-parse errors.
                let latencyMs = Int(Date().timeIntervalSince(callStart) * 1000)
                healthTracker.recordCall(provider: entry.provider, succeeded: false, latencyMs: latencyMs)
                lastError = "\(entry.provider.rawValue): \(error.localizedDescription)"
                logger.warning("Provider \(entry.provider.rawValue) threw: \(error.localizedDescription)")
                continue
            }

            let latencyMs = Int(Date().timeIntervalSince(callStart) * 1000)

            // Check for HTTP-level failure (APIProviderExecutor returns exitCode=1 for HTTP errors)
            if firstResult.exitCode != 0 {
                healthTracker.recordCall(provider: entry.provider, succeeded: false, latencyMs: latencyMs)
                let errorText = firstResult.output.lowercased()
                let isTransient = errorText.contains("429") || errorText.contains("503")
                    || errorText.contains("quota") || errorText.contains("rate")
                    || errorText.contains("timed out") || errorText.contains("temporarily")

                if isTransient {
                    // Retry transient errors once after a short delay
                    logger.info("\(entry.provider.rawValue) transient error — retrying once after 2s")
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    totalAttempts += 1
                    do {
                        let retryResult = try await APIProviderExecutor.execute(
                            provider: entry.provider, prompt: prompt, model: entry.model,
                            apiKey: entry.apiKey, outputPath: "", outputFormat: .plain, label: label
                        )
                        if retryResult.exitCode == 0 {
                            let retryLatencyMs = Int(Date().timeIntervalSince(callStart) * 1000)
                            healthTracker.recordCall(provider: entry.provider, succeeded: true, latencyMs: retryLatencyMs)
                            learningService.recordOutcome(
                                provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                                succeeded: true, totalTokens: retryResult.usage.totalTokens
                            )
                            return CallResult(
                                output: retryResult.output, provider: entry.provider, model: entry.model,
                                usage: retryResult.usage, qualityGrade: .pass, didRetry: true,
                                retryImproved: false, attemptCount: totalAttempts
                            )
                        }
                    } catch {
                        // Transient retry also failed — fall through to escalate
                    }
                }

                lastError = "\(entry.provider.rawValue): \(isTransient ? "transient error" : "exit code \(firstResult.exitCode)")"
                continue
            }

            healthTracker.recordCall(
                provider: entry.provider, succeeded: true, latencyMs: latencyMs,
                costCents: Double(TokenCost.estimateCents(provider: entry.provider, model: entry.model,
                    inputTokens: firstResult.usage.inputTokens, outputTokens: firstResult.usage.outputTokens))
            )

            // Skip quality gate if requested (e.g., for simple status calls)
            if skipQualityGate {
                learningService.recordOutcome(
                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                    succeeded: true, totalTokens: firstResult.usage.totalTokens
                )
                return CallResult(
                    output: firstResult.output, provider: entry.provider, model: entry.model,
                    usage: firstResult.usage, qualityGrade: .pass, didRetry: false,
                    retryImproved: false, attemptCount: totalAttempts
                )
            }

            // Quality gate
            let assessment = await qualityGate.grade(
                response: firstResult.output, originalPrompt: prompt, stepType: stepType,
                provider: entry.provider, model: entry.model, apiKey: entry.apiKey
            )

            if assessment.grade == .pass {
                learningService.recordOutcome(
                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                    succeeded: true, qualityGrade: .pass, totalTokens: firstResult.usage.totalTokens
                )
                return CallResult(
                    output: firstResult.output, provider: entry.provider, model: entry.model,
                    usage: firstResult.usage, qualityGrade: .pass, didRetry: false,
                    retryImproved: false, attemptCount: totalAttempts
                )
            }

            // Quality failed — try retry with enhanced prompt on same model
            logger.info("Quality gate: \(assessment.grade.rawValue) for \(entry.provider.rawValue) — \(assessment.reason)")

            let retryPrompt = qualityGate.buildRetryPrompt(originalPrompt: prompt, failureReason: assessment.reason)
            let retryStart = Date()
            totalAttempts += 1

            do {
                let retryResult = try await APIProviderExecutor.execute(
                    provider: entry.provider, prompt: retryPrompt, model: entry.model,
                    apiKey: entry.apiKey, outputPath: "", outputFormat: .plain, label: "\(label)-retry"
                )

                let retryLatencyMs = Int(Date().timeIntervalSince(retryStart) * 1000)
                healthTracker.recordCall(provider: entry.provider, succeeded: retryResult.exitCode == 0, latencyMs: retryLatencyMs)

                if retryResult.exitCode == 0 {
                    let retryAssessment = await qualityGate.grade(
                        response: retryResult.output, originalPrompt: prompt, stepType: stepType,
                        provider: entry.provider, model: entry.model, apiKey: entry.apiKey
                    )

                    let retryImproved = retryAssessment.grade.ordinal >= assessment.grade.ordinal
                        && retryAssessment.grade != .fail

                    if retryAssessment.grade == .pass || (retryAssessment.grade == .marginal && qualityGate.shouldAcceptMarginal(stepType: stepType)) {
                        learningService.recordOutcome(
                            provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                            succeeded: true, qualityGrade: retryAssessment.grade,
                            didRetry: true, retryImproved: retryImproved,
                            totalTokens: retryResult.usage.totalTokens
                        )
                        return CallResult(
                            output: retryResult.output, provider: entry.provider, model: entry.model,
                            usage: retryResult.usage, qualityGrade: retryAssessment.grade,
                            didRetry: true, retryImproved: retryImproved, attemptCount: totalAttempts
                        )
                    }

                    // First structured quality retry still not acceptable — optional **second** same-model attempt when coachability says retries usually help (bounded: 2 quality retries max per entry).
                    var recordedQualityRetryFailure = false
                    if learningService.shouldRetryBeforeEscalating(provider: entry.provider, model: entry.model) {
                        logger.info("Coachability: second same-model quality retry before escalation (\(entry.provider.rawValue):\(entry.model))")
                        totalAttempts += 1
                        let coachabilityPrompt = qualityGate.buildRetryPrompt(
                            originalPrompt: prompt, failureReason: retryAssessment.reason)
                        let coachStart = Date()
                        do {
                            let coachabilityResult = try await APIProviderExecutor.execute(
                                provider: entry.provider, prompt: coachabilityPrompt, model: entry.model,
                                apiKey: entry.apiKey, outputPath: "", outputFormat: .plain,
                                label: "\(label)-retry2")
                            let coachLatencyMs = Int(Date().timeIntervalSince(coachStart) * 1000)
                            healthTracker.recordCall(
                                provider: entry.provider, succeeded: coachabilityResult.exitCode == 0,
                                latencyMs: coachLatencyMs)

                            if coachabilityResult.exitCode == 0 {
                                let coachAssessment = await qualityGate.grade(
                                    response: coachabilityResult.output, originalPrompt: prompt, stepType: stepType,
                                    provider: entry.provider, model: entry.model, apiKey: entry.apiKey)
                                let coachImproved = coachAssessment.grade.ordinal >= assessment.grade.ordinal
                                    && coachAssessment.grade != .fail

                                if coachAssessment.grade == .pass
                                    || (coachAssessment.grade == .marginal && qualityGate.shouldAcceptMarginal(stepType: stepType)) {
                                    learningService.recordOutcome(
                                        provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                                        succeeded: true, qualityGrade: coachAssessment.grade,
                                        didRetry: true, retryImproved: coachImproved,
                                        totalTokens: coachabilityResult.usage.totalTokens)
                                    return CallResult(
                                        output: coachabilityResult.output, provider: entry.provider, model: entry.model,
                                        usage: coachabilityResult.usage, qualityGrade: coachAssessment.grade,
                                        didRetry: true, retryImproved: coachImproved, attemptCount: totalAttempts)
                                }

                                learningService.recordOutcome(
                                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                                    succeeded: false, qualityGrade: coachAssessment.grade,
                                    didRetry: true, retryImproved: false)
                                recordedQualityRetryFailure = true
                            } else {
                                learningService.recordOutcome(
                                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                                    succeeded: false, qualityGrade: retryAssessment.grade,
                                    didRetry: true, retryImproved: false)
                                recordedQualityRetryFailure = true
                            }
                        } catch {
                            logger.warning("Coachability second retry on \(entry.provider.rawValue) threw: \(error.localizedDescription)")
                            learningService.recordOutcome(
                                provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                                succeeded: false, qualityGrade: retryAssessment.grade,
                                didRetry: true, retryImproved: false)
                            recordedQualityRetryFailure = true
                        }
                    }

                    if !recordedQualityRetryFailure {
                        learningService.recordOutcome(
                            provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                            succeeded: false, qualityGrade: retryAssessment.grade,
                            didRetry: true, retryImproved: false)
                    }
                }
            } catch {
                // Retry threw — escalate
                logger.warning("Retry on \(entry.provider.rawValue) threw: \(error.localizedDescription)")
            }

            // Check if original marginal result is acceptable
            if assessment.grade == .marginal && qualityGate.shouldAcceptMarginal(stepType: stepType) {
                learningService.recordOutcome(
                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                    succeeded: true, qualityGrade: .marginal,
                    totalTokens: firstResult.usage.totalTokens
                )
                return CallResult(
                    output: firstResult.output, provider: entry.provider, model: entry.model,
                    usage: firstResult.usage, qualityGrade: .marginal, didRetry: true,
                    retryImproved: false, attemptCount: totalAttempts
                )
            }

            // Escalate to next provider
            lastError = "\(entry.provider.rawValue): quality gate failed — \(assessment.reason)"
            logger.info("Escalating from \(entry.provider.rawValue) to next provider")
        }

        throw CallError.allProvidersFailed(lastError: lastError)
    }
}
