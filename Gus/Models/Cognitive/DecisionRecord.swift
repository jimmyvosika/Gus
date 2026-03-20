import Foundation
import SwiftData

/// Records every AI decision made by the cognitive layer.
/// Used for transparency, debugging, trust, and learning.
struct DecisionRecord: Sendable {
    let id: UUID
    let timestamp: Date
    
    // Initiator/source
    let initiator: String              // "email_command", "task_pipeline", etc.
    let sourceCommand: String          // Original user input
    
    // Model selection
    let chosenProvider: String         // "ollama", "openai", etc.
    let chosenModel: String           // Model identifier
    let alternativesConsidered: [String]  // Other models that were available
    let selectionReasoning: String    // Why this model was chosen
    let modelExecutionMode: String    // "local" or "cloud"
    let escalationOccurred: Bool      // Did routing escalate from local preference to cloud?
    let escalationReason: String?
    
    // Confidence & reasoning
    let confidence: Double             // 0.0-1.0
    let reasoningSummary: String       // Brief explanation of the decision
    let confidenceSource: String       // "model", "verifier", "heuristic"
    
    // Fallback & retry
    let fallbackUsed: Bool             // Did we fall back to a different provider?
    let fallbackPath: [String]?        // Chain of providers tried
    let retryCount: Int               // Number of retries
    
    // Safety evaluation
    let safetyOutcome: SafetyOutcome
    let policyDecision: String?        // "approve", "deny", "ask"
    let policyReason: String?
    
    // Verifier outcome
    let verifierOutcome: VerifierOutcome?
    
    // Execution result
    let executionOutcome: ExecutionOutcome
    let affectedResourceIDs: [String]  // Email IDs, task IDs, etc.
    let errorDetail: String?
    
    // Cost tracking
    let estimatedCostCents: Double
    let actualTokensUsed: Int?
    
    // Persistence metadata
    let shouldPersist: Bool            // Whether this record should be persisted
    let persistedAt: Date?
    
    enum SafetyOutcome: String, Sendable {
        case approved
        case denied
        case asked
        case bypassed  // For non-mutating operations
    }
    
    enum VerifierOutcome: String, Sendable {
        case passed
        case failed
        case ambiguous
        case skipped
    }
    
    enum ExecutionOutcome: String, Sendable {
        case succeeded
        case failed
        case partial
        case cancelled
    }
    
    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        initiator: String,
        sourceCommand: String,
        chosenProvider: String,
        chosenModel: String,
        alternativesConsidered: [String] = [],
        selectionReasoning: String = "",
        modelExecutionMode: String = "local",
        escalationOccurred: Bool = false,
        escalationReason: String? = nil,
        confidence: Double,
        reasoningSummary: String,
        confidenceSource: String = "heuristic",
        fallbackUsed: Bool = false,
        fallbackPath: [String]? = nil,
        retryCount: Int = 0,
        safetyOutcome: SafetyOutcome,
        policyDecision: String? = nil,
        policyReason: String? = nil,
        verifierOutcome: VerifierOutcome? = nil,
        executionOutcome: ExecutionOutcome,
        affectedResourceIDs: [String] = [],
        errorDetail: String? = nil,
        estimatedCostCents: Double = 0,
        actualTokensUsed: Int? = nil,
        shouldPersist: Bool = false,
        persistedAt: Date? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.initiator = initiator
        self.sourceCommand = sourceCommand
        self.chosenProvider = chosenProvider
        self.chosenModel = chosenModel
        self.alternativesConsidered = alternativesConsidered
        self.selectionReasoning = selectionReasoning
        self.modelExecutionMode = modelExecutionMode
        self.escalationOccurred = escalationOccurred
        self.escalationReason = escalationReason
        self.confidence = confidence
        self.reasoningSummary = reasoningSummary
        self.confidenceSource = confidenceSource
        self.fallbackUsed = fallbackUsed
        self.fallbackPath = fallbackPath
        self.retryCount = retryCount
        self.safetyOutcome = safetyOutcome
        self.policyDecision = policyDecision
        self.policyReason = policyReason
        self.verifierOutcome = verifierOutcome
        self.executionOutcome = executionOutcome
        self.affectedResourceIDs = affectedResourceIDs
        self.errorDetail = errorDetail
        self.estimatedCostCents = estimatedCostCents
        self.actualTokensUsed = actualTokensUsed
        self.shouldPersist = shouldPersist
        self.persistedAt = persistedAt
    }
}

