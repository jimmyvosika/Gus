# Evidence-Based Step Completion (4G) Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Structured, machine-queryable evidence attached to each pipeline step — replacing StepVerifier's Phase A with typed evidence collection and feeding Phase B structured data instead of raw text.

**Architecture:** `StepEvidence` enum with 7 typed cases + `EvidenceEntry` timestamp wrapper. `EvidenceCollector` (pure struct) collects evidence from step execution results. `TestResultParser` (pure struct) parses test runner output into structured results. `StepVerifier` refactored: Phase A replaced by EvidenceCollector, Phase B receives structured evidence summary. Evidence stored on `AgentStep` as JSON-encoded Data.

**Tech Stack:** Swift 6, SwiftData, macOS 15+, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-17-evidence-based-step-completion-design.md`

---

## Chunk 1: Data Model + Tests

### Task 1: StepEvidence Enum + EvidenceEntry + AgentStep Property

**Files:**
- Create: `Gus/Models/StepEvidence.swift`
- Modify: `Gus/Models/AgentStep.swift:24` (add `evidenceData` after `artifactPathsData`)
- Test: `GusTests/StepEvidenceTests.swift`

- [ ] **Step 1: Write the failing tests for StepEvidence**

Create `GusTests/StepEvidenceTests.swift`:

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: FAIL — `StepEvidence`, `EvidenceEntry` not defined.

- [ ] **Step 3: Create StepEvidence.swift**

Create `Gus/Models/StepEvidence.swift`:

```swift
import Foundation

enum StepEvidence: Codable, Sendable, Equatable {
    case testResults(passed: Int, failed: Int, skipped: Int)
    case filesCreated([String])
    case filesModified([String])
    case metric(name: String, before: Double?, after: Double)
    case commandOutput(command: String, exitCode: Int, summary: String)
    case textSnippet(label: String, content: String)
    case url(label: String, url: String)
}

struct EvidenceEntry: Codable, Sendable, Equatable {
    let evidence: StepEvidence
    let collectedAt: Date
}
```

- [ ] **Step 4: Add evidenceData to AgentStep**

In `Gus/Models/AgentStep.swift`, after line 24 (`var artifactPathsData: Data = Data()`), add:

```swift
    var evidenceData: Data = Data()
