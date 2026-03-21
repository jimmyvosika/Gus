import Foundation
import SwiftData
import OSLog

/// Single entry point for the cognitive layer.
/// Coordinates interpretation, model selection, safety, verification, and execution.
@MainActor
final class CognitiveEngine: @unchecked Sendable {
    private let modelOrchestrator: ModelOrchestrator
    private let safetyGateway: SafetyGateway
    private let skillEngine: SkillEngine
    private let verifierLayer: VerifierLayer
    private let decisionPersistence: DecisionPersistence
    private let logger = Logger(subsystem: "com.gus", category: "CognitiveEngine")
    
    init(
        modelOrchestrator: ModelOrchestrator,
        safetyGateway: SafetyGateway,
        skillEngine: SkillEngine,
        verifierLayer: VerifierLayer,
        decisionPersistence: DecisionPersistence
    ) {
        self.modelOrchestrator = modelOrchestrator
        self.safetyGateway = safetyGateway
        self.skillEngine = skillEngine
        self.verifierLayer = verifierLayer
        self.decisionPersistence = decisionPersistence
    }

    /// Phase E Slice 1: connect `DecisionPersistence` → `ModelLearningService` for trace-driven learning.
    func attachModelLearningService(_ service: ModelLearningService?) {
        decisionPersistence.modelLearningService = service
    }
    
    /// Process an email command through the cognitive layer.
    /// Returns a plan with intents and a DecisionRecord.
    func processEmailCommand(
        command: String,
        context: CognitiveContext,
        preferredModelID: String? = nil
    ) async -> (plan: CognitivePlan, record: DecisionRecord) {
        var decisionRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: command,
            chosenProvider: "unknown",
            chosenModel: "unknown",
            modelExecutionMode: "local",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.5,
            reasoningSummary: "Processing email command",
            confidenceSource: "heuristic",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded
        )
        
        // 1. Try skill router first (fast path)
        if let skill = skillEngine.tryMatch(
            command: command,
            selectedEmailID: context.selectedEmailID,
            visibleEmailIDs: context.visibleEmailIDs
        ) {
            logger.info("CognitiveEngine: SKILL FAST PATH matched: \(skill.pattern) (confidence: \(skill.confidence))")
            decisionRecord = decisionRecord.with(
                chosenProvider: "skill",
                chosenModel: skill.pattern,
                confidence: skill.confidence,
                reasoningSummary: "SKILL FAST PATH: Matched skill pattern: \(skill.pattern)",
                confidenceSource: "heuristic"
            )
            
            let executionIntents = skill.intents.map { ExecutionIntent.from($0) }
            let riskLevel = determineRiskLevel(executionIntents)
            
            // Safety check
            var safetyResult = SafetyGateway.SafetyResult(
                outcome: .approved,
                policyDecision: nil,
                policyReason: nil,
                validationErrors: [],
                requiresVerification: false
            )
            
            for execIntent in executionIntents {
                let result = safetyGateway.evaluate(execIntent, context: context)
                if result.outcome == .denied {
                    logger.warning("CognitiveEngine: SAFETY DENIAL for skill path - \(result.policyReason ?? result.validationErrors.joined(separator: ", "))")
                    safetyResult = result
                    break
                } else if result.outcome == .asked {
                    logger.info("CognitiveEngine: SAFETY ASK for skill path - requires user confirmation")
                    safetyResult = result
                }
            }
            
            decisionRecord = decisionRecord.with(
                safetyOutcome: safetyResult.outcome,
                policyDecision: safetyResult.policyDecision,
                policyReason: safetyResult.policyReason
            )
            
            if safetyResult.outcome == .denied {
                decisionRecord = decisionRecord.with(
                    executionOutcome: .cancelled,
                    errorDetail: "Safety denied: \(safetyResult.policyReason ?? safetyResult.validationErrors.joined(separator: ", "))"
                )
            }
            
            let plan = CognitivePlan(
                intents: skill.intents,
                requiredCapabilities: ["email_mutation"],
                riskLevel: riskLevel,
                confidence: skill.confidence,
                reasoning: "Skill pattern match: \(skill.pattern)"
            )
            
            // Do NOT persist yet - record is pre-execution (planned state)
            // Persistence will happen after execution in EmailCommandBarViewModel.executeAll
            // Only persist safety-denied/cancelled records immediately (they won't execute)
            if decisionRecord.safetyOutcome == .denied || decisionRecord.executionOutcome == .cancelled {
                let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
                decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
                if shouldPersist {
                    await decisionPersistence.persist(decisionRecord)
                }
            } else {
                // Mark as planned (not yet executed)
                decisionRecord = decisionRecord.with(shouldPersist: false)
            }
            
            return (plan: plan, record: decisionRecord)
        }
        
        // 2. Model selection
        logger.info("CognitiveEngine: MODEL SELECTION starting (preferred: \(preferredModelID ?? "none"))")
        let modelSelection = await modelOrchestrator.selectModelForEmailCommand(
            preferredModelID: preferredModelID
        )
        
        logger.info("CognitiveEngine: MODEL SELECTED: \(modelSelection.provider):\(modelSelection.model) (reasoning: \(modelSelection.reasoning))")
        
