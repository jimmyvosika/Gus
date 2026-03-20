import Foundation
import OSLog

/// Centralized model selection for the cognitive layer.
/// Reuses existing ModelRouter and FallbackChainExecutor where practical.
/// Email-focused for v1.
@MainActor
final class ModelOrchestrator: @unchecked Sendable {
    private let ollamaService: OllamaService
    private let modelRouter: ModelRouter?
    private let fallbackExecutor: FallbackChainExecutor?
    private let logger = Logger(subsystem: "com.gus", category: "ModelOrchestrator")
    
    struct ModelSelection: Sendable {
        let provider: String
        let model: String
        let apiKey: String
        let alternatives: [String]
        let reasoning: String
        let estimatedCostCents: Double
        let mode: String           // local or cloud
        let escalationReason: String?
    }
    
    init(
        ollamaService: OllamaService,
        modelRouter: ModelRouter? = nil,
        fallbackExecutor: FallbackChainExecutor? = nil
    ) {
        self.ollamaService = ollamaService
        self.modelRouter = modelRouter
        self.fallbackExecutor = fallbackExecutor
    }
    
    /// Select the best model for an email command interpretation task.
    /// Returns the selected model and alternatives considered.
    func selectModelForEmailCommand(
        preferredModelID: String? = nil,
        forceLocal: Bool = false
    ) async -> ModelSelection {
        // Default: prefer local Ollama for email commands (fast, free, private)
        if let preferred = preferredModelID, ollamaService.isRunning {
            let installed = ollamaService.installedModels
            if installed.contains(where: { $0.name.hasPrefix(preferred) }) {
                let alternatives = installed.map { "ollama:\($0.name)" }
                return ModelSelection(
                    provider: "ollama",
                    model: preferred,
                    apiKey: "",
                    alternatives: alternatives,
                    reasoning: "Using preferred local model: \(preferred)",
                    estimatedCostCents: 0,
                    mode: "local",
                    escalationReason: nil
                )
            }
        }
        
        // If we have ModelRouter, use it for smarter selection
        if let router = modelRouter {
            let models = await router.availableModels()
            guard !models.isEmpty else {
                // Fallback to Ollama if available
                if ollamaService.isRunning, let first = ollamaService.installedModels.first {
                    return ModelSelection(
                        provider: "ollama",
                        model: first.name,
                        apiKey: "",
                        alternatives: [],
                        reasoning: "No models available via router, using first Ollama model",
                        estimatedCostCents: 0,
                        mode: "local",
                        escalationReason: nil
                    )
                }
                return ModelSelection(
                    provider: "none",
                    model: "",
                    apiKey: "",
                    alternatives: [],
                    reasoning: "No models available",
                    estimatedCostCents: 0,
                    mode: "local",
                    escalationReason: "no_models_available"
                )
            }
            
            // Prefer local for email commands unless forceCloud
            let localModels = models.filter { 
                $0.tier == .local
            }
            if forceLocal || !localModels.isEmpty {
                if let bestLocal = localModels.max(by: { $0.capabilityScore < $1.capabilityScore }) {
                    let alternatives = models.map { "\($0.provider.rawValue):\($0.model)" }
                    return ModelSelection(
                        provider: bestLocal.provider.rawValue,
                        model: bestLocal.model,
                        apiKey: bestLocal.apiKey,
                        alternatives: alternatives,
                        reasoning: "Selected local model for cost efficiency: \(bestLocal.provider.rawValue):\(bestLocal.model) (score: \(String(format: "%.2f", bestLocal.capabilityScore)))",
                        estimatedCostCents: 0,
                        mode: "local",
                        escalationReason: nil
                    )
                }
            }
            
            // Fallback to best available
            if let best = models.first {
                let alternatives = models.map { "\($0.provider.rawValue):\($0.model)" }
                let cost = estimateCost(provider: best.provider, model: best.model)
                return ModelSelection(
                    provider: best.provider.rawValue,
                    model: best.model,
                    apiKey: best.apiKey,
                    alternatives: alternatives,
                    reasoning: "Selected best available model: \(best.provider.rawValue):\(best.model) (score: \(String(format: "%.2f", best.capabilityScore)))",
                    estimatedCostCents: cost,
                    mode: isLocalProvider(best.provider.rawValue) ? "local" : "cloud",
                    escalationReason: isLocalProvider(best.provider.rawValue) ? nil : "no_local_models_available"
                )
            }
        }
        
        // Simple fallback: use first available Ollama model
        if ollamaService.isRunning, let first = ollamaService.installedModels.first {
            return ModelSelection(
                provider: "ollama",
                model: first.name,
                apiKey: "",
                alternatives: ["ollama:\(first.name)"],
                reasoning: "Using first available Ollama model",
                estimatedCostCents: 0,
                mode: "local",
                escalationReason: nil
            )
        }
        
        return ModelSelection(
            provider: "none",
            model: "",
            apiKey: "",
            alternatives: [],
            reasoning: "No models available",
            estimatedCostCents: 0,
            mode: "local",
            escalationReason: "no_models_available"
        )
    }