```

After the `artifactPaths` computed property (line 67), add:

```swift
    var evidence: [EvidenceEntry] {
        get { (try? JSONDecoder().decode([EvidenceEntry].self, from: evidenceData)) ?? [] }
        set { evidenceData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All StepEvidenceTests pass.

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/StepEvidence.swift GusTests/StepEvidenceTests.swift Gus/Models/AgentStep.swift
git commit -m "feat(4G): add StepEvidence enum, EvidenceEntry, and AgentStep evidence accessor"
```

---

## Chunk 2: TestResultParser + Tests

### Task 2: TestResultParser

**Files:**
- Create: `Gus/Services/TestResultParser.swift`
- Test: `GusTests/StepEvidenceTests.swift` (append)

- [ ] **Step 1: Write the failing tests for TestResultParser**

Append inside the `StepEvidenceTests` struct in `GusTests/StepEvidenceTests.swift` (before the closing `}`):

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: FAIL — `TestResultParser` not defined.

- [ ] **Step 3: Implement TestResultParser**

Create `Gus/Services/TestResultParser.swift`:

```swift
import Foundation

struct TestResultParser: Sendable {
    struct Result: Sendable, Equatable {
        let passed: Int
        let failed: Int
        let skipped: Int
    }

    /// Attempts to parse test results from command output.
    /// Returns nil if no recognized test output pattern is found.
    static func parse(output: String) -> Result? {
        // Try xcodebuild format: "Executed N tests, with N failures"
        // Note: xcodebuild has no explicit "passed" count — compute as total - failed
        if let xcode = parseXcodebuild(output) { return xcode }

        // Try pytest format: "N passed, N failed, N skipped"
        if let pytest = parsePytest(output) { return pytest }

        // Try Jest/Vitest format: "Tests: N passed, N failed, N skipped, N total"
        if let jest = parseJest(output) { return jest }

        return nil
    }

    // MARK: - Private Parsers

    private static func parseXcodebuild(_ output: String) -> Result? {
        // Pattern: "Executed 45 tests, with 2 failures"
        let pattern = #"Executed (\d+) tests?, with (\d+) failures?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              match.numberOfRanges >= 3,
              let totalRange = Range(match.range(at: 1), in: output),
              let failedRange = Range(match.range(at: 2), in: output),
              let total = Int(output[totalRange]),
              let failed = Int(output[failedRange]) else {
            return nil
        }
        return Result(passed: total - failed, failed: failed, skipped: 0)
    }

    private static func parsePytest(_ output: String) -> Result? {
        // Pattern: "N passed" (required), optionally "N failed", "N skipped"
        let passedPattern = #"(\d+) passed"#
        guard let passedRegex = try? NSRegularExpression(pattern: passedPattern),
              let passedMatch = passedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let passedRange = Range(passedMatch.range(at: 1), in: output),
              let passed = Int(output[passedRange]) else {
            return nil
        }

        // Only count as pytest if it has ====== markers (definitive pytest signature)
        guard output.contains("======") else {
            return nil
        }

        var failed = 0
        let failedPattern = #"(\d+) failed"#
        if let failedRegex = try? NSRegularExpression(pattern: failedPattern),
           let failedMatch = failedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let failedRange = Range(failedMatch.range(at: 1), in: output) {
            failed = Int(output[failedRange]) ?? 0
        }

        var skipped = 0
        let skippedPattern = #"(\d+) skipped"#
        if let skippedRegex = try? NSRegularExpression(pattern: skippedPattern),
           let skippedMatch = skippedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let skippedRange = Range(skippedMatch.range(at: 1), in: output) {
            skipped = Int(output[skippedRange]) ?? 0
        }

        return Result(passed: passed, failed: failed, skipped: skipped)
    }

    private static func parseJest(_ output: String) -> Result? {
        // Pattern: "Tests:  N passed, N failed, N skipped, N total" or "Tests: N passed, N total"
        guard output.contains("Tests:") else { return nil }

        let passedPattern = #"Tests:\s+(\d+) passed"#
        guard let passedRegex = try? NSRegularExpression(pattern: passedPattern),
              let passedMatch = passedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let passedRange = Range(passedMatch.range(at: 1), in: output),
              let passed = Int(output[passedRange]) else {
            return nil
        }

        var failed = 0
        let failedPattern = #"(\d+) failed"#
        if let failedRegex = try? NSRegularExpression(pattern: failedPattern),
           let failedMatch = failedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let failedRange = Range(failedMatch.range(at: 1), in: output) {
            failed = Int(output[failedRange]) ?? 0
        }

        var skipped = 0
        let skippedPattern = #"(\d+) skipped"#
        if let skippedRegex = try? NSRegularExpression(pattern: skippedPattern),
           let skippedMatch = skippedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let skippedRange = Range(skippedMatch.range(at: 1), in: output) {
            skipped = Int(output[skippedRange]) ?? 0
        }

        return Result(passed: passed, failed: failed, skipped: skipped)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All TestResultParser tests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/TestResultParser.swift GusTests/StepEvidenceTests.swift
git commit -m "feat(4G): add TestResultParser for xcodebuild, pytest, and Jest output"
```

---

## Chunk 3: EvidenceCollector + Tests

### Task 3: EvidenceCollector

**Files:**
- Create: `Gus/Services/EvidenceCollector.swift`
- Test: `GusTests/StepEvidenceTests.swift` (append)

- [ ] **Step 1: Write the failing tests for EvidenceCollector**

Append inside the `StepEvidenceTests` struct in `GusTests/StepEvidenceTests.swift` (before the closing `}`):

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: FAIL — `EvidenceCollector` not defined.

- [ ] **Step 3: Implement EvidenceCollector**

Create `Gus/Services/EvidenceCollector.swift`:

```swift
import Foundation

struct EvidenceCollector: Sendable {

    /// Collect evidence from step execution results.
    static func collect(
        writtenFiles: [String],
        commandResults: [(command: String, exitCode: Int32, output: String)],
        preExistingFiles: [String] = [],
        projectFolder: String
    ) -> [EvidenceEntry] {
        let now = Date()
        var entries: [EvidenceEntry] = []
        let preExistingSet = Set(preExistingFiles)

        // File evidence
        var createdPaths: [String] = []
        var modifiedPaths: [String] = []

        for path in writtenFiles {
            let fm = FileManager.default
            guard fm.fileExists(atPath: path) else {
                entries.append(EvidenceEntry(
                    evidence: .textSnippet(label: "missing-file", content: "Expected file not found: \(path)"),
                    collectedAt: now
                ))
                continue
            }

            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? UInt64, size > 0 else {
                entries.append(EvidenceEntry(
                    evidence: .textSnippet(label: "empty-file", content: "File is empty: \(path)"),
                    collectedAt: now
                ))
                continue
            }

            // Classify as created vs modified
            if preExistingSet.contains(path) {
                modifiedPaths.append(path)
            } else {
                createdPaths.append(path)
            }

            // Magic byte validation for binary file types
            let url = URL(fileURLWithPath: path)
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "gif", "webp", "pdf"].contains(ext) {
                validateMagicBytes(path: path, ext: ext, entries: &entries, now: now)
            }
        }

        if !createdPaths.isEmpty {
            entries.append(EvidenceEntry(evidence: .filesCreated(createdPaths), collectedAt: now))
        }
        if !modifiedPaths.isEmpty {
            entries.append(EvidenceEntry(evidence: .filesModified(modifiedPaths), collectedAt: now))
        }

        // Command evidence
        for cmd in commandResults {
            let summary = String(cmd.output.prefix(500))
            // Widen Int32 → Int for Codable simplicity
            entries.append(EvidenceEntry(
                evidence: .commandOutput(command: cmd.command, exitCode: Int(cmd.exitCode), summary: summary),
                collectedAt: now
            ))

            // Try to extract test results from command output
            if let testResult = TestResultParser.parse(output: cmd.output) {
                entries.append(EvidenceEntry(
                    evidence: .testResults(passed: testResult.passed, failed: testResult.failed, skipped: testResult.skipped),
                    collectedAt: now
                ))
            }
        }

        return entries
    }

    /// Format evidence entries as a human-readable summary for the Phase B verification prompt.
    static func formatSummary(entries: [EvidenceEntry]) -> String {
        guard !entries.isEmpty else { return "No evidence collected." }

        var lines: [String] = []
        for entry in entries {
            switch entry.evidence {
            case .testResults(let passed, let failed, let skipped):
                lines.append("- Test results: \(passed) passed, \(failed) failed, \(skipped) skipped")
            case .filesCreated(let paths):
                let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
                lines.append("- Files created: \(paths.count) (\(names.joined(separator: ", ")))")
            case .filesModified(let paths):
                let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
                lines.append("- Files modified: \(paths.count) (\(names.joined(separator: ", ")))")
            case .metric(let name, let before, let after):
                if let before {
                    lines.append("- Metric \(name): \(before) → \(after)")
                } else {
                    lines.append("- Metric \(name): \(after)")
                }
            case .commandOutput(let cmd, let exitCode, let summary):
                let truncated = summary.count > 100 ? String(summary.prefix(100)) + "..." : summary
                lines.append("- Command: \"\(cmd)\" → exit \(exitCode) (\(truncated))")
            case .textSnippet(let label, let content):
                lines.append("- \(label): \(content)")
            case .url(let label, let url):
                lines.append("- \(label): \(url)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private static func validateMagicBytes(path: String, ext: String, entries: inout [EvidenceEntry], now: Date) {
        guard let data = FileManager.default.contents(atPath: path), data.count >= 4 else { return }
        let bytes = [UInt8](data.prefix(min(data.count, 12)))

        let valid: Bool
        switch ext {
        case "jpg", "jpeg": valid = bytes[0] == 0xFF && bytes[1] == 0xD8
        case "png": valid = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
        case "gif": valid = bytes.count >= 4 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38
        case "webp": valid = bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50
        case "pdf": valid = bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46
        default: valid = true
        }

        if !valid {
            let name = URL(fileURLWithPath: path).lastPathComponent
            entries.append(EvidenceEntry(
                evidence: .textSnippet(label: "invalid-file", content: "File has invalid magic bytes for .\(ext): \(name)"),
                collectedAt: now
            ))
        }

        // Check if binary file is actually HTML (common download failure)
        if data.count < 1000, let text = String(data: data.prefix(200), encoding: .utf8),
           text.lowercased().contains("<html") || text.lowercased().contains("<!doctype") {
            let name = URL(fileURLWithPath: path).lastPathComponent
            entries.append(EvidenceEntry(
                evidence: .textSnippet(label: "invalid-file", content: "File appears to be HTML, not .\(ext): \(name) (download likely failed)"),
                collectedAt: now
            ))
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All EvidenceCollector and formatSummary tests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/EvidenceCollector.swift GusTests/StepEvidenceTests.swift
git commit -m "feat(4G): add EvidenceCollector with file, command, and test result evidence"
```

---

## Chunk 4: StepVerifier Refactor + Pipeline Integration

### Task 4: StepVerifier Refactor

**Files:**
- Modify: `Gus/Services/StepVerifier.swift`
- Test: `GusTests/StepEvidenceTests.swift` (append)

- [ ] **Step 1: Write the failing test for StepVerifier evidence integration**

Append inside the `StepEvidenceTests` struct in `GusTests/StepEvidenceTests.swift` (before the closing `}`):

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: FAIL — `verify` signature doesn't match (no `evidence:` parameter yet).

- [ ] **Step 3: Refactor StepVerifier**

Replace the contents of `Gus/Services/StepVerifier.swift` with the following. **Note:** The old Phase A's `sips`-based image dimension detection is intentionally removed — evidence-based validation (magic bytes, HTML error page detection) in `EvidenceCollector` replaces it. The old artifact metadata gathering added complexity without actionable verification value.

```swift
import Foundation
import SwiftData
import os

struct VerificationResult: Sendable {
    enum Verdict: String, Sendable {
        case pass, warn, fail
    }
    let verdict: Verdict
    let issues: [String]
    let verifierModel: String
}

final class StepVerifier: @unchecked Sendable {
    private let ollamaService: OllamaService?
    private let logger = Logger(subsystem: "com.gus.app", category: "StepVerifier")

    init(ollamaService: OllamaService? = nil) {
        self.ollamaService = ollamaService
    }

    /// Run evidence-based verification on a completed step.
    /// Evidence replaces the old Phase A structural checks.
    /// Phase B (LLM content verification) receives structured evidence summary.
    func verify(
        stepInstruction: String,
        stepOutput: String,
        artifactPaths: [String],
        commandResults: [AgentPipeline.CommandResult],
        evidence: [EvidenceEntry] = []
    ) async -> VerificationResult {
        var issues: [String] = []

        // Step 1: Quick structural verdict from evidence
        let structuralIssues = checkEvidenceForIssues(evidence)
        issues.append(contentsOf: structuralIssues)

        // If evidence shows hard failures (exit != 0 or tests failed), fail immediately
        let hasHardFail = evidence.contains { entry in
            switch entry.evidence {
            case .commandOutput(_, let exitCode, _): return exitCode != 0
            case .testResults(_, let failed, _): return failed > 0
            default: return false
            }
        }
        // Also check commandResults directly for backwards compatibility (when evidence is empty)
        let hasLegacyFail = commandResults.contains { !$0.succeeded }

        if hasHardFail || hasLegacyFail {
            // If no evidence-based issues were found but commandResults failed, add legacy issues
            if structuralIssues.isEmpty && hasLegacyFail {
                for cmd in commandResults where !cmd.succeeded {
                    issues.append("Command failed (exit \(cmd.exitCode)): \(cmd.command)")
                }
            }
            return VerificationResult(verdict: .fail, issues: issues, verifierModel: "evidence-check")
        }

        // Step 2: Phase B — Content verification via local Ollama (if available)
        if let ollama = ollamaService, ollama.isRunning {
            let evidenceSummary = evidence.isEmpty
                ? "No structured evidence available."
                : EvidenceCollector.formatSummary(entries: evidence)

            let contentResult = await runContentVerification(
                stepInstruction: stepInstruction,
                evidenceSummary: evidenceSummary,
                stepOutput: stepOutput,
                artifactPaths: artifactPaths
            )
            issues.append(contentsOf: contentResult.issues)

            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else {
                verdict = contentResult.verdict
            }

            return VerificationResult(verdict: verdict, issues: issues, verifierModel: contentResult.verifierModel)
        } else {
            // No Ollama — evidence-based structural checks only
            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else if !issues.isEmpty {
                verdict = .warn
            } else {
                verdict = .pass
            }
            return VerificationResult(verdict: verdict, issues: issues, verifierModel: "evidence-only")
        }
    }

    // MARK: - Evidence Issue Extraction

    private func checkEvidenceForIssues(_ evidence: [EvidenceEntry]) -> [String] {
        var issues: [String] = []
        for entry in evidence {
            switch entry.evidence {
            case .commandOutput(let cmd, let exitCode, _) where exitCode != 0:
                issues.append("Command failed (exit \(exitCode)): \(cmd)")
            case .testResults(_, let failed, _) where failed > 0:
                issues.append("Tests failed: \(failed) failure(s)")
            case .textSnippet(let label, let content) where label == "invalid-file" || label == "missing-file" || label == "empty-file":
                issues.append(content)
            default:
                break
            }
        }
        return issues
    }

    // MARK: - Phase B: Content Verification

    private func runContentVerification(
        stepInstruction: String,
        evidenceSummary: String,
        stepOutput: String,
        artifactPaths: [String]
    ) async -> VerificationResult {
        try? await ollamaService?.refreshInstalledModels()
        guard let verifierModel = ollamaService?.installedModels.min(by: { $0.sizeGB < $1.sizeGB }) else {
            logger.info("No Ollama models available for verification — skipping content check")
            return VerificationResult(verdict: .pass, issues: [], verifierModel: "none")
        }

        let prompt = """
        You are a quality verification agent. Check whether this task step's output satisfies its requirements.

        EVIDENCE COLLECTED:
        \(evidenceSummary)

        STEP INSTRUCTION:
        \(stepInstruction)

        STEP OUTPUT (first 2000 chars):
        \(stepOutput.prefix(2000))

        Respond with ONLY a JSON object (no markdown, no explanation):
        {"verdict": "pass" or "warn" or "fail", "issues": ["issue 1", "issue 2"]}

        Rules:
        - "fail" = output does NOT satisfy the instruction requirements, or evidence shows failures
        - "warn" = output mostly satisfies requirements but has minor concerns
        - "pass" = output fully satisfies requirements
        - Empty issues array for "pass"
        """

        guard let generateResult = try? await ollamaService?.generate(
            model: verifierModel.name,
            prompt: prompt,
            system: "You are a strict quality checker. Output only valid JSON."
        ) else {
            logger.warning("Ollama generation failed for verification")
            return VerificationResult(verdict: .warn, issues: ["Ollama verification unavailable"], verifierModel: verifierModel.name)
        }

        return parseVerificationResponse(generateResult.response, verifierModel: verifierModel.name)
    }

    private func parseVerificationResponse(_ response: String, verifierModel: String) -> VerificationResult {
        let cleaned = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8) else {
            logger.warning("Could not parse verification response as UTF-8")
            return VerificationResult(verdict: .warn, issues: ["Verification response unparseable"], verifierModel: verifierModel)
        }

        struct VerdictJSON: Decodable {
            let verdict: String
            let issues: [String]
        }

        guard let parsed = try? JSONDecoder().decode(VerdictJSON.self, from: data) else {
            logger.warning("Could not decode verification JSON: \(cleaned.prefix(200))")
            return VerificationResult(verdict: .warn, issues: ["Verification response unparseable"], verifierModel: verifierModel)
        }

        let verdict: VerificationResult.Verdict
        switch parsed.verdict.lowercased() {
        case "pass": verdict = .pass
        case "fail": verdict = .fail
        default: verdict = .warn
        }

        return VerificationResult(verdict: verdict, issues: parsed.issues, verifierModel: verifierModel)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All tests pass including the 3 new verifier tests.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/StepVerifier.swift GusTests/StepEvidenceTests.swift
git commit -m "feat(4G): refactor StepVerifier to use evidence-based verification"
```

### Task 5: Pipeline Integration

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (two call sites: ~line 1165 and ~line 1343)

**Note:** `preExistingFiles` is not wired in this initial integration — the `EvidenceCollector.collect()` call uses the default empty array. This means `.filesModified` evidence won't be produced yet. Snapshotting file paths before `processStepOutput()` is deferred to the calibration feature, where change detection becomes meaningful. The `collect()` API already supports it; only the call site needs updating later.

- [ ] **Step 1: Add evidence collection at the smart-path verification site**

In `Gus/Services/AgentPipeline.swift`, find the smart-path verification site (around line 1164-1165). Insert the evidence collection block immediately before the existing `// -- Verification gate --` comment, and update the `verifier.verify(...)` call to add the `evidence:` parameter. All subsequent code (vResult handling, emoji switch, issuesSummary, postMessage) remains unchanged.

Find:

```swift
                    // -- Verification gate --
                    if let verifier = stepVerifier {
                        let vResult = await verifier.verify(
                            stepInstruction: step.instruction,
                            stepOutput: step.output,
                            artifactPaths: step.artifactPaths,
                            commandResults: stepResult.commandResults
                        )
```

Replace with:

```swift
                    // -- Evidence collection --
                    let collectedEvidence = EvidenceCollector.collect(
                        writtenFiles: stepResult.writtenFiles,
                        commandResults: stepResult.commandResults.map { ($0.command, $0.exitCode, $0.output) },
                        projectFolder: projectFolder
                    )
                    step.evidence = collectedEvidence
                    try? modelContext.save()

                    // -- Verification gate --
                    if let verifier = stepVerifier {
                        let vResult = await verifier.verify(
                            stepInstruction: step.instruction,
                            stepOutput: step.output,
                            artifactPaths: step.artifactPaths,
                            commandResults: stepResult.commandResults,
                            evidence: collectedEvidence
                        )
```

- [ ] **Step 2: Add evidence collection at the legacy-path verification site**

Same pattern as Step 1. Find the legacy-path verification site (around line 1342-1343). Insert evidence collection before the gate, add `evidence:` parameter. All subsequent code remains unchanged.

Find:

```swift
                                // -- Verification gate --
                                if let verifier = stepVerifier {
                                    let vResult = await verifier.verify(
                                        stepInstruction: step.instruction,
                                        stepOutput: step.output,
                                        artifactPaths: step.artifactPaths,
                                        commandResults: stepResult.commandResults
                                    )
```

Replace with:

```swift
                                // -- Evidence collection --
                                let collectedEvidence = EvidenceCollector.collect(
                                    writtenFiles: stepResult.writtenFiles,
                                    commandResults: stepResult.commandResults.map { ($0.command, $0.exitCode, $0.output) },
                                    projectFolder: projectFolder
                                )
                                step.evidence = collectedEvidence
                                try? modelContext.save()

                                // -- Verification gate --
                                if let verifier = stepVerifier {
                                    let vResult = await verifier.verify(
                                        stepInstruction: step.instruction,
                                        stepOutput: step.output,
                                        artifactPaths: step.artifactPaths,
                                        commandResults: stepResult.commandResults,
                                        evidence: collectedEvidence
                                    )
```

- [ ] **Step 3: Build and run all tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: BUILD SUCCEEDED, all tests pass.

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(4G): wire evidence collection into pipeline at both verification sites"
```

---

## Verification Checklist

After all tasks are complete:

1. **Build:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build` succeeds
2. **Tests:** All StepEvidenceTests pass (~25 tests)
3. **Existing tests:** All previously passing tests still pass
4. **Data model:** `AgentStep.evidenceData` defaults to empty Data (migration-safe)
5. **Evidence round-trip:** All 7 StepEvidence cases encode/decode correctly
6. **TestResultParser:** Correctly parses xcodebuild (total - failed = passed), pytest, Jest formats; returns nil for unrecognized output
7. **EvidenceCollector:** Produces filesCreated vs filesModified based on preExistingFiles; generates commandOutput + testResults for test runner commands; truncates summaries to 500 chars
8. **StepVerifier:** Auto-fails on exitCode != 0 or testResults.failed > 0; Phase B prompt uses structured evidence summary; backwards compatible (works with empty evidence)
9. **Pipeline:** Evidence collected and stored on step at both smart-path and legacy-path sites, regardless of whether verifier is present
