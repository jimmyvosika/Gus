import Testing
import Foundation
@testable import Gus

struct StepEvidenceTests {

    // MARK: - StepEvidence Encoding/Decoding

    @Test func testResultsRoundTrip() throws {
        let evidence = StepEvidence.testResults(passed: 45, failed: 2, skipped: 3)
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func filesCreatedRoundTrip() throws {
        let evidence = StepEvidence.filesCreated(["src/Model.swift", "src/Service.swift"])
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func filesModifiedRoundTrip() throws {
        let evidence = StepEvidence.filesModified(["src/Existing.swift"])
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func metricRoundTrip() throws {
        let evidence = StepEvidence.metric(name: "buildTime", before: 12.5, after: 8.3)
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func metricWithNilBeforeRoundTrip() throws {
        let evidence = StepEvidence.metric(name: "coverage", before: nil, after: 85.0)
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func commandOutputRoundTrip() throws {
        let evidence = StepEvidence.commandOutput(command: "swift build", exitCode: 0, summary: "Build succeeded")
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func textSnippetRoundTrip() throws {
        let evidence = StepEvidence.textSnippet(label: "analysis", content: "Found 3 issues")
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    @Test func urlRoundTrip() throws {
        let evidence = StepEvidence.url(label: "PR", url: "https://github.com/org/repo/pull/42")
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(StepEvidence.self, from: data)
        #expect(decoded == evidence)
    }

    // MARK: - EvidenceEntry

    @Test func evidenceEntryRoundTrip() throws {
        let entry = EvidenceEntry(
            evidence: .testResults(passed: 10, failed: 0, skipped: 1),
            collectedAt: Date(timeIntervalSince1970: 1710000000)
        )
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(EvidenceEntry.self, from: data)
        #expect(decoded == entry)
    }

    @Test func evidenceEntryArrayRoundTrip() throws {
        let entries: [EvidenceEntry] = [
            EvidenceEntry(evidence: .filesCreated(["a.swift"]), collectedAt: Date()),
            EvidenceEntry(evidence: .commandOutput(command: "ls", exitCode: 0, summary: "ok"), collectedAt: Date()),
            EvidenceEntry(evidence: .testResults(passed: 5, failed: 0, skipped: 0), collectedAt: Date())
        ]
        let data = try JSONEncoder().encode(entries)
        let decoded = try JSONDecoder().decode([EvidenceEntry].self, from: data)
        #expect(decoded.count == 3)
    }

    // MARK: - AgentStep Evidence Accessor

    @Test func agentStepEvidenceDefaultEmpty() {
        let step = AgentStep(taskID: UUID())
        #expect(step.evidence.isEmpty)
    }

    @Test func agentStepEvidenceRoundTrip() {
        let step = AgentStep(taskID: UUID())
        let entries = [
            EvidenceEntry(evidence: .testResults(passed: 10, failed: 0, skipped: 0), collectedAt: Date()),
            EvidenceEntry(evidence: .filesCreated(["file.swift"]), collectedAt: Date())
        ]
        step.evidence = entries
        #expect(step.evidence.count == 2)
        if case .testResults(let passed, let failed, let skipped) = step.evidence[0].evidence {
            #expect(passed == 10)
            #expect(failed == 0)
            #expect(skipped == 0)
        } else {
            Issue.record("Expected testResults evidence")
        }
    }
}
