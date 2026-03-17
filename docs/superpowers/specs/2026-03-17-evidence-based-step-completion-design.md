# Evidence-Based Step Completion (4G) Design Spec

## Goal

Structured, machine-queryable evidence attached to each pipeline step — so verification uses typed data instead of parsing natural language, and future calibration can programmatically assess step quality.

## Context

GUS's pipeline executes tasks through multi-step plans. Each step produces output (files, commands, LLM responses) that is currently verified by StepVerifier in two phases:
- **Phase A (structural):** File existence, magic bytes, exit codes — produces a raw pass/fail
- **Phase B (content):** LLM reads raw output text and judges whether it satisfies the instruction

The problem: evidence is scattered across unstructured output text and status messages. "Did tests pass?" requires parsing `"Executed 45 tests, with 0 failures"` from raw command output. Calibration needs machine-checkable assertions like `testResults(passed: 45, failed: 0, skipped: 2)`.

### Design Decisions

1. **Evidence collector subsumes Phase A** — the collector IS the structural verifier. Phase A becomes "build evidence array." Phase B receives structured evidence instead of raw text.
2. **No acceptance criteria on steps yet** — evidence is collected for observability and calibration readiness. The pass/fail verdict stays with the LLM content verifier (Phase B). Acceptance criteria layer on later with the calibration feature.
3. **AgentPersonality/AgentRole coexistence** — evidence collection is independent of roles/personalities. It operates at the step execution layer, below the prompt layer.

---

## Data Model

### StepEvidence (`Gus/Models/StepEvidence.swift`)

```swift
enum StepEvidence: Codable, Sendable, Equatable {
    case testResults(passed: Int, failed: Int, skipped: Int)
    case filesCreated([String])       // paths
    case filesModified([String])      // paths — only collected when preExistingFiles provided
    case metric(name: String, before: Double?, after: Double)
    case commandOutput(command: String, exitCode: Int, summary: String)
    // Note: exitCode is Int (not Int32) for Codable simplicity.
    // CommandResult.exitCode (Int32) is widened to Int when stored.
    case textSnippet(label: String, content: String)
    case url(label: String, url: String)
}
```

### EvidenceEntry (`Gus/Models/StepEvidence.swift`)

```swift
struct EvidenceEntry: Codable, Sendable, Equatable {
    let evidence: StepEvidence
    let collectedAt: Date
}
```

### AgentStep Changes (`Gus/Models/AgentStep.swift`)

New stored property (with default for lightweight migration):
```swift
var evidenceData: Data = Data()
```

Computed accessor:
```swift
var evidence: [EvidenceEntry] {
    get { (try? JSONDecoder().decode([EvidenceEntry].self, from: evidenceData)) ?? [] }
    set { evidenceData = (try? JSONEncoder().encode(newValue)) ?? Data() }
}
```

---

## EvidenceCollector (`Gus/Services/EvidenceCollector.swift`)

Pure struct, no dependencies (no Ollama, no SwiftData, no network). Fully testable.

### Public API

```swift
struct EvidenceCollector {
    /// Collect evidence from step execution results.
    /// - Parameters:
    ///   - writtenFiles: Paths of files created by the step
    ///   - commandResults: Array of (command, exitCode, output) tuples from shell execution
    ///   - projectFolder: Root path for resolving relative paths
    /// - Returns: Array of timestamped evidence entries
    static func collect(
        writtenFiles: [String],
        commandResults: [(command: String, exitCode: Int32, output: String)],
        preExistingFiles: [String] = [],
        projectFolder: String
    ) -> [EvidenceEntry]

    /// Format evidence entries as a human-readable summary for the Phase B verification prompt.
    /// Returns a multi-line string like:
    /// "- Files created: 3 (src/Model.swift, src/Service.swift, Tests/ModelTests.swift)\n- Command: \"swift build\" → exit 0\n- Test results: 45 passed, 0 failed, 2 skipped"
    static func formatSummary(entries: [EvidenceEntry]) -> String
}
```

### Collection Logic

