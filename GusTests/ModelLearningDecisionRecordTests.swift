import Foundation
import Testing
@testable import Gus

/// Phase E Slice 1: `DecisionRecord` → `ModelLearningService.consumeDecisionRecord` bridge.
struct ModelLearningDecisionRecordTests {

    private let stepBucket = "general"

    private func makeRecord(
        id: UUID = UUID(),
        initiator: String = "test_phase_e",
        provider: String = LLMProvider.ollama.rawValue,
        model: String,
        qualityGrade: String? = nil,
        verifierOutcome: DecisionRecord.VerifierOutcome? = nil,
        refinementScore: Double? = nil,
        executionOutcome: DecisionRecord.ExecutionOutcome = .succeeded
    ) -> DecisionRecord {
        DecisionRecord(
            id: id,
            initiator: initiator,
            sourceCommand: "test",
            chosenProvider: provider,
            chosenModel: model,
            confidence: 0.8,
            reasoningSummary: "test",
            safetyOutcome: .bypassed,
            verifierOutcome: verifierOutcome,
            qualityGrade: qualityGrade,
            refinementScore: refinementScore,
            executionOutcome: executionOutcome
        )
    }

    @Test func qualityGradePassUpdatesQualityScore() {
        let model = "phase-e-test-\(UUID().uuidString)"
        let service = ModelLearningService()
        let before = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(abs(before - 0.5) < 0.001)

        let record = makeRecord(model: model, qualityGrade: "pass")
        service.consumeDecisionRecord(record)

        let after = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        let expected = 0.5 * 0.7 + 1.0 * 0.3
        #expect(abs(after - expected) < 0.001)
    }

    @Test func partialRecordDoesNotChangeQuality() {
        let model = "phase-e-partial-\(UUID().uuidString)"
        let service = ModelLearningService()
        let record = makeRecord(
            model: model,
            qualityGrade: "not_a_real_grade",
            verifierOutcome: .skipped,
            refinementScore: 2.0
        )
        service.consumeDecisionRecord(record)
        let q = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(abs(q - 0.5) < 0.001)
    }

    @Test func duplicateRecordIdDoesNotDoubleApply() {
        let model = "phase-e-dedupe-\(UUID().uuidString)"
        let id = UUID()
        let service = ModelLearningService()
        let record = makeRecord(id: id, model: model, qualityGrade: "pass")
        service.consumeDecisionRecord(record)
        let once = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        service.consumeDecisionRecord(record)
        let twice = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(abs(once - twice) < 0.0001)
    }

    @Test func incompleteThenCompleteSameIdStillLearns() {
        let model = "phase-e-incomplete-\(UUID().uuidString)"
        let id = UUID()
        let service = ModelLearningService()
        service.consumeDecisionRecord(
            makeRecord(id: id, model: model, qualityGrade: nil, verifierOutcome: .skipped)
        )
        service.consumeDecisionRecord(
            makeRecord(id: id, model: model, qualityGrade: "pass", verifierOutcome: .skipped)
        )
        let q = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(q > 0.5)
    }

    @Test func taskScorerProviderSkipped() {
        let model = "phase-e-scorer-\(UUID().uuidString)"
        let service = ModelLearningService()
        let record = makeRecord(
            provider: "task_scorer",
            model: model,
            qualityGrade: "pass"
        )
        service.consumeDecisionRecord(record)
        let q = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(abs(q - 0.5) < 0.001)
    }

    @Test func recordOutcomePlanBucketUnchangedByDecisionRecordGeneral() {
        let model = "phase-e-outcome-\(UUID().uuidString)"
        let service = ModelLearningService()
        service.recordOutcome(
            provider: .ollama,
            model: model,
            stepType: "plan",
            succeeded: true,
            qualityGrade: .pass
        )
        let qPlanBefore = service.qualityScore(provider: .ollama, model: model, stepType: "plan")
        #expect(abs(qPlanBefore - 0.65) < 0.02)
        service.consumeDecisionRecord(
            makeRecord(model: model, qualityGrade: "fail")
        )
        let qPlanAfter = service.qualityScore(provider: .ollama, model: model, stepType: "plan")
        #expect(abs(qPlanAfter - qPlanBefore) < 0.001)
        let qGeneral = service.qualityScore(provider: .ollama, model: model, stepType: stepBucket)
        #expect(qGeneral < 0.5)
    }
}
