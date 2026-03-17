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

}