1. **File evidence** — for each path in `writtenFiles`:
   - Check file exists and is non-empty
   - If path also appears in `preExistingFiles` → include in `.filesModified`; otherwise → include in `.filesCreated`
   - Validate magic bytes for known types (JPEG: 0xFFD8, PNG: 0x89504E47, GIF: 0x474946, WEBP: RIFF...WEBP, PDF: 0x25504446)
   - If magic bytes mismatch (e.g., file claims to be .png but has HTML error page content) → add `.textSnippet(label: "invalid-file", content: "Expected PNG but found HTML at path")`

2. **Command evidence** — for each command result:
   - Always produce `.commandOutput(command:exitCode:summary:)` where summary is output truncated to 500 chars. Note: `CommandResult.exitCode` is `Int32`; widen to `Int` when storing in the evidence enum.
   - If `TestResultParser.parse(output:)` returns a result → also produce `.testResults(passed:failed:skipped:)`

3. **Timestamps** — each `EvidenceEntry` gets `collectedAt: Date()` at creation time

### What moves from StepVerifier Phase A

| Old Phase A Check | New Evidence Type |
|---|---|
| Command exit codes | `.commandOutput` with `exitCode` |
| File exists + non-empty | `.filesCreated` |
| Magic byte validation | `.filesCreated` + `.textSnippet` for mismatches |
| HTML error page detection | `.textSnippet(label: "invalid-file", ...)` |

---

## TestResultParser (`Gus/Services/TestResultParser.swift`)

Pure struct with pattern matchers for common test runner output formats.

```swift
struct TestResultParser {
    struct Result {
        let passed: Int
        let failed: Int
        let skipped: Int
    }

    /// Attempts to parse test results from command output.
    /// Returns nil if no recognized test output pattern is found.
    static func parse(output: String) -> Result?
}
```

### Supported Formats

| Runner | Pattern | Example |
|--------|---------|---------|
| xcodebuild | `Executed N tests, with N failures` | `Executed 45 tests, with 2 failures (1 unexpected) in 3.456 (3.789) seconds`. Note: no explicit `passed` count — compute as `total - failed`. |
| pytest | `N passed, N failed, N skipped` | `====== 12 passed, 1 failed, 3 skipped in 4.56s ======` |
| Jest/Vitest | `Tests:\s+N passed, N failed` | `Tests:  42 passed, 0 failed, 2 skipped, 44 total` |

Returns `nil` for unrecognized output — the command stays as `.commandOutput` without a `.testResults` companion.

---

## StepVerifier Refactor (`Gus/Services/StepVerifier.swift`)

### Before (current)

```
Phase A: structural checks → issues list
Phase B: LLM reads raw output + issues → verdict
```

### After

```
Step 1: EvidenceCollector.collect() → [EvidenceEntry]
Step 2: Quick structural check from evidence (any exitCode != 0? any testResults.failed > 0?)
Step 3: Build Phase B prompt with structured evidence summary
Step 4: LLM reads evidence summary + instruction → verdict
Step 5: Store evidence on AgentStep
```

### Phase B Prompt Change

Old:
```
Here is the step output:
{raw output text}

Artifacts created: {file list}
Structural issues: {issues from Phase A}

Does this output satisfy the instruction?
```

New:
```
EVIDENCE COLLECTED:
- Files created: 3 (src/Model.swift, src/Service.swift, Tests/ModelTests.swift)
- Command: "swift build" → exit 0
- Test results: 45 passed, 0 failed, 2 skipped
- Command: "swiftlint" → exit 1 (summary: "2 warnings in Model.swift")

STEP INSTRUCTION: "{instruction}"

Does this evidence satisfy the step instruction?
```

### Evidence Storage

After verification completes (regardless of verdict), the collected evidence is stored on the step:
```swift
step.evidence = collectedEvidence
try? modelContext.save()
```

This ensures evidence is persisted even for failed steps — critical for calibration analysis.

---

## Pipeline Integration

### Where Evidence Collection Happens

In `AgentPipeline.executeSteps()`, after `processStepOutput()` writes files and runs commands:

1. `processStepOutput()` already returns `StepOutputResult` with `writtenFiles` and command results
2. Before calling `StepVerifier.verify()`, collect evidence from the step result
3. Pass evidence to StepVerifier (new parameter) so it can use it in Phase B and store it

The change is small — evidence collection happens between output processing and verification, which is exactly where Phase A structural checks used to happen.

### Dual Call Sites

There are two `if let verifier = stepVerifier` sites in `executeSteps()`:
1. **Smart path** (~line 1165) — used when `fallbackExecutor` is set
2. **Legacy path** (~line 1343) — used for manual provider fallback loops

Both sites need the same evidence collection insertion. The `stepResult` variable from `processStepOutput()` is in scope at both locations.

### Fallback Behavior

If `stepVerifier` is nil (verification disabled), evidence is still collected and stored on the step at both call sites. Evidence collection is independent of verification — it's a pure observation of what happened.

---

## Files Summary

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/StepEvidence.swift` | `StepEvidence` enum + `EvidenceEntry` struct |
| `Gus/Services/EvidenceCollector.swift` | Collects evidence from step results |
| `Gus/Services/TestResultParser.swift` | Parses test runner output into structured results |
| `GusTests/StepEvidenceTests.swift` | All tests for evidence types, collector, parser, verifier integration |

### Modified Files
| File | Change |
|------|--------|
| `Gus/Models/AgentStep.swift` | Add `evidenceData: Data = Data()` + computed `evidence` accessor |
| `Gus/Services/StepVerifier.swift` | Phase A → EvidenceCollector, Phase B receives structured evidence, stores evidence on step |
| `Gus/Services/AgentPipeline.swift` | Collect evidence after processStepOutput, pass to verifier, store on step when verifier is nil |

---

## Testing Strategy

- **StepEvidence encoding/decoding** — round-trip each of the 7 evidence cases through JSON, verify associated values preserved
- **EvidenceEntry timestamp** — verify `collectedAt` is captured
- **EvidenceCollector file evidence** — mock file system: existing file → `.filesCreated`, missing file → not included, empty file → not included
- **EvidenceCollector command evidence** — command with exit 0 → `.commandOutput` with exitCode 0, command with exit 1 → `.commandOutput` with exitCode 1
- **EvidenceCollector test detection** — command output containing xcodebuild format → produces both `.commandOutput` and `.testResults`
- **TestResultParser xcodebuild** — `"Executed 45 tests, with 2 failures (1 unexpected) in 3.456 (3.789) seconds"` → `Result(passed: 43, failed: 2, skipped: 0)`
- **TestResultParser pytest** — `"====== 12 passed, 1 failed, 3 skipped in 4.56s ======"` → `Result(passed: 12, failed: 1, skipped: 3)`
- **TestResultParser Jest** — `"Tests:  42 passed, 0 failed, 2 skipped, 44 total"` → `Result(passed: 42, failed: 0, skipped: 2)`
- **TestResultParser unrecognized** — `"Building project..."` → `nil`
- **AgentStep evidence accessor** — round-trip `[EvidenceEntry]` through Data property
- **Evidence summary formatting** — verify `EvidenceCollector.formatSummary(entries:)` produces the expected human-readable format for Phase B prompt
- **StepVerifier integration** — verify refactored verifier stores evidence on step after verification

Expected: ~20-25 tests.

---

## Known Limitations

- **No UI for evidence** — evidence is stored but not displayed. Dashboard evidence view is a future feature.
- **No automated verdict from evidence** — Phase B LLM still makes the pass/fail call. Rule-based verdicts (e.g., "if testResults.failed > 0, auto-fail") come with calibration.
- **No acceptance criteria on steps** — steps remain freeform instructions. Structured acceptance criteria that map to evidence types are a future calibration feature.
- **TestResultParser is best-effort** — only handles 3 test runner formats. Returns nil for unrecognized output, which is safe (evidence falls back to `.commandOutput`).
- **File modification detection is simple** — `.filesModified` is produced when a written path also appears in the `preExistingFiles` parameter. The pipeline must snapshot existing file paths before running `processStepOutput()` and pass them to the collector. No git-diff-level change detection.
