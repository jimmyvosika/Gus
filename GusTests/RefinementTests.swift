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

}