        guard modelSelection.provider != "none" else {
            logger.error("CognitiveEngine: NO MODELS AVAILABLE")
            let plan = CognitivePlan(
                intents: [.clarify(question: "No AI models available. Please check Settings → Local Models.", options: [])],
                riskLevel: .low,
                confidence: 0.0,
                reasoning: "No models available"
            )
            decisionRecord = decisionRecord.with(
                chosenProvider: "none",
                chosenModel: "",
                confidence: 0.0,
                reasoningSummary: "No models available",
                executionOutcome: .failed,
                errorDetail: "No models available"
            )
            // Persist failure for diagnostics
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (plan: plan, record: decisionRecord)
        }
        
        decisionRecord = decisionRecord.with(
            chosenProvider: modelSelection.provider,
            chosenModel: modelSelection.model,
            alternativesConsidered: modelSelection.alternatives,
            selectionReasoning: modelSelection.reasoning,
            modelExecutionMode: modelSelection.mode,
            escalationOccurred: modelSelection.escalationReason != nil,
            escalationReason: modelSelection.escalationReason,
            estimatedCostCents: modelSelection.estimatedCostCents
        )
        
        // 3. Interpretation execution (unified through ModelOrchestrator)
        let emailContext = EmailCommandContext(
            folderName: context.folderName,
            folderEmailCount: context.folderEmailCount,
            selectedEmailID: context.selectedEmailID,
            selectedEmailSender: context.selectedEmailSender,
            selectedEmailSubject: context.selectedEmailSubject,
            visibleEmails: context.visibleEmailSummaries.enumerated().map { index, summary in
                let parts = summary.split(separator: ":", maxSplits: 1).map(String.init)
                let sender = parts.first ?? ""
                let subject = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                let id = index < context.visibleEmailIDs.count ? context.visibleEmailIDs[index] : UUID().uuidString
                return EmailSummaryItem(id: id, sender: sender, subject: subject)
            },
            recentLedgerEntries: []
        )
        
