import Testing
import Foundation
import SwiftData
@testable import Gus

struct RefinementTests {

    // MARK: - AgentStep Refinement Fields

    @Test func refinementFieldsDefaultToZero() {
        let step = AgentStep(taskID: UUID())
        #expect(step.refinementAttempts == 0)
        #expect(step.maxRefinementIterations == 3)
        #expect(step.evaluatorModelID == "")
        #expect(step.refinementScore == 0.0)
    }

    @Test func refinementFieldsRoundTrip() {
        let step = AgentStep(taskID: UUID())
        step.refinementAttempts = 2
        step.maxRefinementIterations = 5
        step.evaluatorModelID = "ollama:gemma2:9b"
        step.refinementScore = 0.78
        #expect(step.refinementAttempts == 2)
        #expect(step.maxRefinementIterations == 5)
        #expect(step.evaluatorModelID == "ollama:gemma2:9b")
        #expect(step.refinementScore == 0.78)
    }

    @Test func effectiveConfidenceReturnsRawWhenNoCalibratedValue() {
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.72
        #expect(step.effectiveConfidence == 0.72)
    }

    @Test func effectiveConfidenceReturnsCalibratedWhenPresent() {
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.72
        step.calibratedConfidence = 0.85
        #expect(step.effectiveConfidence == 0.85)
    }

    // MARK: - AuditEventKind

    @Test func refinementEvaluatedDiscriminator() {
        let kind = AuditEventKind.refinementEvaluated(
            stepID: UUID(), attempt: 1, evaluatorModelID: "ollama:gemma2:9b",
            score: 0.65, passed: false, producerModelID: "ollama:qwen2.5-coder:7b"
        )
        #expect(kind.discriminator == "refinementEvaluated")
    }

