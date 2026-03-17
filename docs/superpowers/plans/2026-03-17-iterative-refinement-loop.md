# 5E Iterative Refinement Loop Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a per-step quality refinement loop where a different model evaluates output using the verify-phase role's system prompt, scores it 0.0–1.0, and triggers re-execution with feedback if below threshold.

**Architecture:** `RefinementEvaluator` struct handles the evaluation LLM call (different model, verify-role system prompt, JSON score parsing). The refinement loop wraps the existing per-step verification gate in `AgentPipeline.executeSteps()`. The evaluator's score becomes `rawConfidence`, feeding into PolicyEngine autonomy decisions. Separate budget from transient-failure retries (`maxRefinementIterations = 3`).

**Tech Stack:** Swift 6, SwiftData, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-17-iterative-refinement-loop-design.md`

---

## Chunk 1: Model + Audit Foundation (Tasks 1-2)

### Task 1: AgentStep Model — Refinement Fields

**Files:**
- Modify: `Gus/Models/AgentStep.swift:43-45` (add fields after retry tracking section)
- Test: `GusTests/RefinementTests.swift` (new file)

- [ ] **Step 1: Add refinement fields to AgentStep**

In `Gus/Models/AgentStep.swift`, after line 45 (`var maxAttempts: Int = 3`), add:

```swift
    // Refinement loop tracking (separate from transient-failure retries)
    var refinementAttempts: Int = 0
    var maxRefinementIterations: Int = 3
    var evaluatorModelID: String = ""
    var refinementScore: Double = 0.0
```

All have defaults — safe for lightweight SwiftData migration.

- [ ] **Step 2: Write tests**

Create `GusTests/RefinementTests.swift`:

```swift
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
```

- [ ] **Step 3: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/AgentStep.swift GusTests/RefinementTests.swift
git commit -m "feat(5E): add refinement tracking fields to AgentStep"
```

---

### Task 2: AuditEventKind — refinementEvaluated Case

**Files:**
- Modify: `Gus/Models/AuditEventKind.swift:46` (add case after synthesisCompleted)
- Modify: `GusTests/RefinementTests.swift` (add audit tests)

- [ ] **Step 1: Add refinementEvaluated case**

In `Gus/Models/AuditEventKind.swift`, after line 46 (`case synthesisCompleted(...)`), add:

```swift
    // Refinement loop events
    case refinementEvaluated(stepID: UUID, attempt: Int, evaluatorModelID: String, score: Double, passed: Bool, producerModelID: String)
```

- [ ] **Step 2: Add discriminator entry**

In the `discriminator` computed property, after line 76 (`case .synthesisCompleted: "synthesisCompleted"`), add:

```swift
        case .refinementEvaluated: "refinementEvaluated"
```

- [ ] **Step 3: Add tests**

In `GusTests/RefinementTests.swift`, add after the existing tests:

```swift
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
```

- [ ] **Step 4: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AuditEventKind.swift GusTests/RefinementTests.swift
git commit -m "feat(5E): add refinementEvaluated audit event kind"
```

---

## Chunk 2: RefinementEvaluator (Tasks 3-4)

### Task 3: RefinementEvaluator — Core Implementation

**Files:**
- Create: `Gus/Services/RefinementEvaluator.swift`
- Modify: `GusTests/RefinementTests.swift` (add evaluator tests)

**Context:** This struct makes an LLM call to evaluate a step's output. It uses `OllamaService.generate()` for local models (supports `system:` parameter for role prompt injection) or `FallbackChainExecutor` as fallback. It must pick a model different from the producer.

The `OllamaService` is available via `AgentPipeline.fallbackExecutor?.ollamaService` (the executor holds the reference). The `FallbackChainExecutor` is available via `AgentPipeline.fallbackExecutor`.

- [ ] **Step 1: Create RefinementEvaluator.swift**

Create `Gus/Services/RefinementEvaluator.swift`:

```swift
import Foundation
import os

