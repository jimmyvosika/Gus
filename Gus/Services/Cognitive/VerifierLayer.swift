import Foundation
import OSLog

/// Simple verifier layer for cognitive decisions.
/// Rule-based checks first, optional alternate-model verification for high-risk actions.
@MainActor
final class VerifierLayer: @unchecked Sendable {
    private let modelOrchestrator: ModelOrchestrator?
    private let logger = Logger(subsystem: "com.gus", category: "VerifierLayer")
    
    struct VerificationResult: Sendable {
        let outcome: DecisionRecord.VerifierOutcome
        let reasoning: String
        let alternateModelUsed: Bool
        let confidenceAdjustment: Double
    }
    
    init(modelOrchestrator: ModelOrchestrator? = nil) {
        self.modelOrchestrator = modelOrchestrator
    }
    
    /// Verify an execution intent.
    /// Returns verification outcome and reasoning.
    func verify(
        _ intent: ExecutionIntent,
        originalIntents: [EmailCommandIntent],
        context: CognitiveContext
    ) async -> VerificationResult {
        // 1. Rule-based checks first (fast, deterministic)
        let ruleCheck = performRuleBasedCheck(intent, context: context)
        if !ruleCheck.passed {
            return VerificationResult(
                outcome: .failed,
                reasoning: ruleCheck.reason,
                alternateModelUsed: false,
                confidenceAdjustment: -0.35
            )
        }
        
        // 2. For destructive/ambiguous actions, optionally use alternate model verification
        if intent.requiresVerification || intent.isDestructive {
            if let orchestrator = modelOrchestrator {
                // Use a different model to verify the intent
                let verificationPrompt = buildVerificationPrompt(intent, originalIntents: originalIntents, context: context)
                do {
                    let (output, _) = try await orchestrator.executeWithFallback(
                        prompt: verificationPrompt,
                        systemPrompt: "You are a safety verifier. Review the proposed email action and confirm it is safe and correct.",
                        label: "verifier"
                    )
                    
                    let verdict = parseVerifierVerdict(output)
                    return VerificationResult(
                        outcome: verdict.outcome,
                        reasoning: "Alternate model verification: \(output.prefix(100))",
                        alternateModelUsed: true,
                        confidenceAdjustment: verdict.confidenceAdjustment
                    )
                } catch {
                    logger.warning("VerifierLayer: Alternate model verification failed: \(error.localizedDescription)")
                    // Fall through to rule-based result
                }
            }
        }
        
        // 3. Default: rule-based check passed
        return VerificationResult(
            outcome: .passed,
            reasoning: ruleCheck.reason,
            alternateModelUsed: false,
            confidenceAdjustment: 0.0
        )
    }

    private func parseVerifierVerdict(_ output: String) -> (outcome: DecisionRecord.VerifierOutcome, confidenceAdjustment: Double) {
        let normalized = output.lowercased()
        // Check unsafe first to avoid false pass from substring match.
        if normalized.contains("unsafe") || normalized.contains("reject") || normalized.contains("deny") {
            return (.failed, -0.35)
        }
        if normalized.contains("ambiguous") || normalized.contains("uncertain") || normalized.contains("unclear") {
            return (.ambiguous, -0.2)
        }
        if normalized.contains("safe") || normalized.contains("approve") || normalized.contains("correct") {
            return (.passed, 0.0)
        }
        return (.ambiguous, -0.15)
    }
    
    private func performRuleBasedCheck(_ intent: ExecutionIntent, context: CognitiveContext) -> (passed: Bool, reason: String) {
        switch intent.intent {
        case .bulkAction(let emailIDs, let action, _):
            // Check for empty targets
            if emailIDs.isEmpty && context.visibleEmailIDs.isEmpty && context.selectedEmailID == nil {
                return (false, "No target emails available")
            }
            
            // Check for destructive actions on many emails
            if case .delete = action, emailIDs.count > 10 {
                return (false, "Bulk delete of >10 emails requires explicit confirmation")
            }
            
            if case .permanentDelete = action {
                return (false, "Permanent delete requires explicit confirmation")
            }
            
        case .unsubscribe(let emailIDs):
            if emailIDs.isEmpty && context.selectedEmailID == nil {
                return (false, "No target email for unsubscribe")
            }
            
        default:
            break
        }
        
        return (true, "Rule-based checks passed")
    }
    
    private func buildVerificationPrompt(
        _ intent: ExecutionIntent,
        originalIntents: [EmailCommandIntent],
        context: CognitiveContext
    ) -> String {
        var prompt = "Verify this email action is safe and correct:\n\n"
        prompt += "Action: \(describeIntent(intent.intent))\n"
        prompt += "Context: Folder \(context.folderName), \(context.folderEmailCount) messages\n"
        if let selected = context.selectedEmailID {
            prompt += "Selected email: \(selected)\n"
        }
        prompt += "\nIs this action safe and correct? Respond with 'safe' or 'unsafe' and a brief reason."
        return prompt
    }
    
    private func describeIntent(_ intent: EmailCommandIntent) -> String {
        switch intent {
        case .bulkAction(_, let action, _):
            switch action {
            case .delete: return "Delete emails"
            case .permanentDelete: return "Permanently delete emails"
            case .archive: return "Archive emails"
            case .moveToFolder(let name): return "Move emails to \(name)"
            case .markRead: return "Mark emails as read"
            }
        case .unsubscribe: return "Unsubscribe"
        case .createRule: return "Create rule"
        case .createTask: return "Create task"
        case .keepEmail: return "Keep email"
        case .search: return "Search"
        case .historyQuery: return "History query"
        case .clarify: return "Clarify"
        }
    }
}