        let systemPrompt = EmailCommandInterpreter.buildSystemPrompt(context: emailContext)
        logger.info("CognitiveEngine: INTERPRETATION EXECUTION starting via ModelOrchestrator with \(modelSelection.provider):\(modelSelection.model)")
        let interpretationResult: (output: String, record: DecisionRecord)
        do {
            interpretationResult = try await modelOrchestrator.executeWithFallback(
                prompt: command,
                systemPrompt: systemPrompt,
                preferredProvider: modelSelection.provider,
                preferredModel: modelSelection.model,
                localFirst: true,
                label: "email_command_interpretation",
                initiator: "email_command"
            )
        } catch {
            logger.error("CognitiveEngine: Interpretation execution failed: \(error.localizedDescription)")
            let plan = CognitivePlan(
                intents: [.clarify(question: "I couldn't run interpretation for that command. Please try again.", options: [])],
                riskLevel: .low,
                confidence: 0.0,
                reasoning: "Interpretation execution failure"
            )
            decisionRecord = decisionRecord.with(
                executionOutcome: .failed,
                errorDetail: "Interpretation execution failed: \(error.localizedDescription)"
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (plan: plan, record: decisionRecord)
        }
        
        let intents = EmailCommandInterpreter.parseIntents(from: interpretationResult.output)
        decisionRecord = decisionRecord.with(
            chosenProvider: interpretationResult.record.chosenProvider,
            chosenModel: interpretationResult.record.chosenModel,
            modelExecutionMode: interpretationResult.record.modelExecutionMode,
            escalationOccurred: interpretationResult.record.escalationOccurred,
            escalationReason: interpretationResult.record.escalationReason,
            fallbackUsed: interpretationResult.record.fallbackUsed,
            fallbackPath: interpretationResult.record.fallbackPath,
            retryCount: interpretationResult.record.retryCount,
            actualTokensUsed: interpretationResult.record.actualTokensUsed
        )
        // Preserve quality-gate / execution trace from interpretation (trust UX + learning consumers).
        decisionRecord = decisionRecord.with(
            qualityGrade: interpretationResult.record.qualityGrade,
            refinementScore: interpretationResult.record.refinementScore,
            qualityIssues: interpretationResult.record.qualityIssues,
            qualitySource: interpretationResult.record.qualitySource,
            verifierOutcome: interpretationResult.record.verifierOutcome
        )
        
        logger.info("CognitiveEngine: INTENT EXTRACTION complete - \(intents.count) intent(s) parsed")
        
        // Guard against empty intents (crash prevention)
        guard !intents.isEmpty else {
            logger.warning("CognitiveEngine: LLM returned empty intents - converting to clarify")
            let plan = CognitivePlan(
                intents: [.clarify(question: "I couldn't understand that command. Could you rephrase it?", options: [])],
                riskLevel: .low,
                confidence: 0.0,
                reasoning: "Empty intent array from LLM interpretation"
            )
            decisionRecord = decisionRecord.with(
                confidence: 0.0,
                reasoningSummary: "INTENT EXTRACTION failed: returned empty intents",
                confidenceSource: "model",
                executionOutcome: .failed,
                errorDetail: "Interpretation output returned no intents"
            )
            // Persist failure for diagnostics
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (plan: plan, record: decisionRecord)
        }
        
        // Lightweight plan quality checks to avoid ambiguous or low-value decisions
        if intents.count > 1, intents.contains(where: {
            if case .clarify = $0 { return true }
            return false
        }) {
            let plan = CognitivePlan(
                intents: [.clarify(question: "I found conflicting interpretations. Could you clarify what you want to do?", options: ["archive selected", "delete selected", "summarize selected"])],
                riskLevel: .low,
                confidence: 0.0,
                reasoning: "Ambiguous mixed clarify/action intent set"
            )
            decisionRecord = decisionRecord.with(
                confidence: 0.0,
                reasoningSummary: "Ambiguous intent set detected",
                confidenceSource: "heuristic",
                executionOutcome: .failed,
                errorDetail: "Mixed clarify and actionable intents"
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (plan: plan, record: decisionRecord)
        }

        let executionIntents = intents.map { ExecutionIntent.from($0) }
        let riskLevel = determineRiskLevel(executionIntents)
        let confidence = max(0.3, min(0.95, interpretationResult.record.confidence))
        
        let hasDestructive = executionIntents.contains(where: { $0.isDestructive })
        if hasDestructive {
            logger.warning("CognitiveEngine: DESTRUCTIVE ACTION detected in interpretation")
        }
        
        decisionRecord = decisionRecord.with(
            confidence: confidence,
            reasoningSummary: "INTENT EXTRACTION via \(decisionRecord.chosenProvider):\(decisionRecord.chosenModel) - \(intents.count) intent(s), risk: \(riskLevel)",
            confidenceSource: "model"
        )
        
        // 4. Safety evaluation
        var safetyResult = SafetyGateway.SafetyResult(
            outcome: .approved,
            policyDecision: nil,
            policyReason: nil,
            validationErrors: [],
            requiresVerification: false
        )
        
        for execIntent in executionIntents {
            let result = safetyGateway.evaluate(execIntent, context: context)
            if result.outcome == .denied {
                logger.warning("CognitiveEngine: SAFETY DENIAL - \(result.policyReason ?? result.validationErrors.joined(separator: ", "))")
                safetyResult = result
                break
            } else if result.outcome == .asked {
                logger.info("CognitiveEngine: SAFETY ASK - requires user confirmation")
                safetyResult = result
            }
        }
        
        decisionRecord = decisionRecord.with(
            safetyOutcome: safetyResult.outcome,
            policyDecision: safetyResult.policyDecision,
            policyReason: safetyResult.policyReason
        )
        
        if safetyResult.outcome == .denied {
            decisionRecord = decisionRecord.with(
                executionOutcome: .cancelled,
                errorDetail: "Safety denied: \(safetyResult.policyReason ?? safetyResult.validationErrors.joined(separator: ", "))"
            )
        }
        
        // 5. Verification (for destructive/ambiguous actions)
        var verifierResult: VerifierLayer.VerificationResult? = nil
        if safetyResult.requiresVerification || executionIntents.contains(where: { $0.isDestructive }) {
            logger.info("CognitiveEngine: VERIFIER starting across \(executionIntents.count) intent(s)")
            var outcomes: [VerifierLayer.VerificationResult] = []
            for executionIntent in executionIntents where executionIntent.isDestructive || executionIntent.requiresVerification {
                let result = await verifierLayer.verify(
                    executionIntent,
                    originalIntents: intents,
                    context: context
                )
                outcomes.append(result)
            }
            
            if outcomes.contains(where: { $0.outcome == .failed }) {
                verifierResult = outcomes.first(where: { $0.outcome == .failed })
            } else if outcomes.contains(where: { $0.outcome == .ambiguous }) {
                verifierResult = outcomes.first(where: { $0.outcome == .ambiguous })
            } else {
                verifierResult = outcomes.first ?? VerifierLayer.VerificationResult(outcome: .skipped, reasoning: "No intents required verification", alternateModelUsed: false, confidenceAdjustment: 0.0)
            }
            
            if let verifier = verifierResult {
                switch verifier.outcome {
                case .passed:
                    logger.info("CognitiveEngine: VERIFIER PASSED - \(verifier.reasoning)")
                case .failed:
                    logger.warning("CognitiveEngine: VERIFIER FAILED - \(verifier.reasoning)")
                case .ambiguous:
                    logger.warning("CognitiveEngine: VERIFIER AMBIGUOUS - \(verifier.reasoning)")
                case .skipped:
                    logger.info("CognitiveEngine: VERIFIER SKIPPED")
                }
            }
            
            if let verifier = verifierResult {
                decisionRecord = decisionRecord.with(
                    verifierOutcome: verifier.outcome
                )
                let adjustedConfidence = max(0.0, min(1.0, decisionRecord.confidence + verifier.confidenceAdjustment))
                decisionRecord = decisionRecord.with(
                    confidence: adjustedConfidence,
                    confidenceSource: verifier.confidenceAdjustment == 0 ? decisionRecord.confidenceSource : "verifier"
                )
                
                // If verifier failed or ambiguous, mark execution as cancelled/partial
                if verifier.outcome == .failed {
                    decisionRecord = decisionRecord.with(
                        executionOutcome: .cancelled,
                        errorDetail: "Verifier failed: \(verifier.reasoning)"
                    )
                } else if verifier.outcome == .ambiguous {
                    decisionRecord = decisionRecord.with(
                        executionOutcome: .partial,
                        errorDetail: "Verifier ambiguous: \(verifier.reasoning)"
                    )
                }
            }
        }
        
        // 6. Build plan
        let plan = CognitivePlan(
            intents: intents,
            requiredCapabilities: ["email_mutation"],
            riskLevel: riskLevel,
            confidence: confidence,
            reasoning: "Interpreted via \(modelSelection.provider):\(modelSelection.model)"
        )
        
        // 7. Determine persistence (pre-execution state)
        // Do NOT persist yet if execution will occur - only persist safety-denied/cancelled records
        // Execution will finalize the record in EmailCommandBarViewModel.executeAll
        let isBlocked = decisionRecord.safetyOutcome == .denied || decisionRecord.executionOutcome == .cancelled || decisionRecord.executionOutcome == .partial
        if isBlocked {
            // Safety-blocked or verifier-blocked: persist immediately (no execution will occur)
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                logger.info("CognitiveEngine: PERSISTING DecisionRecord (id: \(decisionRecord.id)) - safety/verifier blocked, no execution")
                await decisionPersistence.persist(decisionRecord)
            }
        } else {
            // Planned state: mark as not yet persisted (will be finalized after execution)
            decisionRecord = decisionRecord.with(shouldPersist: false)
            logger.debug("CognitiveEngine: DecisionRecord PLANNED (id: \(decisionRecord.id)) - awaiting execution before persistence")
        }
        
        logger.info("CognitiveEngine: COMPLETE - plan with \(plan.intents.count) intent(s), record id: \(decisionRecord.id), outcome: \(decisionRecord.executionOutcome.rawValue)")
        
        return (plan: plan, record: decisionRecord)
    }
    
