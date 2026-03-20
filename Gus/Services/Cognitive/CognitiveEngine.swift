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
            logger.info("CognitiveEngine: Skill matched: \(skill.pattern)")
            decisionRecord = decisionRecord.with(
                chosenProvider: "skill",
                chosenModel: skill.pattern,
                confidence: skill.confidence,
                reasoningSummary: "Matched skill pattern: \(skill.pattern)"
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
                    safetyResult = result
                    break
                } else if result.outcome == .asked {
                    safetyResult = result
                }
            }
            
            decisionRecord = decisionRecord.with(
                safetyOutcome: safetyResult.outcome,
                policyDecision: safetyResult.policyDecision,
                policyReason: safetyResult.policyReason
            )
            
            let plan = CognitivePlan(
                intents: skill.intents,
                requiredCapabilities: ["email_mutation"],
                riskLevel: riskLevel,
                confidence: skill.confidence,
                reasoning: "Skill pattern match: \(skill.pattern)"
            )
            
            // Determine if we should persist
            let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
            decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
            
            if shouldPersist {
                await decisionPersistence.persist(decisionRecord)
            }
            
            return (plan: plan, record: decisionRecord)
        }
        
        // 2. Model selection
        let modelSelection = await modelOrchestrator.selectModelForEmailCommand(
            preferredModelID: preferredModelID
        )
        
        guard modelSelection.provider != "none" else {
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
        let intents = await interpreter.interpretWithSystemPrompt(
            command: command,
            systemPrompt: systemPrompt,
            modelID: modelSelection.model
        )
        
        let executionIntents = intents.map { ExecutionIntent.from($0) }
        let riskLevel = determineRiskLevel(executionIntents)
        let confidence = 0.7  // LLM interpretation confidence
        
        decisionRecord = decisionRecord.with(
            confidence: confidence,
            reasoningSummary: "Interpreted via \(modelSelection.provider):\(modelSelection.model)"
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
                safetyResult = result
                break
            } else if result.outcome == .asked {
                safetyResult = result
            }
        }
        
        decisionRecord = decisionRecord.with(
            safetyOutcome: safetyResult.outcome,
            policyDecision: safetyResult.policyDecision,
            policyReason: safetyResult.policyReason
        )
        
        // 5. Verification (for destructive/ambiguous actions)
        var verifierResult: VerifierLayer.VerificationResult? = nil
        if safetyResult.requiresVerification || executionIntents.contains(where: { $0.isDestructive }) {
            verifierResult = await verifierLayer.verify(
                executionIntents.first ?? ExecutionIntent.from(intents[0]),
                originalIntents: intents,
                context: context
            )
            decisionRecord = decisionRecord.with(
                verifierOutcome: verifierResult?.outcome
            )
        }
        
        // 6. Build plan
        let plan = CognitivePlan(
            intents: intents,
            requiredCapabilities: ["email_mutation"],
            riskLevel: riskLevel,
            confidence: confidence,
            reasoning: "Interpreted via \(modelSelection.provider):\(modelSelection.model)"
        )
        
        // 7. Determine persistence
        let shouldPersist = decisionPersistence.shouldPersist(decisionRecord)
        decisionRecord = decisionRecord.with(shouldPersist: shouldPersist)
        
        if shouldPersist {
            await decisionPersistence.persist(decisionRecord)
        }
        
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
