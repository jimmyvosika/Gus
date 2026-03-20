import Foundation
import Testing
@testable import Gus

/// Phase E Slice 4: `OutcomeTracker` → `ModelLearningService.consumeOutcomeFeedback` bridge.
struct ModelLearningOutcomeFeedbackTests {

    private let stepBucket = "general"

    @Test func acceptedSignalUpdatesQualityScore() {
        let model = "phase-e-outcome-\(UUID().uuidString)"
        let service = ModelLearningService()
        let before = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(abs(before - 0.5) < 0.001)

        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0
        )

        let after = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        // EMA: 0.5 * 0.7 + 1.0 * 0.3 = 0.65
        #expect(abs(after - 0.65) < 0.01)
    }

    @Test func correctedSignalDecreasesQualityScore() {
        let model = "phase-e-corrected-\(UUID().uuidString)"
        let service = ModelLearningService()
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0
        )
        let afterAccept = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)

        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .corrected,
            weight: 1.0
        )
        let afterCorrect = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(afterCorrect < afterAccept)
    }

    @Test func explicitWeightStrongerThanPassive() {
        let model1 = "phase-e-weight-explicit-\(UUID().uuidString)"
        let model2 = "phase-e-weight-passive-\(UUID().uuidString)"
        let service = ModelLearningService()

        // Explicit (weight 1.0): alpha = 0.3
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model1)",
            signal: .accepted,
            weight: 1.0
        )
        let explicit = service.qualityScore(provider: .ollama, model: model1, stepType: stepBucket)

        // Passive (weight 0.8): alpha = 0.24
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model2)",
            signal: .accepted,
            weight: 0.8
        )
        let passive = service.qualityScore(provider: .ollama, model: model2, stepType: stepBucket)

        // Explicit should have moved more: 0.5 * 0.7 + 1.0 * 0.3 = 0.65
        // Passive: 0.5 * 0.76 + 1.0 * 0.24 = 0.62
        #expect(explicit > passive)
        #expect(abs(explicit - 0.65) < 0.01)
        #expect(abs(passive - 0.62) < 0.01)
    }

    @Test func duplicateTaskIDAndSignalDoesNotDoubleApply() {
        let model = "phase-e-dedupe-\(UUID().uuidString)"
        let taskID = UUID()
        let service = ModelLearningService()
        service.consumeOutcomeFeedback(
            taskID: taskID,
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0
        )
        let once = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        service.consumeOutcomeFeedback(
            taskID: taskID,
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0
        )
        let twice = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(abs(once - twice) < 0.0001)
    }

    @Test func differentSignalForSameTaskIDStillLearns() {
        let model = "phase-e-diff-signal-\(UUID().uuidString)"
        let taskID = UUID()
        let service = ModelLearningService()
        service.consumeOutcomeFeedback(
            taskID: taskID,
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0
        )
        let afterAccept = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        service.consumeOutcomeFeedback(
            taskID: taskID,
            modelID: "ollama:\(model)",
            signal: .edited,
            weight: 1.0
        )
        let afterEdit = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        // Edited (0.6) should lower quality from accepted (1.0)
        #expect(afterEdit < afterAccept)
    }

    @Test func emptyModelIDIsSkipped() {
        let service = ModelLearningService()
        let before = service.qualityScore(provider: .ollama, model: "test", stepType: stepBucket)
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "",
            signal: .accepted,
            weight: 1.0
        )
        let after = service.qualityScore(provider: .ollama, model: "test", stepType: stepBucket)
        #expect(abs(after - before) < 0.001)
    }

    @Test func invalidProviderModelFormatIsSkipped() {
        let service = ModelLearningService()
        let before = service.qualityScore(provider: .ollama, model: "test", stepType: stepBucket)
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "just-model-name",
            signal: .accepted,
            weight: 1.0
        )
        let after = service.qualityScore(provider: .ollama, model: "test", stepType: stepBucket)
        #expect(abs(after - before) < 0.001)
    }

    @Test func pipelinePhaseUsedAsStepType() {
        let model = "phase-e-pipeline-\(UUID().uuidString)"
        let service = ModelLearningService()
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0,
            pipelinePhase: "implement"
        )
        let qGeneral = service.qualityScore(provider: .ollama, model: model, stepType: "general")
        let qImplement = service.qualityScore(provider: .ollama, model: model, stepType: "implement")
        #expect(qImplement > 0.5)
        #expect(abs(qGeneral - 0.5) < 0.001, "general bucket should be unchanged")
    }

    @Test func ignoredSignalIsNeutral() {
        let model = "phase-e-ignored-\(UUID().uuidString)"
        let service = ModelLearningService()
        let before = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .ignored,
            weight: 1.0
        )
        let after = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        // Ignored (0.5) should stay near baseline (0.5)
        #expect(abs(after - 0.5) < 0.1)
    }

    @Test func reopenedSignalIsStrongNegative() {
        let model = "phase-e-reopened-\(UUID().uuidString)"
        let service = ModelLearningService()
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .accepted,
            weight: 1.0
        )
        let afterAccept = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        service.consumeOutcomeFeedback(
            taskID: UUID(),
            modelID: "ollama:\(model)",
            signal: .reopened,
            weight: 1.0
        )
        let afterReopen = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(afterReopen < afterAccept)
        #expect(afterReopen < 0.5, "reopened should be below baseline")
    }
}