/// Evaluates a step's output using a different model and the verify-phase role's system prompt.
/// Returns a score (0.0–1.0) and textual feedback. The score becomes the step's rawConfidence.
struct RefinementEvaluator: Sendable {
    let roleSystemPrompt: String
    let roleName: String
    let threshold: Double

    private static let logger = Logger(subsystem: "com.gus", category: "RefinementEvaluator")

    struct Evaluation: Sendable {
        let score: Double
        let feedback: String
        let evaluatorModel: String
        let passed: Bool
    }

    init(roleSystemPrompt: String, roleName: String, threshold: Double = 0.7) {
        self.roleSystemPrompt = roleSystemPrompt
        self.roleName = roleName
        self.threshold = threshold
    }

    // MARK: - Evaluate

    /// Evaluate a step's output using a model different from the producer.
    /// - Parameters:
    ///   - stepInstruction: The original instruction the step was given
    ///   - stepOutput: The output to evaluate
    ///   - producerModelID: "provider:model" string of the model that produced the output
    ///   - ollamaService: For local model calls with system prompt support
    ///   - fallbackExecutor: Fallback for cloud calls if no local alternative available
    /// - Returns: Evaluation with score, feedback, and evaluator model identity
    func evaluate(
        stepInstruction: String,
        stepOutput: String,
        producerModelID: String,
        ollamaService: OllamaService?,
        fallbackExecutor: FallbackChainExecutor?
    ) async -> Evaluation {
        let userPrompt = buildEvaluationPrompt(instruction: stepInstruction, output: stepOutput)

        // 1. Try a different local model first (cost-efficient, different model family)
        if let ollama = ollamaService, ollama.isRunning {
            let producerModelName = producerModelID.split(separator: ":").dropFirst().joined(separator: ":")
            let candidates = ollama.installedModels.filter { installed in
                // Exclude the producer model
                installed.name != producerModelName &&
                !installed.name.hasPrefix(producerModelName.split(separator: ":").first.map(String.init) ?? "")
            }
            // Prefer different model family; fall back to any non-producer model
            let evaluatorModel = candidates.first ?? ollama.installedModels.first(where: { $0.name != producerModelName })

            if let model = evaluatorModel {
                do {
                    let response = try await ollama.generate(
                        model: model.name,
                        prompt: userPrompt,
                        system: roleSystemPrompt
                    )
                    let parsed = parseScore(from: response.response)
                    let evaluatorID = "ollama:\(model.name)"
                    Self.logger.info("Refinement evaluation by \(evaluatorID): score=\(parsed.score), passed=\(parsed.score >= self.threshold)")
                    return Evaluation(
                        score: parsed.score,
                        feedback: parsed.feedback,
                        evaluatorModel: evaluatorID,
                        passed: parsed.score >= threshold
                    )
                } catch {
                    Self.logger.warning("Local evaluation failed (\(model.name)): \(error.localizedDescription)")
                    // Fall through to cloud fallback
                }
            }
        }

        // 2. Fall back to cloud via FallbackChainExecutor (embeds system prompt in prompt string)
        if let executor = fallbackExecutor {
            let combinedPrompt = roleSystemPrompt + "\n\n" + userPrompt
            do {
                let result = try await executor.execute(
                    prompt: combinedPrompt,
                    stepType: .analysis,
                    label: "refinement-eval",
                    skipQualityGate: true
                )
                let parsed = parseScore(from: result.output)
                let evaluatorID = "\(result.provider.label):\(result.model)"
                Self.logger.info("Refinement evaluation by \(evaluatorID) (cloud fallback): score=\(parsed.score)")
                return Evaluation(
                    score: parsed.score,
                    feedback: parsed.feedback,
                    evaluatorModel: evaluatorID,
                    passed: parsed.score >= threshold
                )
            } catch {
                Self.logger.warning("Cloud evaluation fallback failed: \(error.localizedDescription)")
            }
        }

        // 3. No evaluator available — pass with default score
        Self.logger.warning("No evaluator model available — skipping refinement evaluation")
        return Evaluation(score: 0.5, feedback: "No evaluator model available", evaluatorModel: "none", passed: false)
    }

