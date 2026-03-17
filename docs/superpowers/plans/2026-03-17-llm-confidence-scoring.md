# LLM Confidence Scoring Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Have every LLM call return a self-reported confidence (0.0–1.0) and wire it into the step model, audit trail, and autonomy decisions — with a forward-compatible two-field design (rawConfidence + calibratedConfidence) so a future calibration system can improve estimates without code changes.

**Architecture:** Extract confidence from LLM structured JSON output. Store raw + calibrated on AgentStep. Pipe `effectiveConfidence` into PolicyEngine for autonomy decisions. Log in audit events for future calibration analysis.

**Tech Stack:** Swift 6, SwiftData, SwiftUI (macOS 15+)

---

## Files to Create

| File | Purpose |
|------|---------|
| `Gus/Services/ConfidenceExtractor.swift` | Pure struct: parse confidence from LLM JSON output |
| `GusTests/ConfidenceExtractorTests.swift` | Tests for confidence extraction |
| `GusTests/ConfidencePipelineTests.swift` | Tests for AgentStep fields + AuditEventKind |

## Files to Modify

| File | Change |
|------|--------|
| `Gus/Models/AgentStep.swift` | Add `rawConfidence`, `calibratedConfidence`, `effectiveConfidence` |
| `Gus/Models/AuditEventKind.swift` | Add `rawConfidence: Double` to `stepCompleted` case |
| `Gus/Services/AgentPipeline.swift` | Extract confidence from LLM output, store on step, pass to audit |
| `Gus/Services/PolicyEngine.swift` | Add `evaluateWithConfidence()` method for confidence-aware decisions |

---

### Task 1: AgentStep Confidence Fields + ConfidenceExtractor

**Files:**
- Modify: `Gus/Models/AgentStep.swift`
- Create: `Gus/Services/ConfidenceExtractor.swift`
- Create: `GusTests/ConfidenceExtractorTests.swift`

#### Part A: Add confidence fields to AgentStep

- [ ] **Step 1: Add rawConfidence and calibratedConfidence to AgentStep**

In `Gus/Models/AgentStep.swift`, add these stored properties after the token tracking section (after line 33, `var estimatedTokens: Int = 0`):

```swift
// Confidence scoring
var rawConfidence: Double = 0.0
var calibratedConfidence: Double? = nil
```

Then add this computed property in the `// MARK: - Computed Properties` section (after `estimatedCostDollars`):

```swift
/// Returns calibrated confidence if available, otherwise raw self-reported confidence.
/// Pipeline and PolicyEngine should always use this property.
var effectiveConfidence: Double {
    calibratedConfidence ?? rawConfidence
}
```

- [ ] **Step 2: Verify build compiles**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

#### Part B: Create ConfidenceExtractor

- [ ] **Step 3: Write the failing tests**

Create `GusTests/ConfidenceExtractorTests.swift`:

```swift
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
        // Regex fallback finds "confidence": 0.9 or confidence: 0.9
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
```

- [ ] **Step 4: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(ConfidenceExtractor|BUILD|TEST)"`
Expected: Compilation errors — `ConfidenceExtractor` not found.

- [ ] **Step 5: Implement ConfidenceExtractor**

Create `Gus/Services/ConfidenceExtractor.swift`:

```swift
import Foundation

/// Extracts self-reported confidence (0.0–1.0) from LLM output.
/// Tries JSON parsing first, falls back to regex, defaults to 0.5.
enum ConfidenceExtractor {
    /// Default confidence when the LLM doesn't report one.
    static let defaultConfidence: Double = 0.5

    /// Extract confidence from LLM output text.
    /// 1. Try JSON parse for "confidence" key
    /// 2. Fall back to regex pattern matching
    /// 3. Default to 0.5 if not found
    static func extract(from output: String) -> Double {
        // Strip markdown fencing if present
        let cleaned = output
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Try JSON parse
        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let confidence = json["confidence"] as? Double {
            return clamp(confidence)
        }

        // Regex fallback: look for "confidence": 0.85 or confidence: 0.85
        if let match = try? NSRegularExpression(
            pattern: #""?confidence"?\s*:\s*(\d+\.?\d*)"#,
            options: .caseInsensitive
        ).firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let range = Range(match.range(at: 1), in: output),
           let value = Double(output[range]) {
            return clamp(value)
        }

        return defaultConfidence
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0.0), 1.0)
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(ConfidenceExtractor|TEST SUCCEEDED|TEST FAILED|Executed)"`
Expected: All ConfidenceExtractorTests pass. TEST SUCCEEDED.

- [ ] **Step 7: Commit**

```bash
git add Gus/Models/AgentStep.swift Gus/Services/ConfidenceExtractor.swift GusTests/ConfidenceExtractorTests.swift
git commit -m "feat(4B): add confidence fields to AgentStep and ConfidenceExtractor"
```

---

