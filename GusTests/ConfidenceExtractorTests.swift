import Foundation
import Testing
@testable import Gus

struct ConfidenceExtractorTests {
    // MARK: - JSON extraction

    @Test func extractFromValidJSON() {
        let output = """
        {"commands": [], "files": [], "summary": "Done", "confidence": 0.85}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.85)
    }

    @Test func extractFromNestedJSON() {
        let output = """
        {"commands": [], "files": [], "summary": "Analysis complete", "confidence": 0.72}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.72)
    }

    @Test func extractClampsAbove1() {
        let output = """
        {"commands": [], "files": [], "summary": "Done", "confidence": 1.5}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 1.0)
    }

    @Test func extractClampsBelow0() {
        let output = """
        {"commands": [], "files": [], "summary": "Done", "confidence": -0.3}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.0)
    }

    // MARK: - Regex fallback

    @Test func extractViaRegexWhenJSONMalformed() {
        let output = """
        Here is my response with confidence: 0.9
        {"commands": [], "files": [], "summary": "Done"}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.9)
    }

    @Test func extractFromQuotedRegex() {
        let output = """
        {"commands": [], "summary": "ok", "confidence": 0.65, "files": []}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.65)
    }

    // MARK: - Missing confidence

    @Test func returnsDefaultWhenNoConfidence() {
        let output = """
        {"commands": [], "files": [], "summary": "Done"}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.5)
    }

    @Test func returnsDefaultForEmptyOutput() {
        let result = ConfidenceExtractor.extract(from: "")
        #expect(result == 0.5)
    }

    @Test func returnsDefaultForPlainText() {
        let result = ConfidenceExtractor.extract(from: "This is just a plain text response with no JSON.")
        #expect(result == 0.5)
    }

    // MARK: - Edge cases

    @Test func extractFromOutputWithMarkdownFencing() {
        let output = """
        ```json
        {"commands": [], "files": [], "summary": "Done", "confidence": 0.88}
        ```
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 0.88)
    }

    @Test func extractHandlesIntegerConfidence() {
        let output = """
        {"commands": [], "files": [], "summary": "Done", "confidence": 1}
        """
        let result = ConfidenceExtractor.extract(from: output)
        #expect(result == 1.0)
    }

    // MARK: - AgentStep integration

    @Test func agentStepEffectiveConfidenceUsesRawWhenUncalibrated() {
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.8
        #expect(step.effectiveConfidence == 0.8)
        #expect(step.calibratedConfidence == nil)
    }

    @Test func agentStepEffectiveConfidenceUsesCalibratedWhenAvailable() {
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.9
        step.calibratedConfidence = 0.72
        #expect(step.effectiveConfidence == 0.72)
    }

    @Test func agentStepDefaultConfidenceIsZero() {
        let step = AgentStep(taskID: UUID())
        #expect(step.rawConfidence == 0.0)
        #expect(step.calibratedConfidence == nil)
        #expect(step.effectiveConfidence == 0.0)
    }
}