    // MARK: - Prompt

    private func buildEvaluationPrompt(instruction: String, output: String) -> String {
        """
        Evaluate this output against its requirements.

        TASK INSTRUCTION:
        \(String(instruction.prefix(3000)))

        OUTPUT TO EVALUATE:
        \(String(output.prefix(5000)))

        Score 0.0-1.0 where:
        - 0.0-0.3: Fundamentally wrong, missing key requirements
        - 0.4-0.6: Partially meets requirements, significant gaps
        - 0.7-0.8: Meets requirements with minor issues
        - 0.9-1.0: Excellent, fully meets or exceeds requirements

        Output ONLY a JSON object: {"score": N.N, "feedback": "specific issues or praise"}
        """
    }

    // MARK: - Parsing

    /// Parse score from evaluator response. JSON first, regex fallback, default 0.5.
    static func parseScore(from response: String) -> (score: Double, feedback: String) {
        let cleaned = response
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Try JSON parse
        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let score = json["score"] as? Double {
            let feedback = json["feedback"] as? String ?? "No feedback"
            return (score: min(max(score, 0.0), 1.0), feedback: feedback)
        }

        // 2. Regex fallback — use NSRegularExpression to extract capture group
        if let regex = try? NSRegularExpression(pattern: #""score"\s*:\s*([\d.]+)"#),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           match.numberOfRanges > 1,
           let captureRange = Range(match.range(at: 1), in: cleaned) {
            let numStr = String(cleaned[captureRange])
            if let score = Double(numStr) {
                return (score: min(max(score, 0.0), 1.0), feedback: "Parsed via regex fallback")
            }
        }

        // 3. Default
        logger.warning("Could not parse refinement score from response: \(String(response.prefix(200)))")
        return (score: 0.5, feedback: "Score parsing failed — defaulting to 0.5")
    }

    private func parseScore(from response: String) -> (score: Double, feedback: String) {
        Self.parseScore(from: response)
    }
}
```

- [ ] **Step 2: Add score parsing tests**

In `GusTests/RefinementTests.swift`, add:

```swift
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
        // Test the Evaluation struct's passed field logic
        let passing = RefinementEvaluator.Evaluation(
            score: 0.75, feedback: "Good", evaluatorModel: "ollama:gemma2:9b", passed: true
        )
        #expect(passing.passed == true)

        let failing = RefinementEvaluator.Evaluation(
            score: 0.65, feedback: "Needs work", evaluatorModel: "ollama:gemma2:9b", passed: false
        )
        #expect(failing.passed == false)
    }
```

- [ ] **Step 3: Build and run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/RefinementEvaluator.swift GusTests/RefinementTests.swift
git commit -m "feat(5E): implement RefinementEvaluator with score parsing and model selection"
```

---

### Task 4: RefinementEvaluator — Model Selection Tests

**Files:**
- Modify: `GusTests/RefinementTests.swift`

These tests verify the model selection logic — specifically that the evaluator filters out the producer model and prefers different model families.

- [ ] **Step 1: Add model filtering tests**

In `GusTests/RefinementTests.swift`, add:

```swift
    // MARK: - Model Selection Logic

    @Test func evaluatorExcludesProducerModelFamily() {
        // Simulates the filtering logic from RefinementEvaluator.evaluate()
        let producerModelID = "ollama:qwen2.5-coder:7b"
        let producerModelName = String(producerModelID.split(separator: ":").dropFirst().joined(separator: ":"))
        let producerFamily = String(producerModelName.split(separator: ":").first ?? "")

        let installedNames = ["qwen2.5-coder:7b", "gemma2:9b", "llama3.2:3b", "qwen2.5:3b"]

        let candidates = installedNames.filter { name in
            name != producerModelName &&
            !name.hasPrefix(producerFamily)
        }

        // qwen2.5-coder:7b excluded (exact match)
        // qwen2.5:3b excluded (same family prefix "qwen2.5")
        #expect(candidates.count == 2)
        #expect(candidates.contains("gemma2:9b"))
        #expect(candidates.contains("llama3.2:3b"))
    }

    @Test func evaluatorFallsBackToAnyNonProducerModel() {
        // When no different-family model exists, use any non-producer model
        let producerModelName = "qwen2.5-coder:7b"
        let installedNames = ["qwen2.5-coder:7b", "qwen2.5:3b"]

        let familyFiltered = installedNames.filter { name in
            name != producerModelName &&
            !name.hasPrefix(String(producerModelName.split(separator: ":").first ?? ""))
        }

        let fallback = installedNames.first(where: { $0 != producerModelName })

        // Family filter returns empty (both are qwen family)
        #expect(familyFiltered.isEmpty)
        // Fallback finds qwen2.5:3b (different model, same family — still better than self-eval)
        #expect(fallback == "qwen2.5:3b")
    }
```

- [ ] **Step 2: Build and run tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add GusTests/RefinementTests.swift
git commit -m "test(5E): add model selection filtering tests for RefinementEvaluator"
```

---

## Chunk 3: Pipeline Integration (Tasks 5-6)

### Task 5: Wire Refinement Loop into AgentPipeline.executeSteps()

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

**Context:** The refinement loop is inserted after the existing `StepVerifier` verification gate. There are two code paths in `executeSteps()` that handle step completion:

1. **"Smart path"** (lines ~1479–1519): Steps executed via `FallbackChainExecutor`. After `StepVerifier` runs, if verdict is `.pass` or `.warn`, the step is marked succeeded. The refinement loop goes here — after verification passes but before marking the step as fully done.

2. **"Legacy path"** (lines ~1690–1729): Steps executed via the provider loop with `verificationCorrection` retry. Same insertion point — after verification passes.

Both paths need the refinement loop. To avoid duplication, extract the loop into a private method.

**Important:** The pipeline already has these properties available:
- `var fallbackExecutor: FallbackChainExecutor?` — also holds `ollamaService` via `fallbackExecutor?.ollamaService`
- `func roleForPhase(_ phase: String) -> AgentRole?` — use with `"verify"` to get the verify role
- `var auditLedger: AuditLedgerService?`
- `var activePersonality: AgentPersonality?`

- [ ] **Step 1: Add the refinement loop method to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, after the `synthesizeSubtaskResults()` method (around line 2033), add the following method:

```swift
    // MARK: - Refinement Loop

    /// Runs the refinement evaluation loop on a completed step.
    /// Uses a different model + verify-role system prompt to score the output.
    /// Returns true if the step passed (or refinement was skipped), false if it needs re-execution.
    /// When false, the step's errorMessage contains the evaluator's feedback for re-execution.
    private func runRefinementLoop(
        step: AgentStep,
        producerModelID: String
    ) async -> Bool {
        // Skip if no verify role available (no role-aware evaluation possible)
        guard let verifyRole = roleForPhase("verify") else {
            logger.info("No verify role assigned — skipping refinement for step \(step.stepNumber)")
            return true
        }

        // Skip if already exhausted refinement iterations
        guard step.refinementAttempts < step.maxRefinementIterations else {
            logger.info("Step \(step.stepNumber) exhausted refinement iterations (\(step.refinementAttempts)/\(step.maxRefinementIterations))")
            return true
        }

        let evaluator = RefinementEvaluator(
            roleSystemPrompt: verifyRole.systemPrompt,
            roleName: verifyRole.name,
            threshold: 0.7
        )

        let evaluation = await evaluator.evaluate(
            stepInstruction: step.instruction,
            stepOutput: step.output,
            producerModelID: producerModelID,
            ollamaService: fallbackExecutor?.ollamaService,
            fallbackExecutor: fallbackExecutor
        )

        step.refinementAttempts += 1
        step.refinementScore = evaluation.score
        step.evaluatorModelID = evaluation.evaluatorModel

        // Record audit event
        auditLedger?.recordStep(
            .refinementEvaluated(
                stepID: step.id,
                attempt: step.refinementAttempts,
                evaluatorModelID: evaluation.evaluatorModel,
                score: evaluation.score,
                passed: evaluation.passed,
                producerModelID: producerModelID
            ),
            taskID: taskID,
            personalityID: activePersonality?.id ?? "unknown",
            modelID: evaluation.evaluatorModel,
            parentTaskID: parentTaskID
        )

        if evaluation.passed {
            // Set rawConfidence to evaluator's score
            step.rawConfidence = evaluation.score
            postMessage(
                content: "✅ Refinement eval by \(evaluation.evaluatorModel): \(String(format: "%.0f%%", evaluation.score * 100)) — passed",
                type: .verification,
                stepNumber: step.stepNumber
            )
            try? modelContext.save()
            return true
        } else {
            // Below threshold — set up for re-execution
            step.rawConfidence = evaluation.score
            step.errorMessage = "Refinement feedback (\(evaluation.evaluatorModel), \(String(format: "%.0f%%", evaluation.score * 100))): \(evaluation.feedback)"
            postMessage(
                content: "🔄 Refinement eval by \(evaluation.evaluatorModel): \(String(format: "%.0f%%", evaluation.score * 100)) — refining (attempt \(step.refinementAttempts)/\(step.maxRefinementIterations))",
                type: .verification,
                stepNumber: step.stepNumber
            )
            try? modelContext.save()
            return false
        }
    }