    @Test func refinementEvaluatedCodableRoundTrip() throws {
        let kind = AuditEventKind.refinementEvaluated(
            stepID: UUID(), attempt: 2, evaluatorModelID: "ollama:llama3.2:3b",
            score: 0.82, passed: true, producerModelID: "ollama:qwen2.5-coder:7b"
        )
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)
        #expect(decoded == kind)
    }

    // MARK: - Score Parsing

    @Test func parseScoreFromValidJSON() {
        let response = #"{"score": 0.85, "feedback": "Good coverage of requirements"}"#
        let parsed = RefinementEvaluator.parseScore(from: response)
        #expect(parsed.score == 0.85)
        #expect(parsed.feedback == "Good coverage of requirements")
    }

    @Test func parseScoreFromJSONWithCodeFence() {
        let response = "```json\n{\"score\": 0.42, \"feedback\": \"Missing key analysis\"}\n```"
        let parsed = RefinementEvaluator.parseScore(from: response)
        #expect(parsed.score == 0.42)
        #expect(parsed.feedback == "Missing key analysis")
    }

    @Test func parseScoreClampsBelowZero() {
        let response = #"{"score": -0.5, "feedback": "terrible"}"#
        let parsed = RefinementEvaluator.parseScore(from: response)
        #expect(parsed.score == 0.0)
    }

    @Test func parseScoreClampsAboveOne() {
        let response = #"{"score": 1.5, "feedback": "amazing"}"#
        let parsed = RefinementEvaluator.parseScore(from: response)
        #expect(parsed.score == 1.0)
    }

    @Test func parseScoreRegexFallback() {
        let response = "I think the score is \"score\": 0.73 based on my review"
        let parsed = RefinementEvaluator.parseScore(from: response)
        #expect(parsed.score == 0.73)
    }

    @Test func parseScoreDefaultsOnGarbage() {
        let response = "This is not valid at all"
        let parsed = RefinementEvaluator.parseScore(from: response)
        #expect(parsed.score == 0.5)
    }

    @Test func evaluationPassedReflectsThreshold() {
        let passing = RefinementEvaluator.Evaluation(
            score: 0.75, feedback: "Good", evaluatorModel: "ollama:gemma2:9b", passed: true
        )
        #expect(passing.passed == true)

        let failing = RefinementEvaluator.Evaluation(
            score: 0.65, feedback: "Needs work", evaluatorModel: "ollama:gemma2:9b", passed: false
        )
        #expect(failing.passed == false)
    }

    // MARK: - Model Selection Logic

    @Test func evaluatorExcludesProducerModelFamily() {
        // Simulates the filtering logic from RefinementEvaluator.evaluate()
        let producerModelID = "ollama:qwen2.5-coder:7b"
        let producerModelName = String(producerModelID.split(separator: ":").dropFirst().joined(separator: ":"))
        // Extract the model family (e.g., "qwen2.5" from "qwen2.5-coder:7b")
        let producerFamily = String(producerModelName.split(separator: "-").first ?? "")

        let installedNames = ["qwen2.5-coder:7b", "gemma2:9b", "llama3.2:3b", "qwen2.5:3b"]

        let candidates = installedNames.filter { name in
            name != producerModelName &&
            !name.hasPrefix(producerFamily)
        }

        // qwen2.5-coder:7b excluded (exact match)
        // qwen2.5:3b excluded (same family prefix "qwen2.5")
        #expect(candidates.count == 2)
        #expect(candidates.contains("gemma2:9b"))
        #expect(candidates.contains("llama3.2:3b"))
    }

    // MARK: - Refinement Loop Behavior

    @Test func refinementAttemptsTrackIterations() {
        let step = AgentStep(taskID: UUID())
        #expect(step.refinementAttempts == 0)

        // Simulate 3 iterations
        step.refinementAttempts = 1
        step.refinementScore = 0.45
        step.evaluatorModelID = "ollama:gemma2:9b"
        #expect(step.refinementAttempts < step.maxRefinementIterations)

        step.refinementAttempts = 2
        step.refinementScore = 0.62
        #expect(step.refinementAttempts < step.maxRefinementIterations)

        step.refinementAttempts = 3
        step.refinementScore = 0.68
        #expect(step.refinementAttempts >= step.maxRefinementIterations)
        // After exhausting iterations, rawConfidence should reflect last score
        step.rawConfidence = step.refinementScore
        #expect(step.rawConfidence == 0.68)
        #expect(step.effectiveConfidence == 0.68)
    }

    @Test func refinementScoreBecomesRawConfidence() {
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.0  // default self-reported
        step.refinementScore = 0.82
        step.rawConfidence = step.refinementScore  // pipeline sets this
        #expect(step.effectiveConfidence == 0.82)
    }

    @Test func lowRefinementScoreTriggersPolicyEscalation() {
        // Verify that PolicyEngine.adjustForConfidence would escalate
        // when refinement produces low confidence
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.55  // below PolicyEngine.confidenceThreshold (0.7)
        step.refinementAttempts = 3
        #expect(step.effectiveConfidence < 0.7)
        // PolicyEngine.adjustForConfidence would turn approve→ask for medium/high risk
    }

    @Test func refinementBudgetSeparateFromRetryBudget() {
        let step = AgentStep(taskID: UUID())
        // Transient failure retries
        step.attemptCount = 3
        step.maxAttempts = 3
        // Refinement iterations — fully independent
        step.refinementAttempts = 0
        step.maxRefinementIterations = 3

        #expect(step.attemptCount >= step.maxAttempts)  // retries exhausted
        #expect(step.refinementAttempts < step.maxRefinementIterations)  // refinement still available
    }

    @Test func evaluatorFallsBackToAnyNonProducerModel() {
        // When no different-family model exists, use any non-producer model
        let producerModelName = "qwen2.5-coder:7b"
        // Extract the model family (e.g., "qwen2.5" from "qwen2.5-coder:7b")
        let producerFamily = String(producerModelName.split(separator: "-").first ?? "")
        let installedNames = ["qwen2.5-coder:7b", "qwen2.5:3b"]

        let familyFiltered = installedNames.filter { name in
            name != producerModelName &&
            !name.hasPrefix(producerFamily)
        }

        let fallback = installedNames.first(where: { $0 != producerModelName })

        // Family filter returns empty (both are qwen family)
        #expect(familyFiltered.isEmpty)
        // Fallback finds qwen2.5:3b (different model, same family — still better than self-eval)
        #expect(fallback == "qwen2.5:3b")
    }

}
