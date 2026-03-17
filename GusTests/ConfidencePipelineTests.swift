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
}