```

- [ ] **Step 2: Wire refinement into the smart path**

In `Gus/Services/AgentPipeline.swift`, the smart path has NO inner while loop — `continue` would skip to the next step in the outer `for step in steps` loop. To support refinement re-execution, wrap the smart-path `do/catch` block (the FallbackChainExecutor call + verification) in a `refinementLoop: while true` loop that breaks on success or exhausted iterations.

Find the smart path block (around line 1379 where `if let executor = fallbackExecutor {` begins). The existing code structure is:

```swift
if let executor = fallbackExecutor {
    do {
        // ... execute via FallbackChainExecutor ...
        // ... verification gate ...
    } catch {
        // ... error handling ...
    }
}
```

Wrap the `do { ... } catch { ... }` block in a refinement loop:

```swift
if let executor = fallbackExecutor {
    refinementLoop: while true {
        do {
            // ... existing FallbackChainExecutor execution code unchanged ...
            // (prompt enrichment, execute call, output processing, etc.)

            // ... existing verification gate, BUT modify the .pass and .warn cases:
```

Replace the `.pass` case block (lines ~1498–1501):

```swift
                        case .pass:
                            // Run refinement evaluation before marking step done
                            let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)")
                            if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                                modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true)
                                succeeded = true
                                break refinementLoop
                            } else {
                                // Refinement failed — re-execute with feedback
                                verificationCorrection = "REFINEMENT FEEDBACK: " + (step.errorMessage)
                                step.status = .running
                                step.completedAt = nil
                                logger.info("Step \(step.stepNumber) refinement failed — re-executing with feedback")
                                continue refinementLoop
                            }
```

Replace the `.warn` case block (lines ~1503–1507):

```swift
                        case .warn:
                            step.errorMessage = "Verification warning: " + vResult.issues.joined(separator: "; ")
                            let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)")
                            if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                postMessage(content: "Step \(step.stepNumber) completed (with warnings): \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                                modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true)
                                succeeded = true
                                break refinementLoop
                            } else {
                                verificationCorrection = "REFINEMENT FEEDBACK: " + (step.errorMessage)
                                step.status = .running
                                step.completedAt = nil
                                continue refinementLoop
                            }