    /// Select model for task-intake interpretation.
    /// v1.4 keeps the same local-first behavior used by email.
    func selectModelForTaskInterpretation(
        preferredModelID: String? = nil,
        forceLocal: Bool = false
    ) async -> ModelSelection {
        await selectModelForEmailCommand(
            preferredModelID: preferredModelID,
            forceLocal: forceLocal
        )
    }
    
    /// Select model for step execution with step-aware routing (brain unification Phase A).
    /// Integrates ModelRouter's step classification, calibration, skills, and tier preferences.
    func selectModelForStepExecution(
        stepType: ModelRouter.StepType? = nil,
        complexity: ModelRouter.StepComplexity? = nil,
        personalityID: String? = nil,
        preferredModelID: String? = nil,
        forceLocal: Bool = false
    ) async -> ModelSelection {
        // If we have ModelRouter, use step-aware routing
        if let router = modelRouter {
            let models = await router.availableModels()
            guard !models.isEmpty else {
                // Fallback to simple selection
                return await selectModelForTaskInterpretation(
                    preferredModelID: preferredModelID,
                    forceLocal: forceLocal
                )
            }
            
            // Build step classification if provided
            let classification: ModelRouter.StepClassification?
            if let type = stepType, let comp = complexity {
                classification = ModelRouter.StepClassification(
                    stepNumber: 0,  // Not needed for single-step selection
                    type: type,
                    complexity: comp
                )
            } else {
                classification = nil
            }
            
            // Use ModelRouter's bestModel logic if we have classification
            if let classification = classification {
                if let best = router.bestModelForClassification(
                    classification: classification,
                    from: models,
                    personalityID: personalityID
                ) {
                    let alternatives = models.map { "\($0.provider.rawValue):\($0.model)" }
                    let cost = estimateCost(provider: best.provider, model: best.model)
                    let mode = isLocalProvider(best.provider.rawValue) ? "local" : "cloud"
                    
                    // Build detailed routing reasoning for DecisionRecord
                    var reasoningParts: [String] = []
                    reasoningParts.append("Step-aware routing")
                    reasoningParts.append("type=\(classification.type.rawValue), complexity=\(classification.complexity.rawValue)")
                    
                    // Check which factors influenced selection (for traceability)
                    var factors: [String] = []
                    if personalityID != nil {
                        factors.append("personality-calibration")
                    }
                    if router.hasSkillRating(for: "\(best.provider.rawValue):\(best.model)", stepType: classification.type.rawValue) {
                        factors.append("learned-skills")
                    }
                    factors.append("tier-preferences")
                    if !factors.isEmpty {
                        reasoningParts.append("factors: \(factors.joined(separator: ", "))")
                    }
                    
                    reasoningParts.append("selected: \(best.provider.rawValue):\(best.model) (score: \(String(format: "%.2f", best.capabilityScore)))")
                    
                    return ModelSelection(
                        provider: best.provider.rawValue,
                        model: best.model,
                        apiKey: best.apiKey,
                        alternatives: alternatives,
                        reasoning: reasoningParts.joined(separator: " | "),
                        estimatedCostCents: cost,
                        mode: mode,
                        escalationReason: (forceLocal && mode == "cloud") ? "local_first_escalated_to_cloud" : nil
                    )
                }
            }
            
            // Fallback: prefer local if available, otherwise best available
            if forceLocal || !models.filter({ $0.tier == .local }).isEmpty {
                if let bestLocal = models.filter({ $0.tier == .local }).max(by: { $0.capabilityScore < $1.capabilityScore }) {
                    let alternatives = models.map { "\($0.provider.rawValue):\($0.model)" }
                    return ModelSelection(
                        provider: bestLocal.provider.rawValue,
                        model: bestLocal.model,
                        apiKey: bestLocal.apiKey,
                        alternatives: alternatives,
                        reasoning: "Step-aware routing (no classification) | Selected best local model: \(bestLocal.provider.rawValue):\(bestLocal.model) (score: \(String(format: "%.2f", bestLocal.capabilityScore)))",
                        estimatedCostCents: 0,
                        mode: "local",
                        escalationReason: nil
                    )
                }
            }
            
            // Fallback to best available
            if let best = models.first {
                let alternatives = models.map { "\($0.provider.rawValue):\($0.model)" }
                let cost = estimateCost(provider: best.provider, model: best.model)
                return ModelSelection(
                    provider: best.provider.rawValue,
                    model: best.model,
                    apiKey: best.apiKey,
                    alternatives: alternatives,
                    reasoning: "Step-aware routing (no classification) | Selected best available: \(best.provider.rawValue):\(best.model) (score: \(String(format: "%.2f", best.capabilityScore)))",
                    estimatedCostCents: cost,
                    mode: isLocalProvider(best.provider.rawValue) ? "local" : "cloud",
                    escalationReason: (forceLocal && !isLocalProvider(best.provider.rawValue)) ? "no_local_models_available" : nil
                )
            }
        }
        
        // Fallback to simple selection if no ModelRouter
        return await selectModelForTaskInterpretation(
            preferredModelID: preferredModelID,
            forceLocal: forceLocal
        )
    }
    
