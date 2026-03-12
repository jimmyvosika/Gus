import Foundation
import os

/// Orchestrates LLM calls with automatic fallback, quality gating, and retry logic.
/// Replaces the manual `for entry in availableProviders` loops in AgentPipeline.
final class FallbackChainExecutor: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "FallbackChain")
    let healthTracker: ProviderHealthTracker
    let qualityGate: QualityGate
    let learningService: ModelLearningService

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
            case .noProvidersAvailable: "No LLM providers available (no API keys configured)"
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

    /// Build an ordered fallback chain starting from the preferred provider.
    /// Skips dead providers. Sorts same-tier alternatives by health.
    func buildChain(
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        stepType: ModelRouter.StepType? = nil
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

        // 1. Preferred provider first
        if let pref = preferred {
            tryAdd(provider: pref.provider, model: pref.model, apiKey: pref.apiKey,
                   tier: pref.provider == .ollama ? .local : (pref.provider == .gemini ? .cloudCheap : .cloudPremium))
        }

        // 2. Resolve all available providers
        let providerKeys: [(LLMProvider, KeychainHelper.Key, ModelRouter.ModelTier)] = [
            (.gemini, .geminiAPIKey, .cloudCheap),
            (.openai, .openaiAPIKey, .cloudPremium),
            (.grok, .grokAPIKey, .cloudPremium),
        ]

        // Add cloud cheap first, then cloud premium
        for (provider, keychainKey, tier) in providerKeys {
            if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                tryAdd(provider: provider, model: nil, apiKey: key, tier: tier)
            }
        }

        // Claude
        if let key = KeychainHelper.load(key: .claudeAPIKey), !key.isEmpty {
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
    /// → if still poor, escalate to next provider in chain.
    func execute(
        prompt: String,
        stepType: ModelRouter.StepType = .simple,
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        label: String = "fallback",
        maxRetriesPerProvider: Int = 1,
        skipQualityGate: Bool = false
    ) async throws -> CallResult {
        let chain = buildChain(preferred: preferred, stepType: stepType)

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
                let latencyMs = Int(Date().timeIntervalSince(callStart) * 1000)
                let isTimeout = error.localizedDescription.contains("timed out")
                healthTracker.recordCall(provider: entry.provider, succeeded: false, latencyMs: latencyMs, isTimeout: isTimeout)
                lastError = "\(entry.provider.rawValue): \(error.localizedDescription)"
                logger.warning("Provider \(entry.provider.rawValue) threw: \(error.localizedDescription)")

                // Retry transient errors once with delay
                if isTransientError(error) {
                    try? await Task.sleep(nanoseconds: 2_000_000_000) // 2s
                    do {
                        let retryResult = try await APIProviderExecutor.execute(
                            provider: entry.provider, prompt: prompt, model: entry.model,
                            apiKey: entry.apiKey, outputPath: "", outputFormat: .plain, label: label
                        )
                        if retryResult.exitCode == 0 {
                            let latencyMs2 = Int(Date().timeIntervalSince(callStart) * 1000)
                            healthTracker.recordCall(provider: entry.provider, succeeded: true, latencyMs: latencyMs2)
                            return CallResult(
                                output: retryResult.output, provider: entry.provider, model: entry.model,
                                usage: retryResult.usage, qualityGrade: .pass, didRetry: false,
                                retryImproved: false, attemptCount: totalAttempts
                            )
                        }
                    } catch {
                        // Transient retry also failed — move to next provider
                    }
                }
                continue
            }

            let latencyMs = Int(Date().timeIntervalSince(callStart) * 1000)

            // Check for HTTP-level failure
            if firstResult.exitCode != 0 {
                healthTracker.recordCall(provider: entry.provider, succeeded: false, latencyMs: latencyMs)
                let errorText = firstResult.output.lowercased()
                if errorText.contains("429") || errorText.contains("quota") || errorText.contains("rate") || errorText.contains("limit") {
                    logger.info("\(entry.provider.rawValue) rate limited — trying next")
                    lastError = "\(entry.provider.rawValue): rate limited"
                    continue
                }
                lastError = "\(entry.provider.rawValue): exit code \(firstResult.exitCode)"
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

                    let retryImproved = retryAssessment.grade.rawValue >= assessment.grade.rawValue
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

                    // Retry didn't help enough — record and escalate
                    learningService.recordOutcome(
                        provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                        succeeded: false, qualityGrade: retryAssessment.grade,
                        didRetry: true, retryImproved: false
                    )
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

    private func isTransientError(_ error: Error) -> Bool {
        let desc = error.localizedDescription.lowercased()
        return desc.contains("429") || desc.contains("503") || desc.contains("timed out")
            || desc.contains("rate") || desc.contains("temporarily")
    }
}