    private func determineRiskLevel(_ intents: [ExecutionIntent]) -> CognitivePlan.RiskLevel {
        if intents.contains(where: { $0.isDestructive }) {
            return .high
        }
        if intents.contains(where: { $0.requiresVerification }) {
            return .medium
        }
        return .low
    }

    /// Process task-intake interpretation through the cognitive layer.
    /// This aligns decision/routing/recording for intake understanding without migrating execution runtime.
    func processTaskInterpretation(
        prompt: String,
        context: CognitiveContext,
        purpose: String,
        preferredModelID: String? = nil,
        affectedTaskID: UUID? = nil
    ) async -> (output: String, record: DecisionRecord) {
        var decisionRecord = DecisionRecord(
            initiator: "task_intake",
            sourceCommand: prompt,
            chosenProvider: "unknown",
            chosenModel: "unknown",
            modelExecutionMode: "local",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.6,
            reasoningSummary: "Processing task intake request",
            confidenceSource: "heuristic",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded
        )

        let modelSelection = await modelOrchestrator.selectModelForTaskInterpretation(
            preferredModelID: preferredModelID
        )
        decisionRecord = decisionRecord.with(
            chosenProvider: modelSelection.provider,
            chosenModel: modelSelection.model,
            alternativesConsidered: modelSelection.alternatives,
            selectionReasoning: modelSelection.reasoning,
            modelExecutionMode: modelSelection.mode,
            escalationOccurred: modelSelection.escalationReason != nil,
            escalationReason: modelSelection.escalationReason,
            estimatedCostCents: modelSelection.estimatedCostCents
        )

        guard modelSelection.provider != "none" else {
            decisionRecord = decisionRecord.with(
                chosenProvider: "none",
                chosenModel: "",
                confidence: 0.0,
                reasoningSummary: "No model available for task intake interpretation",
                confidenceSource: "heuristic",
                executionOutcome: .failed,
                errorDetail: "No models available"
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (output: "", record: decisionRecord)
        }

        let systemPrompt = Self.buildTaskInterpretationSystemPrompt(context: context, purpose: purpose)
        do {
            let execution = try await modelOrchestrator.executeWithFallback(
                prompt: prompt,
                systemPrompt: systemPrompt,
                preferredProvider: modelSelection.provider,
                preferredModel: modelSelection.model,
                localFirst: true,
                label: "task_intake_\(purpose)",
                initiator: "task_intake"
            )
            var affected: [String] = []
            if let affectedTaskID {
                affected.append("task:\(affectedTaskID.uuidString)")
            }
            decisionRecord = decisionRecord.with(
                chosenProvider: execution.record.chosenProvider,
                chosenModel: execution.record.chosenModel,
                modelExecutionMode: execution.record.modelExecutionMode,
                escalationOccurred: execution.record.escalationOccurred,
                escalationReason: execution.record.escalationReason,
                confidence: execution.record.confidence,
                reasoningSummary: "Task intake \(purpose) interpreted via \(execution.record.chosenProvider):\(execution.record.chosenModel)",
                confidenceSource: "model",
                fallbackUsed: execution.record.fallbackUsed,
                fallbackPath: execution.record.fallbackPath,
                retryCount: execution.record.retryCount,
                executionOutcome: execution.record.executionOutcome,
                affectedResourceIDs: affected,
                actualTokensUsed: execution.record.actualTokensUsed
            )
            decisionRecord = decisionRecord.with(
                qualityGrade: execution.record.qualityGrade,
                refinementScore: execution.record.refinementScore,
                qualityIssues: execution.record.qualityIssues,
                qualitySource: execution.record.qualitySource,
                verifierOutcome: execution.record.verifierOutcome
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            await decisionPersistence.persist(decisionRecord)
            return (output: execution.output, record: decisionRecord)
        } catch {
            decisionRecord = decisionRecord.with(
                confidence: 0.0,
                reasoningSummary: "Task intake \(purpose) interpretation failed",
                confidenceSource: "model",
                executionOutcome: .failed,
                errorDetail: error.localizedDescription
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (output: "", record: decisionRecord)
        }
    }

    private static func buildTaskInterpretationSystemPrompt(context: CognitiveContext, purpose: String) -> String {
        var lines: [String] = []
        lines.append("You are helping with task intake understanding in GUS.")
        lines.append("Purpose: \(purpose).")
        if let projectName = context.projectName {
            lines.append("Project: \(projectName).")
        }
        if let taskTitle = context.taskTitle {
            lines.append("Task: \(taskTitle).")
        }
        if let taskSpecSummary = context.taskSpecSummary, !taskSpecSummary.isEmpty {
            lines.append("Existing task spec summary: \(taskSpecSummary)")
        }
        if !context.taskSuccessCriteria.isEmpty {
            lines.append("Success criteria:")
            context.taskSuccessCriteria.prefix(8).forEach { lines.append("- \($0)") }
        }
        if !context.recentTaskMessages.isEmpty {
            lines.append("Recent task messages:")
            context.recentTaskMessages.prefix(8).forEach { lines.append("- \($0)") }
        }
        if !context.attachmentSummaries.isEmpty {
            lines.append("Attachment summaries:")
            context.attachmentSummaries.prefix(6).forEach { lines.append("- \($0)") }
        }
        if !context.projectIntelSnippets.isEmpty {
            lines.append("Project intelligence snippets:")
            context.projectIntelSnippets.prefix(8).forEach { lines.append("- \($0)") }
        }
        lines.append("Return only the requested JSON output shape for this task-intake purpose.")
        return lines.joined(separator: "\n")
    }

    /// Process task pipeline investigation/decomposition through the cognitive layer.
    /// This aligns decision/routing/recording for pipeline phases without migrating execution runtime.
    func processTaskPipelineInterpretation(
        prompt: String,
        context: CognitiveContext,
        purpose: String,
        preferredModelID: String? = nil,
        affectedTaskID: UUID? = nil,
        roleCatalog: String? = nil,
        isSubtask: Bool = false
    ) async -> (output: String, record: DecisionRecord) {
        var decisionRecord = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: prompt,
            chosenProvider: "unknown",
            chosenModel: "unknown",
            modelExecutionMode: "local",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.6,
            reasoningSummary: "Processing task pipeline \(purpose) request",
            confidenceSource: "heuristic",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded
        )

        let modelSelection = await modelOrchestrator.selectModelForTaskInterpretation(
            preferredModelID: preferredModelID
        )
        decisionRecord = decisionRecord.with(
            chosenProvider: modelSelection.provider,
            chosenModel: modelSelection.model,
            alternativesConsidered: modelSelection.alternatives,
            selectionReasoning: modelSelection.reasoning,
            modelExecutionMode: modelSelection.mode,
            escalationOccurred: modelSelection.escalationReason != nil,
            escalationReason: modelSelection.escalationReason,
            estimatedCostCents: modelSelection.estimatedCostCents
        )

        guard modelSelection.provider != "none" else {
            decisionRecord = decisionRecord.with(
                chosenProvider: "none",
                chosenModel: "",
                confidence: 0.0,
                reasoningSummary: "No model available for task pipeline \(purpose)",
                confidenceSource: "heuristic",
                executionOutcome: .failed,
                errorDetail: "No models available"
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (output: "", record: decisionRecord)
        }

        let systemPrompt = Self.buildTaskPipelineSystemPrompt(context: context, purpose: purpose, roleCatalog: roleCatalog, isSubtask: isSubtask)
        do {
            let execution = try await modelOrchestrator.executeWithFallback(
                prompt: prompt,
                systemPrompt: systemPrompt,
                preferredProvider: modelSelection.provider,
                preferredModel: modelSelection.model,
                localFirst: true,
                label: "task_pipeline_\(purpose)",
                initiator: "task_pipeline"
            )
            var affected: [String] = []
            if let affectedTaskID {
                affected.append("task:\(affectedTaskID.uuidString)")
            }
            decisionRecord = decisionRecord.with(
                chosenProvider: execution.record.chosenProvider,
                chosenModel: execution.record.chosenModel,
                modelExecutionMode: execution.record.modelExecutionMode,
                escalationOccurred: execution.record.escalationOccurred,
                escalationReason: execution.record.escalationReason,
                confidence: execution.record.confidence,
                reasoningSummary: "Task pipeline \(purpose) interpreted via \(execution.record.chosenProvider):\(execution.record.chosenModel)",
                confidenceSource: "model",
                fallbackUsed: execution.record.fallbackUsed,
                fallbackPath: execution.record.fallbackPath,
                retryCount: execution.record.retryCount,
                executionOutcome: execution.record.executionOutcome,
                affectedResourceIDs: affected,
                actualTokensUsed: execution.record.actualTokensUsed
            )
            decisionRecord = decisionRecord.with(
                qualityGrade: execution.record.qualityGrade,
                refinementScore: execution.record.refinementScore,
                qualityIssues: execution.record.qualityIssues,
                qualitySource: execution.record.qualitySource,
                verifierOutcome: execution.record.verifierOutcome
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            await decisionPersistence.persist(decisionRecord)
            return (output: execution.output, record: decisionRecord)
        } catch {
            decisionRecord = decisionRecord.with(
                confidence: 0.0,
                reasoningSummary: "Task pipeline \(purpose) interpretation failed",
                confidenceSource: "model",
                executionOutcome: .failed,
                errorDetail: error.localizedDescription
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (output: "", record: decisionRecord)
        }
    }

    /// Which runtime seam the first cognitive generation call replaces (for DecisionRecord comparison text).
    enum StepExecutionRuntimeFirstCallPath: String, Sendable {
        /// `FallbackChainExecutor.execute` first call inside `executeSteps` smart path.
        case smartFallbackChain
        /// `APIProviderExecutor.execute` first call inside legacy provider loop.
        case legacyProviderLoop
    }

    /// Process task pipeline step execution through the cognitive layer.
    /// This aligns runtime step generation decisions with the cognitive decision infrastructure.
    func processTaskPipelineStepExecution(
        prompt: String,
        context: CognitiveContext,
        stepNumber: Int,
        stepTitle: String,
        preferredProvider: String? = nil,
        preferredModel: String? = nil,
        affectedTaskID: UUID? = nil,
        affectedStepID: UUID? = nil,
        legacyPreferredProvider: String? = nil,
        legacyPreferredModel: String? = nil,
        firstCallRuntimePath: StepExecutionRuntimeFirstCallPath = .smartFallbackChain,
        stepType: ModelRouter.StepType? = nil,
        stepComplexity: ModelRouter.StepComplexity? = nil,
        personalityID: String? = nil
    ) async -> (output: String, record: DecisionRecord) {
        var decisionRecord = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: prompt,
            chosenProvider: "unknown",
            chosenModel: "unknown",
            modelExecutionMode: "local",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.6,
            reasoningSummary: "Processing task pipeline step execution (step \(stepNumber): \(stepTitle))",
            confidenceSource: "heuristic",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded
        )

        // Build comparison context: path-specific + would-have-used provider/model
        var comparisonContext: [String] = []
        switch firstCallRuntimePath {
        case .smartFallbackChain:
            comparisonContext.append("Cognitive replaced smart-path first call (FallbackChainExecutor)")
        case .legacyProviderLoop:
            comparisonContext.append("Cognitive replaced legacy-path first call (APIProviderExecutor provider loop)")
        }
        if let legacyProv = legacyPreferredProvider, let legacyMod = legacyPreferredModel {
            comparisonContext.append("Would-have-used first call: \(legacyProv):\(legacyMod)")
        }
        if let prefProv = preferredProvider, let prefMod = preferredModel {
            comparisonContext.append("Orchestrator preferred hint: \(prefProv):\(prefMod)")
        }
        
        // Add step-aware routing context (brain unification Phase A)
        var routingContext: [String] = []
        if let stepType = stepType, let stepComplexity = stepComplexity {
            routingContext.append("Step-aware routing: type=\(stepType.rawValue), complexity=\(stepComplexity.rawValue)")
        }
        if let personalityID = personalityID {
            routingContext.append("personality=\(personalityID)")
        }

        // Use step-aware routing if step type/complexity are provided (brain unification Phase A)
        let modelSelection: ModelOrchestrator.ModelSelection
        if let stepType = stepType, let stepComplexity = stepComplexity {
            modelSelection = await modelOrchestrator.selectModelForStepExecution(
                stepType: stepType,
                complexity: stepComplexity,
                personalityID: personalityID,
                preferredModelID: preferredModel,
                forceLocal: false
            )
        } else {
            // Fallback to simple routing for backward compatibility
            modelSelection = await modelOrchestrator.selectModelForTaskInterpretation(
                preferredModelID: preferredModel
            )
        }
        // Build comprehensive routing reasoning
        var reasoningParts: [String] = []
        reasoningParts.append(modelSelection.reasoning)
        if !routingContext.isEmpty {
            reasoningParts.append(routingContext.joined(separator: "; "))
        }
        if !comparisonContext.isEmpty {
            reasoningParts.append("Comparison: \(comparisonContext.joined(separator: "; "))")
        }
        
        decisionRecord = decisionRecord.with(
            chosenProvider: modelSelection.provider,
            chosenModel: modelSelection.model,
            alternativesConsidered: modelSelection.alternatives,
            selectionReasoning: reasoningParts.joined(separator: " | "),
            modelExecutionMode: modelSelection.mode,
            escalationOccurred: modelSelection.escalationReason != nil,
            escalationReason: modelSelection.escalationReason,
            estimatedCostCents: modelSelection.estimatedCostCents
        )

        guard modelSelection.provider != "none" else {
            decisionRecord = decisionRecord.with(
                chosenProvider: "none",
                chosenModel: "",
                confidence: 0.0,
                reasoningSummary: "No model available for task pipeline step execution",
                confidenceSource: "heuristic",
                executionOutcome: .failed,
                errorDetail: "No models available"
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (output: "", record: decisionRecord)
        }

        let systemPrompt = Self.buildTaskPipelineStepSystemPrompt(context: context, stepNumber: stepNumber, stepTitle: stepTitle)
        do {
            let execution = try await modelOrchestrator.executeWithFallback(
                prompt: prompt,
                systemPrompt: systemPrompt,
                preferredProvider: modelSelection.provider,
                preferredModel: modelSelection.model,
                localFirst: true,
                label: "task_pipeline_step_\(stepNumber)",
                initiator: "task_pipeline"
            )
            var affected: [String] = []
            if let affectedTaskID {
                affected.append("task:\(affectedTaskID.uuidString)")
            }
            if let affectedStepID {
                affected.append("step:\(affectedStepID.uuidString)")
            }
            var successSummary = "Task pipeline step \(stepNumber) executed via \(execution.record.chosenProvider):\(execution.record.chosenModel)"
            switch firstCallRuntimePath {
            case .smartFallbackChain:
                successSummary += " | Smart path: FallbackChainExecutor first-call skipped"
            case .legacyProviderLoop:
                successSummary += " | Legacy path: APIProviderExecutor first-call skipped"
            }
            if !routingContext.isEmpty {
                successSummary += " | \(routingContext.joined(separator: "; "))"
            }
            if !comparisonContext.isEmpty {
                successSummary += " | \(comparisonContext.joined(separator: "; "))"
            }
            decisionRecord = decisionRecord.with(
                chosenProvider: execution.record.chosenProvider,
                chosenModel: execution.record.chosenModel,
                modelExecutionMode: execution.record.modelExecutionMode,
                escalationOccurred: execution.record.escalationOccurred,
                escalationReason: execution.record.escalationReason,
                confidence: execution.record.confidence,
                reasoningSummary: successSummary,
                confidenceSource: "model",
                fallbackUsed: execution.record.fallbackUsed,
                fallbackPath: execution.record.fallbackPath,
                retryCount: execution.record.retryCount,
                executionOutcome: execution.record.executionOutcome,
                affectedResourceIDs: affected,
                actualTokensUsed: execution.record.actualTokensUsed
            )
            decisionRecord = decisionRecord.with(
                qualityGrade: execution.record.qualityGrade,
                refinementScore: execution.record.refinementScore,
                qualityIssues: execution.record.qualityIssues,
                qualitySource: execution.record.qualitySource,
                verifierOutcome: execution.record.verifierOutcome
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            await decisionPersistence.persist(decisionRecord)
            return (output: execution.output, record: decisionRecord)
        } catch {
            decisionRecord = decisionRecord.with(
                confidence: 0.0,
                reasoningSummary: "Task pipeline step \(stepNumber) execution failed",
                confidenceSource: "model",
                executionOutcome: .failed,
                errorDetail: error.localizedDescription
            )
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (output: "", record: decisionRecord)
        }
    }

    private static func buildTaskPipelineSystemPrompt(context: CognitiveContext, purpose: String, roleCatalog: String? = nil, isSubtask: Bool = false) -> String {
        var lines: [String] = []
        lines.append("You are helping with task pipeline \(purpose) in GUS.")
        if let projectName = context.projectName {
            lines.append("Project: \(projectName).")
        }
        if let taskTitle = context.taskTitle {
            lines.append("Task: \(taskTitle).")
        }
        if let taskSpecSummary = context.taskSpecSummary, !taskSpecSummary.isEmpty {
            lines.append("Task spec summary: \(taskSpecSummary)")
        }
        if !context.taskSuccessCriteria.isEmpty {
            lines.append("Success criteria:")
            context.taskSuccessCriteria.prefix(8).forEach { lines.append("- \($0)") }
        }
        if !context.recentTaskMessages.isEmpty {
            lines.append("Recent task messages:")
            context.recentTaskMessages.prefix(8).forEach { lines.append("- \($0)") }
        }
        if !context.attachmentSummaries.isEmpty {
            lines.append("Attachment summaries:")
            context.attachmentSummaries.prefix(6).forEach { lines.append("- \($0)") }
        }
        if !context.projectIntelSnippets.isEmpty {
            lines.append("Project intelligence snippets:")
            context.projectIntelSnippets.prefix(8).forEach { lines.append("- \($0)") }
        }
        
        // Decompose-specific additions
        if purpose == "decompose" {
            if let roles = roleCatalog, !roles.isEmpty {
                lines.append("\nAVAILABLE ROLES (use these slugs in suggestedRole for parallel mode):")
                lines.append(roles)
            }
            if isSubtask {
                lines.append("\nNOTE: This is a subtask — only sequential mode is available.")
            }
        }
        
        lines.append("Return only the requested JSON output shape for this task pipeline \(purpose) purpose.")
        return lines.joined(separator: "\n")
    }

    private static func buildTaskPipelineStepSystemPrompt(context: CognitiveContext, stepNumber: Int, stepTitle: String) -> String {
        var lines: [String] = []
        lines.append("You are executing step \(stepNumber) of a multi-step task in GUS.")
        if let projectName = context.projectName {
            lines.append("Project: \(projectName).")
        }
        if let taskTitle = context.taskTitle {
            lines.append("Task: \(taskTitle).")
        }
        lines.append("Step: \(stepTitle)")
        if let taskSpecSummary = context.taskSpecSummary, !taskSpecSummary.isEmpty {
            lines.append("Task spec summary: \(taskSpecSummary)")
        }
        if !context.taskSuccessCriteria.isEmpty {
            lines.append("Success criteria:")
            context.taskSuccessCriteria.prefix(8).forEach { lines.append("- \($0)") }
        }
        if let taskHistory = context.taskHistory, !taskHistory.isEmpty {
            lines.append("Previous step results:")
            taskHistory.prefix(3).forEach { lines.append("- \($0)") }
        }
        if !context.recentTaskMessages.isEmpty {
            lines.append("Recent task messages:")
            context.recentTaskMessages.prefix(6).forEach { lines.append("- \($0)") }
        }
        if !context.attachmentSummaries.isEmpty {
            lines.append("Attachment summaries:")
            context.attachmentSummaries.prefix(6).forEach { lines.append("- \($0)") }
        }
        if !context.projectIntelSnippets.isEmpty {
            lines.append("Project intelligence snippets:")
            context.projectIntelSnippets.prefix(6).forEach { lines.append("- \($0)") }
        }
        lines.append("Return your response as JSON with files, commands, summary, and confidence fields as specified in the prompt.")
        return lines.joined(separator: "\n")
    }
}

// Helper extension for DecisionRecord immutability
extension DecisionRecord {
    func with(
        chosenProvider: String? = nil,
        chosenModel: String? = nil,
        alternativesConsidered: [String]? = nil,
        selectionReasoning: String? = nil,
        modelExecutionMode: String? = nil,
        escalationOccurred: Bool? = nil,
        escalationReason: String?? = nil,
        confidence: Double? = nil,
        reasoningSummary: String? = nil,
        confidenceSource: String? = nil,
        fallbackUsed: Bool? = nil,
        fallbackPath: [String]?? = nil,
        retryCount: Int? = nil,
        safetyOutcome: SafetyOutcome? = nil,
        policyDecision: String?? = nil,
        policyReason: String?? = nil,
        verifierOutcome: VerifierOutcome?? = nil,
        executionOutcome: ExecutionOutcome? = nil,
        affectedResourceIDs: [String]? = nil,
        errorDetail: String?? = nil,
        estimatedCostCents: Double? = nil,
        actualTokensUsed: Int?? = nil,
        shouldPersist: Bool? = nil,
        persistedAt: Date?? = nil
    ) -> DecisionRecord {
        DecisionRecord(
            id: self.id,
            timestamp: self.timestamp,
            initiator: self.initiator,
            sourceCommand: self.sourceCommand,
            chosenProvider: chosenProvider ?? self.chosenProvider,
            chosenModel: chosenModel ?? self.chosenModel,
            alternativesConsidered: alternativesConsidered ?? self.alternativesConsidered,
            selectionReasoning: selectionReasoning ?? self.selectionReasoning,
            modelExecutionMode: modelExecutionMode ?? self.modelExecutionMode,
            escalationOccurred: escalationOccurred ?? self.escalationOccurred,
            escalationReason: escalationReason ?? self.escalationReason,
            confidence: confidence ?? self.confidence,
            reasoningSummary: reasoningSummary ?? self.reasoningSummary,
            confidenceSource: confidenceSource ?? self.confidenceSource,
            fallbackUsed: fallbackUsed ?? self.fallbackUsed,
            fallbackPath: fallbackPath ?? self.fallbackPath,
            retryCount: retryCount ?? self.retryCount,
            safetyOutcome: safetyOutcome ?? self.safetyOutcome,
            policyDecision: policyDecision ?? self.policyDecision,
            policyReason: policyReason ?? self.policyReason,
            verifierOutcome: verifierOutcome ?? self.verifierOutcome,
            qualityGrade: self.qualityGrade,
            refinementScore: self.refinementScore,
            qualityIssues: self.qualityIssues,
            qualitySource: self.qualitySource,
            executionOutcome: executionOutcome ?? self.executionOutcome,
            affectedResourceIDs: affectedResourceIDs ?? self.affectedResourceIDs,
            errorDetail: errorDetail ?? self.errorDetail,
            estimatedCostCents: estimatedCostCents ?? self.estimatedCostCents,
            actualTokensUsed: actualTokensUsed ?? self.actualTokensUsed,
            shouldPersist: shouldPersist ?? self.shouldPersist,
            persistedAt: persistedAt ?? self.persistedAt
        )
    }
}
