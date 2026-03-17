import Foundation
import SwiftData

@Model
final class AgentStep {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var stepNumber: Int = 0
    var title: String = ""
    var instruction: String = ""
    var resourceWeight: String = "lightweight"
    var estimatedMinutes: Int = 5
    var statusRaw: String = "pending"

    // Execution context
    var providerRaw: String = ""
    var model: String = ""
    var workingDirectory: String = ""
    var executionType: String = "api"
    var commandTemplate: String = ""

    // Output & artifacts
    var output: String = ""
    var artifactPathsData: Data = Data()
    var evidenceData: Data = Data()
    var errorMessage: String = ""

    // Token tracking
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var totalTokens: Int = 0
    var estimatedCostCents: Int = 0
    var estimatedTokens: Int = 0

    // Confidence scoring
    var rawConfidence: Double = 0.0
    var calibratedConfidence: Double? = nil

    // Dependencies
    var dependsOnStepIDsData: Data = Data()
    var blockedReason: String = ""

    // Retry tracking
    var attemptCount: Int = 0
    var maxAttempts: Int = 3

    // Refinement loop tracking (separate from transient-failure retries)
    var refinementAttempts: Int = 0
    var maxRefinementIterations: Int = 3
    var evaluatorModelID: String = ""
    var refinementScore: Double = 0.0

    // Timestamps
    var startedAt: Date?
    var completedAt: Date?
    var pausedAt: Date?
    var createdAt: Date = Date()

    // MARK: - Computed Properties

    var status: AgentStepStatus {
        get { AgentStepStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var weight: ResourceWeight {
        get { ResourceWeight(rawValue: resourceWeight) ?? .lightweight }
        set { resourceWeight = newValue.rawValue }
    }

    var provider: LLMProvider? {
        providerRaw.isEmpty ? nil : LLMProvider(rawValue: providerRaw)
    }

    var artifactPaths: [String] {
        get { (try? JSONDecoder().decode([String].self, from: artifactPathsData)) ?? [] }
        set { artifactPathsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var evidence: [EvidenceEntry] {
        get { (try? JSONDecoder().decode([EvidenceEntry].self, from: evidenceData)) ?? [] }
        set { evidenceData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var dependsOnStepIDs: [UUID] {
        get { (try? JSONDecoder().decode([UUID].self, from: dependsOnStepIDsData)) ?? [] }
        set { dependsOnStepIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var estimatedCostDollars: Double {
        Double(estimatedCostCents) / 100.0
    }

    /// Returns calibrated confidence if available, otherwise raw self-reported confidence.
    /// Pipeline and PolicyEngine should always use this property.
    var effectiveConfidence: Double {
        calibratedConfidence ?? rawConfidence
    }

    // MARK: - Init

    init(taskID: UUID) {
        self.id = UUID()
        self.taskID = taskID
        self.createdAt = Date()
    }

    init(
        taskID: UUID,
        stepNumber: Int,
        title: String,
        instruction: String,
        resourceWeight: ResourceWeight = .lightweight,
        estimatedMinutes: Int = 5,
        executionType: String = "api"
    ) {
        self.id = UUID()
        self.taskID = taskID
        self.stepNumber = stepNumber
        self.title = title
        self.instruction = instruction
        self.resourceWeight = resourceWeight.rawValue
        self.estimatedMinutes = estimatedMinutes
        self.executionType = executionType
        self.createdAt = Date()
    }
}
