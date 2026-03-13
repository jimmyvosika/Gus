import Foundation

/// Observes AgentPipeline and IntakeEngine execution for UI updates and logging.
///
/// All methods have default empty implementations so that existing pipeline
/// users (AgentScheduler) don't need any changes. The `TaskIntakeViewModel`
/// conforms and records callbacks as `ActivityLogEntry` items.
protocol PipelineObserver: AnyObject, Sendable {

    // MARK: - Pipeline Callbacks

    func pipelineDidChangePhase(_ phase: AgentPipeline.Phase, taskID: UUID)
    func pipelineDidSendAPIRequest(provider: LLMProvider, model: String, promptTokens: Int, taskID: UUID)
    func pipelineDidReceiveAPIResponse(provider: LLMProvider, model: String, responseTokens: Int, costCents: Double, durationMs: Int, truncatedOutput: String, taskID: UUID)
    func pipelineDidCreateStep(_ step: String, index: Int, total: Int, taskID: UUID)
    func pipelineDidCompleteStep(_ step: String, index: Int, output: String, taskID: UUID)
    func pipelineDidFailStep(_ step: String, index: Int, error: String, attempt: Int, maxAttempts: Int, taskID: UUID)
    func pipelineDidPostQuestion(_ question: String, taskID: UUID)
    func pipelineDidReceiveAnswer(_ answer: String, taskID: UUID)
    func pipelineDidEncounterError(_ error: String, taskID: UUID)
    func pipelineDidRecordCost(taskCents: Double, dailyCents: Double, taskID: UUID)
    func pipelineDidPostMessage(_ content: String, type: String, taskID: UUID)

    // MARK: - Intake Callbacks

    func intakeDidScanContext(_ summary: String, taskID: UUID)
    func intakeDidGenerateQuestions(_ count: Int, round: Int, taskID: UUID)
    func intakeDidReceiveAnswer(question: String, answer: String, taskID: UUID)
    func intakeDidAutoFill(question: String, source: String, taskID: UUID)
    func intakeDidDetermineScope(_ scope: String, estimatedMinutes: Int, taskID: UUID)
    func intakeDidSkipAll(taskID: UUID)
}

// MARK: - Default Implementations

extension PipelineObserver {
    // Pipeline
    func pipelineDidChangePhase(_ phase: AgentPipeline.Phase, taskID: UUID) {}
    func pipelineDidSendAPIRequest(provider: LLMProvider, model: String, promptTokens: Int, taskID: UUID) {}
    func pipelineDidReceiveAPIResponse(provider: LLMProvider, model: String, responseTokens: Int, costCents: Double, durationMs: Int, truncatedOutput: String, taskID: UUID) {}
    func pipelineDidCreateStep(_ step: String, index: Int, total: Int, taskID: UUID) {}
    func pipelineDidCompleteStep(_ step: String, index: Int, output: String, taskID: UUID) {}
    func pipelineDidFailStep(_ step: String, index: Int, error: String, attempt: Int, maxAttempts: Int, taskID: UUID) {}
    func pipelineDidPostQuestion(_ question: String, taskID: UUID) {}
    func pipelineDidReceiveAnswer(_ answer: String, taskID: UUID) {}
    func pipelineDidEncounterError(_ error: String, taskID: UUID) {}
    func pipelineDidRecordCost(taskCents: Double, dailyCents: Double, taskID: UUID) {}
    func pipelineDidPostMessage(_ content: String, type: String, taskID: UUID) {}

    // Intake
    func intakeDidScanContext(_ summary: String, taskID: UUID) {}
    func intakeDidGenerateQuestions(_ count: Int, round: Int, taskID: UUID) {}
    func intakeDidReceiveAnswer(question: String, answer: String, taskID: UUID) {}
    func intakeDidAutoFill(question: String, source: String, taskID: UUID) {}
    func intakeDidDetermineScope(_ scope: String, estimatedMinutes: Int, taskID: UUID) {}
    func intakeDidSkipAll(taskID: UUID) {}
}
