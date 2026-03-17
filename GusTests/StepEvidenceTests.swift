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

    // MARK: - TestResultParser

    @Test func parseXcodebuildOutput() {
        let output = """
        Test Suite 'All tests' passed at 2026-03-17 10:00:00.000.
        	 Executed 45 tests, with 2 failures (1 unexpected) in 3.456 (3.789) seconds
        """
        let result = TestResultParser.parse(output: output)
        #expect(result != nil)
        #expect(result?.passed == 43)
        #expect(result?.failed == 2)
        #expect(result?.skipped == 0)
    }

    @Test func parseXcodebuildZeroFailures() {
        let output = "Executed 761 tests, with 0 failures (0 unexpected) in 12.345 (12.567) seconds"
        let result = TestResultParser.parse(output: output)
        #expect(result != nil)
        #expect(result?.passed == 761)
        #expect(result?.failed == 0)
        #expect(result?.skipped == 0)
    }

    @Test func parsePytestOutput() {
        let output = "====== 12 passed, 1 failed, 3 skipped in 4.56s ======"
        let result = TestResultParser.parse(output: output)
        #expect(result != nil)
        #expect(result?.passed == 12)
        #expect(result?.failed == 1)
        #expect(result?.skipped == 3)
    }

    @Test func parsePytestPassedOnly() {
        let output = "====== 25 passed in 2.34s ======"
        let result = TestResultParser.parse(output: output)
        #expect(result != nil)
        #expect(result?.passed == 25)
        #expect(result?.failed == 0)
        #expect(result?.skipped == 0)
    }

    @Test func parseJestOutput() {
        let output = """
        Test Suites: 5 passed, 5 total
        Tests:       42 passed, 0 failed, 2 skipped, 44 total
        Time:        3.456 s
        """
        let result = TestResultParser.parse(output: output)
        #expect(result != nil)
        #expect(result?.passed == 42)
        #expect(result?.failed == 0)
        #expect(result?.skipped == 2)
    }

    @Test func parseUnrecognizedOutput() {
        let output = "Building project...\nCompilation complete."
        let result = TestResultParser.parse(output: output)
        #expect(result == nil)
    }

    @Test func parseEmptyOutput() {
        let result = TestResultParser.parse(output: "")
        #expect(result == nil)
    }

    // MARK: - EvidenceCollector

    @Test func collectCommandEvidence() {
        let entries = EvidenceCollector.collect(
            writtenFiles: [],
            commandResults: [(command: "swift build", exitCode: Int32(0), output: "Build complete!")],
            projectFolder: "/tmp"
        )
        #expect(entries.count == 1)
        if case .commandOutput(let cmd, let code, let summary) = entries[0].evidence {
            #expect(cmd == "swift build")
            #expect(code == 0)
            #expect(summary == "Build complete!")
        } else {
            Issue.record("Expected commandOutput evidence")
        }
    }

    @Test func collectCommandWithTestResults() {
        let output = "Executed 10 tests, with 0 failures (0 unexpected) in 1.234 (1.567) seconds"
        let entries = EvidenceCollector.collect(
            writtenFiles: [],
            commandResults: [(command: "xcodebuild test", exitCode: Int32(0), output: output)],
            projectFolder: "/tmp"
        )
        // Should produce both commandOutput AND testResults
        #expect(entries.count == 2)
        let hasCommand = entries.contains { if case .commandOutput = $0.evidence { return true } else { return false } }
        let hasTests = entries.contains { if case .testResults = $0.evidence { return true } else { return false } }
        #expect(hasCommand)
        #expect(hasTests)
    }

    @Test func collectFailedCommand() {
        let entries = EvidenceCollector.collect(
            writtenFiles: [],
            commandResults: [(command: "false", exitCode: Int32(1), output: "error")],
            projectFolder: "/tmp"
        )
        #expect(entries.count == 1)
        if case .commandOutput(_, let code, _) = entries[0].evidence {
            #expect(code == 1)
        } else {
            Issue.record("Expected commandOutput evidence")
        }
    }

    @Test func collectFilesCreated() {
        // Create a temporary file to test with
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let filePath = tmpDir.appendingPathComponent("test.swift").path
        FileManager.default.createFile(atPath: filePath, contents: "let x = 1".data(using: .utf8))

        let entries = EvidenceCollector.collect(
            writtenFiles: [filePath],
            commandResults: [],
            projectFolder: tmpDir.path
        )

        let fileEntries = entries.filter { if case .filesCreated = $0.evidence { return true } else { return false } }
        #expect(fileEntries.count == 1)

        // Cleanup
        try? FileManager.default.removeItem(at: tmpDir)
    }

    @Test func collectMissingFileNotIncluded() {
        let entries = EvidenceCollector.collect(
            writtenFiles: ["/nonexistent/path/file.swift"],
            commandResults: [],
            projectFolder: "/tmp"
        )
        let fileEntries = entries.filter { if case .filesCreated = $0.evidence { return true } else { return false } }
        #expect(fileEntries.count == 0)
        // Should produce a textSnippet noting the missing file
        let snippets = entries.filter { if case .textSnippet = $0.evidence { return true } else { return false } }
        #expect(snippets.count == 1)
    }

    @Test func collectFilesModifiedWhenPreExisting() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let filePath = tmpDir.appendingPathComponent("existing.swift").path
        FileManager.default.createFile(atPath: filePath, contents: "updated".data(using: .utf8))

        let entries = EvidenceCollector.collect(
            writtenFiles: [filePath],
            commandResults: [],
            preExistingFiles: [filePath],
            projectFolder: tmpDir.path
        )

        let modified = entries.filter { if case .filesModified = $0.evidence { return true } else { return false } }
        #expect(modified.count == 1)
        let created = entries.filter { if case .filesCreated = $0.evidence { return true } else { return false } }
        #expect(created.count == 0)

        try? FileManager.default.removeItem(at: tmpDir)
    }

    @Test func collectTimestampsArePresent() {
        let before = Date()
        let entries = EvidenceCollector.collect(
            writtenFiles: [],
            commandResults: [(command: "echo", exitCode: Int32(0), output: "hi")],
            projectFolder: "/tmp"
        )
        let after = Date()
        #expect(entries[0].collectedAt >= before)
        #expect(entries[0].collectedAt <= after)
    }

    @Test func collectOutputTruncation() {
        let longOutput = String(repeating: "x", count: 1000)
        let entries = EvidenceCollector.collect(
            writtenFiles: [],
            commandResults: [(command: "cat", exitCode: Int32(0), output: longOutput)],
            projectFolder: "/tmp"
        )
        if case .commandOutput(_, _, let summary) = entries[0].evidence {
            #expect(summary.count <= 500)
        }
    }

    // MARK: - Evidence Summary Formatting

    @Test func formatSummaryBasic() {
        let entries = [
            EvidenceEntry(evidence: .filesCreated(["a.swift", "b.swift"]), collectedAt: Date()),
            EvidenceEntry(evidence: .commandOutput(command: "swift build", exitCode: 0, summary: "ok"), collectedAt: Date()),
            EvidenceEntry(evidence: .testResults(passed: 10, failed: 0, skipped: 1), collectedAt: Date())
        ]
        let summary = EvidenceCollector.formatSummary(entries: entries)
        #expect(summary.contains("Files created: 2"))
        #expect(summary.contains("swift build"))
        #expect(summary.contains("exit 0"))
        #expect(summary.contains("10 passed"))
        #expect(summary.contains("0 failed"))
    }

    @Test func formatSummaryEmpty() {
        let summary = EvidenceCollector.formatSummary(entries: [])
        #expect(summary.contains("No evidence"))
    }

    @Test func collectEmptyFileNotIncluded() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let filePath = tmpDir.appendingPathComponent("empty.swift").path
        FileManager.default.createFile(atPath: filePath, contents: Data())

        let entries = EvidenceCollector.collect(
            writtenFiles: [filePath],
            commandResults: [],
            projectFolder: tmpDir.path
        )

        let fileEntries = entries.filter { if case .filesCreated = $0.evidence { return true } else { return false } }
        #expect(fileEntries.count == 0)
        let snippets = entries.filter { if case .textSnippet = $0.evidence { return true } else { return false } }
        #expect(snippets.count == 1)

        try? FileManager.default.removeItem(at: tmpDir)
    }

    @Test func collectInvalidMagicBytes() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let filePath = tmpDir.appendingPathComponent("image.png").path
        // Write non-PNG bytes to a .png file
        FileManager.default.createFile(atPath: filePath, contents: "not a real png file".data(using: .utf8))

        let entries = EvidenceCollector.collect(
            writtenFiles: [filePath],
            commandResults: [],
            projectFolder: tmpDir.path
        )

        let snippets = entries.filter {
            if case .textSnippet(let label, _) = $0.evidence { return label == "invalid-file" } else { return false }
        }
        #expect(snippets.count >= 1)

        try? FileManager.default.removeItem(at: tmpDir)
    }

    @Test func collectHTMLErrorPageDetection() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let filePath = tmpDir.appendingPathComponent("download.pdf").path
        FileManager.default.createFile(atPath: filePath, contents: "<!DOCTYPE html><html><body>404</body></html>".data(using: .utf8))

        let entries = EvidenceCollector.collect(
            writtenFiles: [filePath],
            commandResults: [],
            projectFolder: tmpDir.path
        )

        let htmlSnippets = entries.filter {
            if case .textSnippet(_, let content) = $0.evidence { return content.contains("HTML") } else { return false }
        }
        #expect(htmlSnippets.count >= 1)

        try? FileManager.default.removeItem(at: tmpDir)
    }

    // MARK: - StepVerifier Evidence Support

    @Test func verifierAcceptsEvidenceParameter() async {
        let verifier = StepVerifier(ollamaService: nil)
        let evidence = [
            EvidenceEntry(evidence: .commandOutput(command: "swift build", exitCode: 0, summary: "ok"), collectedAt: Date()),
            EvidenceEntry(evidence: .filesCreated(["file.swift"]), collectedAt: Date())
        ]
        // Verify the new signature compiles and works with no Ollama (structural-only path)
        let result = await verifier.verify(
            stepInstruction: "Build the project",
            stepOutput: "Build complete",
            artifactPaths: [],
            commandResults: [],
            evidence: evidence
        )
        // With no command failures and no Ollama, should pass
        #expect(result.verdict == .pass)
    }

    @Test func verifierFailsOnFailedCommandEvidence() async {
        let verifier = StepVerifier(ollamaService: nil)
        let evidence = [
            EvidenceEntry(evidence: .commandOutput(command: "swift build", exitCode: 1, summary: "error"), collectedAt: Date())
        ]
        let result = await verifier.verify(
            stepInstruction: "Build the project",
            stepOutput: "",
            artifactPaths: [],
            commandResults: [],
            evidence: evidence
        )
        #expect(result.verdict == .fail)
    }

    @Test func verifierFailsOnFailedTests() async {
        let verifier = StepVerifier(ollamaService: nil)
        let evidence = [
            EvidenceEntry(evidence: .testResults(passed: 10, failed: 2, skipped: 0), collectedAt: Date())
        ]
        let result = await verifier.verify(
            stepInstruction: "Run tests",
            stepOutput: "",
            artifactPaths: [],
            commandResults: [],
            evidence: evidence
        )
        #expect(result.verdict == .fail)
    }
}