/// SwiftData model for persisting DecisionRecords
@Model
final class DecisionRecordEntity {
    @Attribute(.unique) var id: UUID
    var timestamp: Date
    
    var initiator: String
    var sourceCommand: String
    
    var chosenProvider: String
    var chosenModel: String
    var alternativesConsidered: Data  // JSON array
    var selectionReasoning: String
    var modelExecutionMode: String = "local"
    var escalationOccurred: Bool = false
    var escalationReason: String?
    
    var confidence: Double
    var reasoningSummary: String
    var confidenceSource: String = "heuristic"
    
    var fallbackUsed: Bool
    var fallbackPath: Data?  // JSON array
    var retryCount: Int
    
    var safetyOutcome: String
    var policyDecision: String?
    var policyReason: String?
    
    var verifierOutcome: String?
    
    var executionOutcome: String
    var affectedResourceIDs: Data  // JSON array
    var errorDetail: String?
    
    var estimatedCostCents: Double
    var actualTokensUsed: Int?
    
    init(from record: DecisionRecord) {
        self.id = record.id
        self.timestamp = record.timestamp
        self.initiator = record.initiator
        self.sourceCommand = record.sourceCommand
        self.chosenProvider = record.chosenProvider
        self.chosenModel = record.chosenModel
        self.alternativesConsidered = (try? JSONEncoder().encode(record.alternativesConsidered)) ?? Data()
        self.selectionReasoning = record.selectionReasoning
        self.modelExecutionMode = record.modelExecutionMode
        self.escalationOccurred = record.escalationOccurred
        self.escalationReason = record.escalationReason
        self.confidence = record.confidence
        self.reasoningSummary = record.reasoningSummary
        self.confidenceSource = record.confidenceSource
        self.fallbackUsed = record.fallbackUsed
        self.fallbackPath = record.fallbackPath.flatMap { try? JSONEncoder().encode($0) }
        self.retryCount = record.retryCount
        self.safetyOutcome = record.safetyOutcome.rawValue
        self.policyDecision = record.policyDecision
        self.policyReason = record.policyReason
        self.verifierOutcome = record.verifierOutcome?.rawValue
        self.executionOutcome = record.executionOutcome.rawValue
        self.affectedResourceIDs = (try? JSONEncoder().encode(record.affectedResourceIDs)) ?? Data()
        self.errorDetail = record.errorDetail
        self.estimatedCostCents = record.estimatedCostCents
        self.actualTokensUsed = record.actualTokensUsed
    }
    
    func toRecord() -> DecisionRecord {
        let alternatives: [String] = (try? JSONDecoder().decode([String].self, from: alternativesConsidered)) ?? []
        let fallbackPath: [String]? = fallbackPath.flatMap { try? JSONDecoder().decode([String].self, from: $0) }
        let affectedIDs: [String] = (try? JSONDecoder().decode([String].self, from: affectedResourceIDs)) ?? []
        
        return DecisionRecord(
            id: id,
            timestamp: timestamp,
            initiator: initiator,
            sourceCommand: sourceCommand,
            chosenProvider: chosenProvider,
            chosenModel: chosenModel,
            alternativesConsidered: alternatives,
            selectionReasoning: selectionReasoning,
            modelExecutionMode: modelExecutionMode,
            escalationOccurred: escalationOccurred,
            escalationReason: escalationReason,
            confidence: confidence,
            reasoningSummary: reasoningSummary,
            confidenceSource: confidenceSource,
            fallbackUsed: fallbackUsed,
            fallbackPath: fallbackPath,
            retryCount: retryCount,
            safetyOutcome: DecisionRecord.SafetyOutcome(rawValue: safetyOutcome) ?? .bypassed,
            policyDecision: policyDecision,
            policyReason: policyReason,
            verifierOutcome: verifierOutcome.flatMap { DecisionRecord.VerifierOutcome(rawValue: $0) },
            executionOutcome: DecisionRecord.ExecutionOutcome(rawValue: executionOutcome) ?? .failed,
            affectedResourceIDs: affectedIDs,
            errorDetail: errorDetail,
            estimatedCostCents: estimatedCostCents,
            actualTokensUsed: actualTokensUsed,
            shouldPersist: true,
            persistedAt: timestamp
        )
    }
}