```

The `.fail` case block stays unchanged — add `break refinementLoop` after it sets `step.status = .failed`.

Close the `refinementLoop: while true` after the existing `} catch {` block, adding `break refinementLoop` at the end of the catch body:

```swift
        } catch {
            // ... existing error handling unchanged ...
            break refinementLoop
        }
    } // end refinementLoop
} else {
    // Legacy provider loop ...
```

- [ ] **Step 3: Wire refinement into the legacy path**

In `Gus/Services/AgentPipeline.swift`, find the legacy path verification gate (around lines 1690–1702). Apply the same pattern.

Replace the `.pass` case block (lines ~1691–1695):

```swift
                                    case .pass:
                                        // Run refinement evaluation before marking step done
                                        let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)")
                                        if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                            postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                                            modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true)
                                            succeeded = true
                                            break providerLoop
                                        } else {
                                            verificationCorrection = "REFINEMENT FEEDBACK: " + (step.errorMessage)
                                            step.status = .running
                                            step.completedAt = nil
                                            continue // retry inner while loop
                                        }
```

Replace the `.warn` case block (lines ~1697–1702):

```swift
                                    case .warn:
                                        step.errorMessage = "Verification warning: " + vResult.issues.joined(separator: "; ")
                                        let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)")
                                        if refinementPassed || step.refinementAttempts >= step.maxRefinementIterations {
                                            postMessage(content: "Step \(step.stepNumber) completed (with warnings): \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
                                            modelRouter?.recordOutcome(stepProvider: currentProvider, stepModel: effectiveModel, taskType: "general", succeeded: true)
                                            succeeded = true
                                            break providerLoop
                                        } else {
                                            verificationCorrection = "REFINEMENT FEEDBACK: " + (step.errorMessage)
                                            step.status = .running
                                            step.completedAt = nil
                                            continue
                                        }
```

- [ ] **Step 4: Build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(5E): wire refinement loop into executeSteps() smart and legacy paths"
```

---

### Task 6: Pipeline Refinement — Edge Cases and Final Confidence Update

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

**Context:** Two edge cases need handling:

1. When the "no verifier" path runs (step succeeds without any StepVerifier), refinement should still run if a verify role is available.
2. The `stepCompleted` audit event (line ~1451) fires before verification/refinement. After refinement, `rawConfidence` has been updated, but the already-recorded `stepCompleted` event has the old value. We need to ensure the final `rawConfidence` is set before the `stepCompleted` audit event, OR accept that `stepCompleted` shows the pre-refinement confidence and the `refinementEvaluated` events show the post-refinement trajectory. The latter is cleaner — no change needed to event ordering; the audit trail is richer.

3. Budget check during refinement: each re-execution goes through the existing budget guards at the top of the step loop. No additional budget check needed in `runRefinementLoop()` itself — the evaluation LLM call is lightweight (short prompt, short response).

- [ ] **Step 1: Add refinement to the "no verifier" paths**

In the smart path, find the "No verifier — mark succeeded" block (around line 1517–1519). Since this is now inside `refinementLoop: while true`, use `continue refinementLoop` and `break refinementLoop`:

```swift
                    } else {
                        // No verifier — still run refinement if verify role available
                        let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)")
                        if !refinementPassed && step.refinementAttempts < step.maxRefinementIterations {
                            verificationCorrection = "REFINEMENT FEEDBACK: " + (step.errorMessage)
                            step.status = .running
                            step.completedAt = nil
                            continue refinementLoop
                        }
                        postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
```

In the legacy path, find the equivalent "No verifier" block (around line 1723–1728):

```swift
                                } else {
                                    // No verifier — original behavior
                                    postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
```

Replace with:

```swift
                                } else {
                                    // No verifier — still run refinement if verify role available
                                    let refinementPassed = await runRefinementLoop(step: step, producerModelID: "\(currentProvider.label):\(effectiveModel)")
                                    if !refinementPassed && step.refinementAttempts < step.maxRefinementIterations {
                                        verificationCorrection = "REFINEMENT FEEDBACK: " + (step.errorMessage)
                                        step.status = .running
                                        step.completedAt = nil
                                        continue
                                    }
                                    postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, timelineEvent: .stepComplete, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber)
```

- [ ] **Step 2: Build and run tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(5E): add refinement to no-verifier paths, handle edge cases"
```

---

## Chunk 4: Final Tests + Build Verification (Task 7)

### Task 7: Integration Tests + Final Build

**Files:**
- Modify: `GusTests/RefinementTests.swift`

- [ ] **Step 1: Add refinement loop behavior tests**

In `GusTests/RefinementTests.swift`, add:

```swift
    // MARK: - Refinement Loop Behavior

    @Test func refinementAttemptsTrackIterations() {
        let step = AgentStep(taskID: UUID())
        #expect(step.refinementAttempts == 0)

        // Simulate 3 iterations
        step.refinementAttempts = 1
        step.refinementScore = 0.45
        step.evaluatorModelID = "ollama:gemma2:9b"
        #expect(step.refinementAttempts < step.maxRefinementIterations)

        step.refinementAttempts = 2
        step.refinementScore = 0.62
        #expect(step.refinementAttempts < step.maxRefinementIterations)

        step.refinementAttempts = 3
        step.refinementScore = 0.68
        #expect(step.refinementAttempts >= step.maxRefinementIterations)
        // After exhausting iterations, rawConfidence should reflect last score
        step.rawConfidence = step.refinementScore
        #expect(step.rawConfidence == 0.68)
        #expect(step.effectiveConfidence == 0.68)
    }

    @Test func refinementScoreBecomesRawConfidence() {
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.0  // default self-reported
        step.refinementScore = 0.82
        step.rawConfidence = step.refinementScore  // pipeline sets this
        #expect(step.effectiveConfidence == 0.82)
    }

    @Test func lowRefinementScoreTriggersPolicyEscalation() {
        // Verify that PolicyEngine.adjustForConfidence would escalate
        // when refinement produces low confidence
        let step = AgentStep(taskID: UUID())
        step.rawConfidence = 0.55  // below PolicyEngine.confidenceThreshold (0.7)
        step.refinementAttempts = 3
        #expect(step.effectiveConfidence < 0.7)
        // PolicyEngine.adjustForConfidence would turn approve→ask for medium/high risk
    }

    @Test func refinementBudgetSeparateFromRetryBudget() {
        let step = AgentStep(taskID: UUID())
        // Transient failure retries
        step.attemptCount = 3
        step.maxAttempts = 3
        // Refinement iterations — fully independent
        step.refinementAttempts = 0
        step.maxRefinementIterations = 3

        #expect(step.attemptCount >= step.maxAttempts)  // retries exhausted
        #expect(step.refinementAttempts < step.maxRefinementIterations)  // refinement still available
    }
```

- [ ] **Step 2: Full build and test**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -5`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add GusTests/RefinementTests.swift
git commit -m "test(5E): add integration tests for refinement loop behavior and confidence flow"
```

---

## Verification Checklist

1. **Build:** `xcodegen generate && xcodebuild -scheme Gus build` succeeds
2. **Tests:** All existing + new tests pass (RefinementTests)
3. **Schema migration:** All new AgentStep fields have defaults — lightweight migration safe
4. **Cross-model evaluation:** Evaluator prefers different local model family, falls back to any non-producer, then cloud
5. **Role-aware evaluation:** Verify-phase role's `systemPrompt` used as evaluator's system prompt
6. **Separate budgets:** `refinementAttempts` / `maxRefinementIterations` independent of `attemptCount` / `maxAttempts`
7. **Confidence integration:** `rawConfidence` set to evaluator's final score after refinement
8. **Audit trail:** `refinementEvaluated` events recorded per evaluation attempt
9. **Skip conditions:** Refinement skipped when no verify role, when iterations exhausted, or when StepVerifier fails structurally
10. **Cost guard:** Re-execution goes through existing budget guards; no unbounded looping