### Task 2: AuditEventKind Extension + Audit Tests

**Files:**
- Modify: `Gus/Models/AuditEventKind.swift`
- Create: `GusTests/ConfidencePipelineTests.swift`

- [ ] **Step 1: Write the failing tests for AuditEventKind**

Create `GusTests/ConfidencePipelineTests.swift`:

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(ConfidencePipeline|error:)"`
Expected: Compilation errors — stepCompleted doesn't accept rawConfidence parameter.

- [ ] **Step 3: Update AuditEventKind.stepCompleted**

In `Gus/Models/AuditEventKind.swift`, replace the `stepCompleted` case (line 11):

Old:
```swift
    case stepCompleted(stepID: UUID, inputTokens: Int, outputTokens: Int, costCents: Int, durationSeconds: Double)
```

New:
```swift
    case stepCompleted(stepID: UUID, inputTokens: Int, outputTokens: Int, costCents: Int, durationSeconds: Double, rawConfidence: Double = 0.0)
```

Note: The default value `= 0.0` ensures all existing call sites continue to compile without changes. They will be updated in Task 3 to pass the actual confidence value.

- [ ] **Step 4: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED (all existing tests + new tests pass).

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AuditEventKind.swift GusTests/ConfidencePipelineTests.swift
git commit -m "feat(4B): add rawConfidence to stepCompleted audit event"
```

---

### Task 3: Pipeline Integration — Extract + Store + Log Confidence

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

This task modifies the pipeline at three levels:
1. Add `"confidence"` to the prompt's JSON output format
2. Extract confidence from LLM output via ConfidenceExtractor
3. Store on AgentStep and pass to audit event

- [ ] **Step 1: Add confidence to the JSON output format prompt**

In `Gus/Services/AgentPipeline.swift`, find the output format JSON template (around line 930-935). The current JSON format is:

```swift
                Return your response as JSON with this exact format:
                {
                  "commands": [{"command": "mkdir -p output", "description": "Create output directory"}],
                  "files": [{"path": "relative/path/to/file.ext", "content": "full file content here"}],
                  "summary": "Brief description of what was created/changed"
                }
```

Replace with:

```swift
                Return your response as JSON with this exact format:
                {
                  "commands": [{"command": "mkdir -p output", "description": "Create output directory"}],
                  "files": [{"path": "relative/path/to/file.ext", "content": "full file content here"}],
                  "summary": "Brief description of what was created/changed",
                  "confidence": 0.85
                }

                The "confidence" field (0.0–1.0) is your honest self-assessment of how well your output satisfies the instruction:
                - 0.9–1.0: Fully confident, straightforward task with clear solution
                - 0.7–0.9: High confidence, minor uncertainties
                - 0.5–0.7: Moderate confidence, some assumptions made
                - 0.3–0.5: Low confidence, significant uncertainty
                - 0.0–0.3: Very uncertain, guessing
```

- [ ] **Step 2: Add confidence to StepOutputResult**

Find `struct StepOutputResult` (around line 1854). Add a confidence field:

Old:
```swift
    struct StepOutputResult {
        var writtenFiles: [String] = []
        var commandResults: [CommandResult] = []
        var summary: String = ""

        var isEmpty: Bool { writtenFiles.isEmpty && commandResults.isEmpty && summary.isEmpty }
    }
```

New:
```swift
    struct StepOutputResult {
        var writtenFiles: [String] = []
        var commandResults: [CommandResult] = []
        var summary: String = ""
        var confidence: Double = ConfidenceExtractor.defaultConfidence

        var isEmpty: Bool { writtenFiles.isEmpty && commandResults.isEmpty && summary.isEmpty }
    }
```

- [ ] **Step 3: Extract confidence in processStepOutput**

In `processStepOutput(from:projectFolder:)` (around line 1883), after `result.summary = json["summary"] as? String ?? ""` (line 1894), add:

```swift
        // Extract self-reported confidence
        result.confidence = ConfidenceExtractor.extract(from: output)
```

- [ ] **Step 4: Store confidence on AgentStep — Smart path**

In the smart path step completion (around line 1077), after line 1081 (`step.totalTokens = callResult.usage.totalTokens`), the code processes step output. After `processStepOutput` is called (line 1084), add confidence storage.

Find this block (around line 1123-1127):
```swift
                    } else {
                        // No structured output parsed — store raw output as before
                        step.output = Self.truncate(callResult.output, limit: Self.maxStepOutputChars)
                    }
```

Immediately after this closing brace (after the if/else for structured output), before the cost calculation, add:

```swift
                    // Store confidence
                    step.rawConfidence = stepResult.isEmpty
                        ? ConfidenceExtractor.extract(from: callResult.output)
                        : stepResult.confidence