    /// Execute a prompt with automatic fallback.
    /// Returns the result and a DecisionRecord-compatible summary of the execution path.
    func executeWithFallback(
        prompt: String,
        systemPrompt: String,
        preferredProvider: String? = nil,
        preferredModel: String? = nil,
        localFirst: Bool = true,
        label: String = "email_command",
        initiator: String = "email_command"
    ) async throws -> (output: String, record: DecisionRecord) {
        guard let executor = fallbackExecutor else {
            // Fallback: direct Ollama call
            guard ollamaService.isRunning, let model = ollamaService.installedModels.first else {
                throw ModelOrchestratorError.noModelsAvailable
            }
            let result = try await ollamaService.generate(
                model: model.name,
                prompt: prompt,
                system: systemPrompt,
                temperature: 0.0,
                maxTokens: 512
            )
            return (
                output: result.response,
                record: DecisionRecord(
                    initiator: initiator,
                    sourceCommand: prompt,
                    chosenProvider: "ollama",
                    chosenModel: model.name,
                    alternativesConsidered: [],
                    selectionReasoning: "Direct Ollama fallback (no executor available)",
                    modelExecutionMode: "local",
                    escalationOccurred: false,
                    escalationReason: nil,
                    confidence: 0.7,
                    reasoningSummary: "Executed via direct Ollama call",
                    confidenceSource: "model",
                    fallbackUsed: false,
                    safetyOutcome: .bypassed,
                    executionOutcome: .succeeded,
                    estimatedCostCents: 0
                )
            )
        }
        
        // Use FallbackChainExecutor
        let provider: LLMProvider? = preferredProvider.flatMap { LLMProvider(rawValue: $0) }
        let result = try await executor.execute(
            prompt: "\(systemPrompt)\n\n\(prompt)",
            stepType: .simple,
            preferred: provider.map { (provider: $0, model: preferredModel ?? $0.defaultModel, apiKey: "") },
            label: label,
            localOnly: false
        )
        
        let fallbackPath = result.didRetry ? ["preferred:\(preferredProvider ?? "none")", "final:\(result.provider.rawValue):\(result.model)"] : []
        let mode = isLocalProvider(result.provider.rawValue) ? "local" : "cloud"
        let escalated = localFirst && mode == "cloud"
        return (
            output: result.output,
            record: DecisionRecord(
                initiator: initiator,
                sourceCommand: prompt,
                chosenProvider: result.provider.rawValue,
                chosenModel: result.model,
                alternativesConsidered: [],
                selectionReasoning: "Selected via FallbackChainExecutor",
                modelExecutionMode: mode,
                escalationOccurred: escalated,
                escalationReason: escalated ? "local_first_escalated_to_cloud" : nil,
                confidence: result.qualityGrade == .pass ? 0.8 : 0.6,
                reasoningSummary: "Executed with quality grade: \(result.qualityGrade.rawValue)",
                confidenceSource: "model",
                fallbackUsed: !fallbackPath.isEmpty,
                fallbackPath: fallbackPath.isEmpty ? nil : fallbackPath,
                retryCount: result.attemptCount - 1,
                safetyOutcome: .bypassed,
                qualityGrade: result.qualityGrade.rawValue,
                qualitySource: "quality-gate",
                executionOutcome: result.qualityGrade == .pass ? .succeeded : .partial,
                estimatedCostCents: estimateCost(provider: result.provider, model: result.model, tokens: result.usage.totalTokens),
                actualTokensUsed: result.usage.totalTokens
            )
        )
    }

    private func isLocalProvider(_ provider: String) -> Bool {
        provider == "ollama" || provider == "bitnet" || provider == "claudeCode"
    }
    
    private func estimateCost(provider: LLMProvider, model: String = "", tokens: Int = 1000) -> Double {
        // Rough cost estimation (cents)
        switch provider {
        case .ollama, .bitnet, .claudeCode:
            return 0
        case .gemini:
            return Double(tokens) * 0.00001  // ~$0.01 per 1M tokens
        case .openai, .grok:
            return Double(tokens) * 0.0001   // ~$0.10 per 1M tokens
        case .claude:
            return Double(tokens) * 0.00015  // ~$0.15 per 1M tokens
        }
    }
    
    enum ModelOrchestratorError: LocalizedError {
        case noModelsAvailable
        
        var errorDescription: String? {
            switch self {
            case .noModelsAvailable: "No LLM models available"
            }
        }
    }
}
