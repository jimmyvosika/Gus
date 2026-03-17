import Foundation
import Testing
@testable import Gus

struct ConfidencePipelineTests {
    // MARK: - AuditEventKind encoding

    @Test func stepCompletedIncludesConfidence() throws {
        let kind = AuditEventKind.stepCompleted(
            stepID: UUID(),
            inputTokens: 100,
            outputTokens: 200,
            costCents: 5,
            durationSeconds: 1.2,
            rawConfidence: 0.85
        )
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .stepCompleted(_, _, _, _, _, let confidence) = decoded {
            #expect(confidence == 0.85)
        } else {
            Issue.record("Expected stepCompleted")
        }
    }

    @Test func stepCompletedDiscriminatorUnchanged() {
        let kind = AuditEventKind.stepCompleted(
            stepID: UUID(),
            inputTokens: 0,
            outputTokens: 0,
            costCents: 0,
            durationSeconds: 0,
            rawConfidence: 0.5
        )
        #expect(kind.discriminator == "stepCompleted")
    }

    @Test func stepCompletedRoundTrip() throws {
        let id = UUID()
        let kind = AuditEventKind.stepCompleted(
            stepID: id,
            inputTokens: 150,
            outputTokens: 300,
            costCents: 8,
            durationSeconds: 2.5,
            rawConfidence: 0.92
        )
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .stepCompleted(let sid, let inp, let out, let cost, let dur, let conf) = decoded {
            #expect(sid == id)
            #expect(inp == 150)
            #expect(out == 300)
            #expect(cost == 8)
            #expect(dur == 2.5)
            #expect(conf == 0.92)
        } else {
            Issue.record("Expected stepCompleted")
        }
    }

    // MARK: - PolicyEngine confidence integration

    @Test func confidenceAboveThresholdDoesNotOverride() {
        // High confidence should not change an existing approve decision
        let decision = PolicyDecision(decision: "approve", reason: "Test", riskLevel: "low", ruleID: nil, projectID: nil)
        let adjusted = PolicyEngine.adjustForConfidence(decision: decision, effectiveConfidence: 0.9, threshold: 0.7)
        #expect(adjusted.decision == "approve")
    }

    @Test func confidenceBelowThresholdEscalatesToAsk() {
        // Low confidence on a medium-risk approve should escalate to ask
        let decision = PolicyDecision(decision: "approve", reason: "Trust pattern", riskLevel: "medium", ruleID: nil, projectID: nil)
        let adjusted = PolicyEngine.adjustForConfidence(decision: decision, effectiveConfidence: 0.4, threshold: 0.7)
        #expect(adjusted.decision == "ask")
        #expect(adjusted.reason?.contains("confidence") == true)
    }

    @Test func confidenceBelowThresholdDoesNotEscalateLowRisk() {
        // Low confidence on low-risk approve should NOT escalate (low risk is safe)
        let decision = PolicyDecision(decision: "approve", reason: "Low risk default", riskLevel: "low", ruleID: nil, projectID: nil)
        let adjusted = PolicyEngine.adjustForConfidence(decision: decision, effectiveConfidence: 0.3, threshold: 0.7)
        #expect(adjusted.decision == "approve")
    }

    @Test func confidenceDoesNotChangeDeny() {
        // Deny decisions should never be downgraded regardless of confidence
        let decision = PolicyDecision(decision: "deny", reason: "Critical risk", riskLevel: "critical", ruleID: nil, projectID: nil)
        let adjusted = PolicyEngine.adjustForConfidence(decision: decision, effectiveConfidence: 0.99, threshold: 0.7)
        #expect(adjusted.decision == "deny")
    }

    @Test func confidenceDoesNotChangeAsk() {
        // Ask decisions should stay as ask regardless of confidence
        let decision = PolicyDecision(decision: "ask", reason: "Rule match", riskLevel: "medium", ruleID: nil, projectID: nil)
        let adjusted = PolicyEngine.adjustForConfidence(decision: decision, effectiveConfidence: 0.95, threshold: 0.7)
        #expect(adjusted.decision == "ask")
    }

    @Test func zeroConfidenceEscalatesMediumRisk() {
        let decision = PolicyDecision(decision: "approve", reason: "Trust", riskLevel: "medium", ruleID: nil, projectID: nil)
        let adjusted = PolicyEngine.adjustForConfidence(decision: decision, effectiveConfidence: 0.0, threshold: 0.7)
        #expect(adjusted.decision == "ask")
    }
}
