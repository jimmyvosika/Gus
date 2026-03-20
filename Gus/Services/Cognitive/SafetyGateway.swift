import Foundation
import OSLog

/// Mandatory safety gateway for all cognitive actions.
/// Email-focused for v1, integrates PolicyEngine where applicable.
@MainActor
final class SafetyGateway: @unchecked Sendable {
    private let policyEngine: PolicyEngine?
    private let logger = Logger(subsystem: "com.gus", category: "SafetyGateway")
    
    struct SafetyResult: Sendable {
        let outcome: DecisionRecord.SafetyOutcome
        let policyDecision: String?
        let policyReason: String?
        let validationErrors: [String]
        let requiresVerification: Bool
    }
    
    init(policyEngine: PolicyEngine? = nil) {
        self.policyEngine = policyEngine
    }
    
    /// Evaluate an execution intent for safety.
    /// This is MANDATORY before any execution.
    func evaluate(_ intent: ExecutionIntent, context: CognitiveContext) -> SafetyResult {
        var validationErrors: [String] = []
        var requiresVerification = false
        
        // 1. Destructive action checks
        if intent.isDestructive {
            requiresVerification = true
            logger.info("SafetyGateway: Destructive action detected, requires verification")
        }
        
        // 2. Missing target validation
        switch intent.intent {
        case .bulkAction(let emailIDs, _, _):
            if emailIDs.isEmpty && context.visibleEmailIDs.isEmpty && context.selectedEmailID == nil {
                validationErrors.append("No target emails specified or available")
            }
        case .unsubscribe(let emailIDs):
            if emailIDs.isEmpty && context.selectedEmailID == nil {
                validationErrors.append("No target email for unsubscribe")
            }
        case .createTask(let emailID, _):
            if emailID.isEmpty && context.selectedEmailID == nil {
                validationErrors.append("No target email for task creation")
            }
        case .keepEmail(let emailID, _):
            if emailID.isEmpty && context.selectedEmailID == nil {
                validationErrors.append("No target email for keep rule")
            }
        default:
            break
        }
        
        // 3. Account validation
        if context.accountID == nil {
            validationErrors.append("No active account context")
        }
        
        // 4. Policy engine check (if available and applicable)
        var policyDecision: String? = nil
        var policyReason: String? = nil
        
        if let engine = policyEngine {
            // For email commands, we don't have tool calls, but we can check destructive actions
            if intent.isDestructive {
                // Create a synthetic policy request for destructive email actions
                let request = PolicyRequest(
                    sessionID: nil,
                    agent: "email-cognitive",
                    tool: "EmailMutation",
                    arguments: [
                        "action": intent.isDestructive ? "destructive" : "safe",
                        "affected_count": "\(intent.estimatedAffectedCount)"
                    ],
                    cwd: nil
                )
                let decision = engine.evaluate(request: request)
                policyDecision = decision.decision
                policyReason = decision.reason
                
                if decision.decision == "deny" {
                    return SafetyResult(
                        outcome: .denied,
                        policyDecision: decision.decision,
                        policyReason: decision.reason,
                        validationErrors: validationErrors,
                        requiresVerification: false
                    )
                } else if decision.decision == "ask" {
                    requiresVerification = true
                }
            }
        }
        
        // 5. Determine final outcome
        let outcome: DecisionRecord.SafetyOutcome
        if !validationErrors.isEmpty {
            outcome = .denied
        } else if policyDecision == "deny" {
            outcome = .denied
        } else if policyDecision == "ask" || requiresVerification {
            outcome = .asked
        } else if policyDecision == "approve" {
            outcome = .approved
        } else {
            // No policy engine or non-destructive action
            outcome = intent.isDestructive ? .asked : .approved
        }
        
        return SafetyResult(
            outcome: outcome,
            policyDecision: policyDecision,
            policyReason: policyReason,
            validationErrors: validationErrors,
            requiresVerification: requiresVerification
        )
    }
}
