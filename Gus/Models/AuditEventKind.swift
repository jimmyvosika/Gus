import Foundation

enum AuditEventKind: Codable, Sendable, Equatable {
    // Task lifecycle
    case taskCreated(projectID: UUID?, source: String)
    case taskCompleted(stepCount: Int, totalCostCents: Int, durationSeconds: Double)
    case taskFailed(reason: String)

    // Step execution (full lifecycle)
    case stepStarted(stepID: UUID, estimatedCostCents: Int)
    case stepCompleted(stepID: UUID, inputTokens: Int, outputTokens: Int, costCents: Int, durationSeconds: Double, rawConfidence: Double = 0.0)
    case stepFailed(stepID: UUID, error: String, attemptNumber: Int)
    case stepPaused(stepID: UUID, reason: String)
    case stepResumed(stepID: UUID)
    case stepRetrying(stepID: UUID, attemptNumber: Int, previousError: String)
    case modelFallback(stepID: UUID, fromModel: String, toModel: String, reason: String)

    // Policy decisions
    case policyDecision(action: String, riskLevel: String, approved: Bool, ruleID: String?)

    // Budget events
    case budgetWarning(utilization: Int)
    case budgetPaused(spentCents: Int, limitCents: Int)
    case budgetResumed
    case budgetReset(previousSpendCents: Int)

    // Council events
    case councilStarted(sessionID: UUID, personalityIDs: [String])
    case councilVoteCompleted(sessionID: UUID, winnerPersonalityID: String, agreementScore: Double)
    case councilCompleted(sessionID: UUID, costCents: Int, rounds: Int)

    // System events
    case circuitBreakerTripped(reason: String)
    case archivalCompleted(archivedCount: Int, remainingCount: Int)

    // Waiting state events
    case taskUnblocked(previousState: String, waitedSeconds: Double)

    // MCP tool events
    case toolCallExecuted(stepID: UUID, toolName: String, serverKey: String, modelID: String, durationMs: Int)
    case toolCallFailed(stepID: UUID, toolName: String, serverKey: String, modelID: String, error: String)

    // Parallel subtask events
    case subtasksSpawned(childTaskIDs: [UUID], parentTaskID: UUID)
    case subtaskCompleted(childTaskID: UUID, parentTaskID: UUID, stepCount: Int, costCents: Int)
    case synthesisCompleted(parentTaskID: UUID, childResults: Int, failedCount: Int)

    // Refinement loop events
    case refinementEvaluated(stepID: UUID, attempt: Int, evaluatorModelID: String, score: Double, passed: Bool, producerModelID: String)

    // Role calibration events
    case calibrationStarted(runID: UUID, mode: String, totalPairs: Int)
    case calibrationPairCompleted(runID: UUID, modelID: String, roleSlug: String, compositeScore: Double)
    case calibrationCompleted(runID: UUID, pairsCompleted: Int)
    case calibrationFailed(runID: UUID, error: String)
    case matrixRebuilt(entriesUpdated: Int)

    // Role versioning events
    case agentRoleReverted(slug: String, fromVersion: String, toVersion: String)

    // Outcome tracking events
    case outcomeRecorded(taskID: String, modelID: String, roleSlug: String, signal: String)
    case feedbackAggregated(modelID: String, roleSlug: String, newFeedbackScore: Double, feedbackCount: Int)

    /// Stable string discriminator for SwiftData predicate filtering.
    var discriminator: String {
        switch self {
        case .taskCreated: "taskCreated"
        case .taskCompleted: "taskCompleted"
        case .taskFailed: "taskFailed"
        case .stepStarted: "stepStarted"
        case .stepCompleted: "stepCompleted"
        case .stepFailed: "stepFailed"
        case .stepPaused: "stepPaused"
        case .stepResumed: "stepResumed"
        case .stepRetrying: "stepRetrying"
        case .modelFallback: "modelFallback"
        case .policyDecision: "policyDecision"
        case .budgetWarning: "budgetWarning"
        case .budgetPaused: "budgetPaused"
        case .budgetResumed: "budgetResumed"
        case .budgetReset: "budgetReset"
        case .councilStarted: "councilStarted"
        case .councilVoteCompleted: "councilVoteCompleted"
        case .councilCompleted: "councilCompleted"
        case .circuitBreakerTripped: "circuitBreakerTripped"
        case .archivalCompleted: "archivalCompleted"
        case .taskUnblocked: "taskUnblocked"
        case .toolCallExecuted: "toolCallExecuted"
        case .toolCallFailed: "toolCallFailed"
        case .subtasksSpawned: "subtasksSpawned"
        case .subtaskCompleted: "subtaskCompleted"
        case .synthesisCompleted: "synthesisCompleted"
        case .refinementEvaluated: "refinementEvaluated"
        case .calibrationStarted: "calibrationStarted"
        case .calibrationPairCompleted: "calibrationPairCompleted"
        case .calibrationCompleted: "calibrationCompleted"
        case .calibrationFailed: "calibrationFailed"
        case .matrixRebuilt: "matrixRebuilt"
        case .agentRoleReverted: "agentRoleReverted"
        case .outcomeRecorded: "outcomeRecorded"
        case .feedbackAggregated: "feedbackAggregated"
        }
    }
}
