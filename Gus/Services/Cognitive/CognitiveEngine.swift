import Foundation
import SwiftData
import OSLog

/// Single entry point for the cognitive layer.
/// Coordinates interpretation, model selection, safety, verification, and execution.
@MainActor
final class CognitiveEngine: @unchecked Sendable {
    private let modelOrchestrator: ModelOrchestrator
    private let safetyGateway: SafetyGateway
    private let contextBuilder: ContextBuilder.Type
    private let skillEngine: SkillEngine
    private let verifierLayer: VerifierLayer
    private let decisionPersistence: DecisionPersistence
    private let logger = Logger(subsystem: "com.gus", category: "CognitiveEngine")
    
    // Adapters to existing email services
    private let emailInterpreter: EmailCommandInterpreter?
    
    init(
        modelOrchestrator: ModelOrchestrator,
        safetyGateway: SafetyGateway,
        skillEngine: SkillEngine,
        verifierLayer: VerifierLayer,
        decisionPersistence: DecisionPersistence,
        emailInterpreter: EmailCommandInterpreter? = nil
    ) {
        self.modelOrchestrator = modelOrchestrator
        self.safetyGateway = safetyGateway
        self.contextBuilder = ContextBuilder.self
        self.skillEngine = skillEngine
        self.verifierLayer = verifierLayer
        self.decisionPersistence = decisionPersistence
        self.emailInterpreter = emailInterpreter
    }
    
    /// Process an email command through the cognitive layer.
    /// Returns a plan with intents and a DecisionRecord.
    func processEmailCommand(
        command: String,
        context: CognitiveContext,
        preferredModelID: String? = nil
    ) async -> (plan: CognitivePlan, record: DecisionRecord) {
        let startTime = Date()
        var decisionRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: command,
            chosenProvider: "unknown",
            chosenModel: "unknown",
            confidence: 0.5,
            reasoningSummary: "Processing email command",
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
                reasoningSummary: "SKILL FAST PATH: Matched skill pattern: \(skill.pattern)"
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
            estimatedCostCents: modelSelection.estimatedCostCents
        )
        
        // 3. LLM interpretation
        guard let interpreter = emailInterpreter else {
            logger.error("CognitiveEngine: Email interpreter not available")
            let plan = CognitivePlan(
                intents: [.clarify(question: "Email interpreter not available.", options: [])],
                riskLevel: .low,
                confidence: 0.0,
                reasoning: "Interpreter unavailable"
            )
            decisionRecord = decisionRecord.with(
                executionOutcome: .failed,
                errorDetail: "Email interpreter not available"
            )
            // Persist failure for diagnostics
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (plan: plan, record: decisionRecord)
        }
        
        let emailContext = EmailCommandContext(
            folderName: context.folderName,
            folderEmailCount: context.folderEmailCount,
            selectedEmailID: context.selectedEmailID,
            selectedEmailSender: context.selectedEmailSender,
            selectedEmailSubject: context.selectedEmailSubject,
            visibleEmails: context.visibleEmailIDs.map { EmailSummaryItem(id: $0, sender: "", subject: "") },
            recentLedgerEntries: []
        )
        
        let systemPrompt = EmailCommandInterpreter.buildSystemPrompt(context: emailContext)
        logger.info("CognitiveEngine: LLM INTERPRETATION starting with \(modelSelection.provider):\(modelSelection.model)")
        let intents = await interpreter.interpretWithSystemPrompt(
            command: command,
            systemPrompt: systemPrompt,
            modelID: modelSelection.model
        )
        
        logger.info("CognitiveEngine: LLM INTERPRETATION complete - \(intents.count) intent(s) generated")
        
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
                reasoningSummary: "LLM INTERPRETATION failed: returned empty intents",
                executionOutcome: .failed,
                errorDetail: "LLM interpretation returned no intents"
            )
            // Persist failure for diagnostics
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            return (plan: plan, record: decisionRecord)
        }
        
        let executionIntents = intents.map { ExecutionIntent.from($0) }
        let riskLevel = determineRiskLevel(executionIntents)
        let confidence = 0.7  // LLM interpretation confidence
        
        let hasDestructive = executionIntents.contains(where: { $0.isDestructive })
        if hasDestructive {
            logger.warning("CognitiveEngine: DESTRUCTIVE ACTION detected in interpretation")
        }
        
        decisionRecord = decisionRecord.with(
            confidence: confidence,
            reasoningSummary: "LLM INTERPRETATION via \(modelSelection.provider):\(modelSelection.model) - \(intents.count) intent(s), risk: \(riskLevel)"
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
            logger.info("CognitiveEngine: VERIFIER starting (destructive/requires verification)")
            // Safe access: executionIntents is guaranteed non-empty here (guarded above)
            if let firstIntent = executionIntents.first {
                verifierResult = await verifierLayer.verify(
                    firstIntent,
                    originalIntents: intents,
                    context: context
                )
            } else {
                logger.error("CognitiveEngine: VERIFIER called with empty executionIntents (should not happen)")
                // Fall through without verifier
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
}

// Helper extension for DecisionRecord immutability
extension DecisionRecord {
    func with(
        chosenProvider: String? = nil,
        chosenModel: String? = nil,
        alternativesConsidered: [String]? = nil,
        selectionReasoning: String? = nil,
        confidence: Double? = nil,
        reasoningSummary: String? = nil,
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
            confidence: confidence ?? self.confidence,
            reasoningSummary: reasoningSummary ?? self.reasoningSummary,
            fallbackUsed: fallbackUsed ?? self.fallbackUsed,
            fallbackPath: fallbackPath ?? self.fallbackPath,
            retryCount: retryCount ?? self.retryCount,
            safetyOutcome: safetyOutcome ?? self.safetyOutcome,
            policyDecision: policyDecision ?? self.policyDecision,
            policyReason: policyReason ?? self.policyReason,
            verifierOutcome: verifierOutcome ?? self.verifierOutcome,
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
