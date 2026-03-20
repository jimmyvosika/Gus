import Foundation

/// Structured plan produced by CognitiveEngine.
/// Contains the intents/actions to execute and metadata about the plan.
struct CognitivePlan: Sendable {
    let intents: [EmailCommandIntent]
    let requiredCapabilities: [String]  // e.g., ["email_mutation", "rule_creation"]
    let riskLevel: RiskLevel
    let confidence: Double
    let reasoning: String
    
    enum RiskLevel: String, Sendable {
        case low
        case medium
        case high
        case critical
    }
    
    init(
        intents: [EmailCommandIntent],
        requiredCapabilities: [String] = [],
        riskLevel: RiskLevel = .medium,
        confidence: Double = 0.7,
        reasoning: String = ""
    ) {
        self.intents = intents
        self.requiredCapabilities = requiredCapabilities
        self.riskLevel = riskLevel
        self.confidence = confidence
        self.reasoning = reasoning
    }
}

/// Execution intent that wraps EmailCommandIntent with cognitive metadata.
struct ExecutionIntent: Sendable {
    let intent: EmailCommandIntent
    let isDestructive: Bool
    let requiresVerification: Bool
    let estimatedAffectedCount: Int
    
    init(
        intent: EmailCommandIntent,
        isDestructive: Bool = false,
        requiresVerification: Bool = false,
        estimatedAffectedCount: Int = 0
    ) {
        self.intent = intent
        self.isDestructive = isDestructive
        self.requiresVerification = requiresVerification
        self.estimatedAffectedCount = estimatedAffectedCount
    }
    
    static func from(_ intent: EmailCommandIntent) -> ExecutionIntent {
        let isDestructive: Bool
        let requiresVerification: Bool
        let estimatedCount: Int
        
        switch intent {
        case .bulkAction(_, let action, _):
            switch action {
            case .delete, .permanentDelete:
                isDestructive = true
                requiresVerification = true
                estimatedCount = 1  // Will be resolved from emailIDs
            case .moveToFolder, .archive, .markRead:
                isDestructive = false
                requiresVerification = false
                estimatedCount = 1
            }
        case .unsubscribe:
            isDestructive = false
            requiresVerification = false
            estimatedCount = 1
        case .createRule, .createTask, .keepEmail:
            isDestructive = false
            requiresVerification = false
            estimatedCount = 0
        case .search, .historyQuery, .clarify:
            isDestructive = false
            requiresVerification = false
            estimatedCount = 0
        }
        
        return ExecutionIntent(
            intent: intent,
            isDestructive: isDestructive,
            requiresVerification: requiresVerification,
            estimatedAffectedCount: estimatedCount
        )
    }
}