```

- [ ] **Step 5: Pass confidence to audit — Smart path**

Update the smart path audit call (around line 1145). Replace the existing `auditLedger?.recordStep(...)` call:

Old (single long line):
```swift
                    auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: callResult.usage.inputTokens, outputTokens: callResult.usage.outputTokens, costCents: costCents, durationSeconds: step.startedAt.map { Date().timeIntervalSince($0) } ?? 0), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")
```

New:
```swift
                    auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: callResult.usage.inputTokens, outputTokens: callResult.usage.outputTokens, costCents: costCents, durationSeconds: step.startedAt.map { Date().timeIntervalSince($0) } ?? 0, rawConfidence: step.rawConfidence), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")
```

- [ ] **Step 6: Store confidence on AgentStep — Legacy path**

In the legacy path step completion (around line 1263), after line 1267 (`step.totalTokens = result.usage.totalTokens`), find the equivalent section. After the structured output if/else (around line 1315), before cost calculation, add:

```swift
                                // Store confidence
                                step.rawConfidence = stepResult.isEmpty
                                    ? ConfidenceExtractor.extract(from: result.output)
                                    : stepResult.confidence
```

- [ ] **Step 7: Pass confidence to audit — Legacy path**

Update the legacy path audit call (around line 1333). Replace the existing `auditLedger?.recordStep(...)` call:

Old (single long line):
```swift
                                auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens, costCents: costCents, durationSeconds: step.startedAt.map { Date().timeIntervalSince($0) } ?? 0), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")
```

New:
```swift
                                auditLedger?.recordStep(.stepCompleted(stepID: step.id, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens, costCents: costCents, durationSeconds: step.startedAt.map { Date().timeIntervalSince($0) } ?? 0, rawConfidence: step.rawConfidence), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: "\(currentProvider.label):\(effectiveModel)")
```

- [ ] **Step 8: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED.

- [ ] **Step 9: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(4B): extract confidence from LLM output and wire into pipeline + audit"
```

---

### Task 4: PolicyEngine Confidence-Aware Decisions

**Files:**
- Modify: `Gus/Services/PolicyEngine.swift`
- Append to: `GusTests/ConfidencePipelineTests.swift`

- [ ] **Step 1: Write the failing tests**

Append inside the `ConfidencePipelineTests` struct in `GusTests/ConfidencePipelineTests.swift` (before the closing `}`):

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(adjustForConfidence|error:)"`
Expected: Compilation errors — `adjustForConfidence` not found.

- [ ] **Step 3: Add adjustForConfidence to PolicyEngine**

In `Gus/Services/PolicyEngine.swift`, add this static method before the `// MARK: - Rule Management` section (before line 503):

```swift
    // MARK: - Confidence-Aware Adjustment

    /// Configurable confidence threshold. Below this, medium+ risk approvals escalate to ask.
    static let confidenceThreshold: Double = 0.7

    /// Adjust a policy decision based on LLM confidence.
    /// Only escalates "approve" → "ask" for medium/high risk when confidence is below threshold.
    /// Never downgrades deny or ask decisions. Never escalates low-risk approvals.
    static func adjustForConfidence(
        decision: PolicyDecision,
        effectiveConfidence: Double,
        threshold: Double = PolicyEngine.confidenceThreshold
    ) -> PolicyDecision {
        // Only adjust approved decisions
        guard decision.decision == "approve" else { return decision }

        // Low risk is safe regardless of confidence
        guard decision.riskLevel != "low" else { return decision }

        // If confidence is below threshold, escalate to ask
        if effectiveConfidence < threshold {
            return PolicyDecision(
                decision: "ask",
                reason: "Low confidence (\(String(format: "%.0f%%", effectiveConfidence * 100))) on \(decision.riskLevel ?? "unknown")-risk action — \(decision.reason ?? "no reason")",
                riskLevel: decision.riskLevel,
                ruleID: decision.ruleID,
                projectID: decision.projectID
            )
        }

        return decision
    }
```

- [ ] **Step 4: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/PolicyEngine.swift GusTests/ConfidencePipelineTests.swift
git commit -m "feat(4B): add confidence-aware policy adjustment to PolicyEngine"
```

---

## Verification

1. **Build:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus build` succeeds
2. **Tests:** All new + existing tests pass (0 failures)
3. **AgentStep fields:** `rawConfidence` defaults to 0.0, `calibratedConfidence` defaults to nil, `effectiveConfidence` returns `calibratedConfidence ?? rawConfidence`
4. **ConfidenceExtractor:** Parses confidence from JSON, falls back to regex, defaults to 0.5
5. **Audit trail:** `stepCompleted` events include `rawConfidence` field — the historical data the calibration system needs
6. **PolicyEngine:** `adjustForConfidence()` escalates medium/high-risk approvals when confidence < 0.7, leaves everything else untouched
7. **Forward compatibility:** When calibration system arrives, it sets `calibratedConfidence` on AgentStep. `effectiveConfidence` automatically uses the calibrated value. PolicyEngine and pipeline get better estimates without code changes.
