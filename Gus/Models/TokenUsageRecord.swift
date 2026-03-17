import Foundation
import SwiftData

@Model
final class TokenUsageRecord {
    var id: UUID = UUID()
    var providerRaw: String = ""
    var model: String = ""
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var totalTokens: Int = 0
    var estimatedCostCents: Int = 0
    var contextLabel: String = ""
    var projectID: UUID?
    var taskID: UUID? = nil
    var createdAt: Date = Date()
    var qualityGradeRaw: String = ""    // "pass", "marginal", "fail", or "" (not graded)
    var didRetry: Bool = false
    var retryImproved: Bool = false

    var qualityGrade: QualityGate.QualityGrade? {
        QualityGate.QualityGrade(rawValue: qualityGradeRaw)
    }

    var provider: LLMProvider {
        LLMProvider(rawValue: providerRaw) ?? .claude
    }

    var estimatedCostDollars: Double {
        Double(estimatedCostCents) / 100.0
    }

    init(
        provider: LLMProvider,
        model: String,
        inputTokens: Int,
        outputTokens: Int,
        totalTokens: Int,
        estimatedCostCents: Int = 0,
        contextLabel: String = "",
        projectID: UUID? = nil
    ) {
        self.id = UUID()
        self.providerRaw = provider.rawValue
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.estimatedCostCents = estimatedCostCents
        self.contextLabel = contextLabel
        self.projectID = projectID
        self.createdAt = Date()
    }
}

// MARK: - Token Cost Estimation

enum TokenCost {
    /// Estimate cost in cents based on provider pricing (as of March 2026)
    static func estimateCents(provider: LLMProvider, model: String, inputTokens: Int, outputTokens: Int) -> Int {
        let inputCostPerMillion: Double
        let outputCostPerMillion: Double

        switch provider {
        case .openai:
            // GPT-4o: $2.50/1M input, $10/1M output
            inputCostPerMillion = 2.50
            outputCostPerMillion = 10.0
        case .gemini:
            // Gemini 2.0 Flash: $0.10/1M input, $0.40/1M output
            inputCostPerMillion = 0.10
            outputCostPerMillion = 0.40
        case .grok:
            // Grok-3: $3.00/1M input, $15.00/1M output
            inputCostPerMillion = 3.00
            outputCostPerMillion = 15.0
        case .claude:
            // Claude Sonnet: $3.00/1M input, $15.00/1M output
            inputCostPerMillion = 3.00
            outputCostPerMillion = 15.0
        case .claudeCode, .ollama, .bitnet:
            return 0
        }

        let inputCost = Double(inputTokens) * inputCostPerMillion / 1_000_000.0
        let outputCost = Double(outputTokens) * outputCostPerMillion / 1_000_000.0
        return Int((inputCost + outputCost) * 100) // convert dollars to cents
    }
}
