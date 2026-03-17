# Enhanced Circuit Breakers Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make overnight agent execution safe — blast radius scoring, token budget monitoring, cost analytics dashboard, and a dead man's switch with emergency contacts.

**Architecture:** Four independent subsystems: BlastRadiusGuard (proactive safety scoring in pipeline), TokenBudgetMonitor (estimate-based budget with alerts), CostTrendingService (analytics over TokenUsageRecord), DeadManSwitch (inactivity watchdog with WhatsApp notification). Each is a separate `@Observable` service wired through GusApp.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, macOS 15+, XcodeGen, SwiftUI Charts

**Spec:** `docs/superpowers/specs/2026-03-16-enhanced-circuit-breakers-design.md`

**Build command:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build`

**Test command:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test`

---

## Chunk 1: BlastRadiusGuard

### Task 1: BlastRadiusPattern Model + JSON Loading

**Files:**
- Create: `Gus/Services/BlastRadiusGuard.swift`
- Create: `Gus/Resources/blast-radius-patterns.json`
- Create: `GusTests/BlastRadiusGuardTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/BlastRadiusGuardTests.swift`:

```swift
import XCTest
@testable import Gus

final class BlastRadiusGuardTests: XCTestCase {

    func testMatchTargetRawValues() {
        XCTAssertEqual(BlastRadiusMatchTarget.command.rawValue, "command")
        XCTAssertEqual(BlastRadiusMatchTarget.filePath.rawValue, "filePath")
        XCTAssertEqual(BlastRadiusMatchTarget.argument.rawValue, "argument")
    }

    func testPatternDecodingFromJSON() throws {
        let json = """
        {"pattern": "rm\\\\s+-rf", "matchTarget": "command", "score": 4, "reason": "Recursive delete"}
        """.data(using: .utf8)!
        let pattern = try JSONDecoder().decode(BlastRadiusPattern.self, from: json)
        XCTAssertEqual(pattern.pattern, "rm\\s+-rf")
        XCTAssertEqual(pattern.matchTarget, .command)
        XCTAssertEqual(pattern.score, 4)
        XCTAssertEqual(pattern.reason, "Recursive delete")
    }

    func testLoadDefaultPatterns() {
        let guard_ = BlastRadiusGuard()
        XCTAssertGreaterThan(guard_.patterns.count, 0)
        // Should have at least the critical rm -rf pattern
        let hasRmRf = guard_.patterns.contains { $0.pattern.contains("rm") && $0.score >= 4 }
        XCTAssertTrue(hasRmRf)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*BlastRadius|BUILD)'`
Expected: FAIL — `BlastRadiusGuard` not found

- [ ] **Step 3: Create the default patterns JSON**

Create `Gus/Resources/blast-radius-patterns.json`:

```json
[
  {"pattern": "rm\\s+-rf\\s+/", "matchTarget": "command", "score": 5, "reason": "Recursive delete from root"},
  {"pattern": "drop\\s+database", "matchTarget": "command", "score": 5, "reason": "Database destruction"},
  {"pattern": "push.*--force.*(main|master)", "matchTarget": "command", "score": 5, "reason": "Force push to main"},
  {"pattern": "rm\\s+-rf", "matchTarget": "command", "score": 4, "reason": "Recursive delete"},
  {"pattern": "deploy|publish", "matchTarget": "command", "score": 4, "reason": "Production deployment"},
  {"pattern": "\\.env|credentials|secrets", "matchTarget": "filePath", "score": 4, "reason": "Sensitive file access"},
  {"pattern": "send|email|notify.*production", "matchTarget": "command", "score": 4, "reason": "Production notifications"},
  {"pattern": "git\\s+push", "matchTarget": "command", "score": 3, "reason": "Push to remote"},
  {"pattern": "drop|truncate|delete\\s+from", "matchTarget": "command", "score": 3, "reason": "Data mutation"},
  {"pattern": "/usr/|/etc/|/System/", "matchTarget": "filePath", "score": 3, "reason": "System directory access"},
  {"pattern": "chmod|chown", "matchTarget": "command", "score": 2, "reason": "Permission changes"},
  {"pattern": "npm\\s+publish|cargo\\s+publish", "matchTarget": "command", "score": 2, "reason": "Package publishing"}
]
```

- [ ] **Step 4: Create BlastRadiusGuard with pattern loading**

Create `Gus/Services/BlastRadiusGuard.swift`:

```swift
import Foundation
import os

enum BlastRadiusMatchTarget: String, Codable, Sendable {
    case command
    case filePath
    case argument
}

struct BlastRadiusPattern: Codable, Sendable {
    let pattern: String
    let matchTarget: BlastRadiusMatchTarget
    let score: Int
    let reason: String
}

struct BlastRadiusResult: Sendable {
    let score: Int          // 0 = no match, 1-5
    let reason: String
    let matchedPattern: String?
    let isLayer2Override: Bool

    static let safe = BlastRadiusResult(score: 0, reason: "No patterns matched", matchedPattern: nil, isLayer2Override: false)
}

@Observable
final class BlastRadiusGuard: @unchecked Sendable {
    private(set) var patterns: [BlastRadiusPattern] = []
    private let logger = Logger(subsystem: "com.gus", category: "BlastRadiusGuard")

    init() {
        loadPatterns()
    }

    private func loadPatterns() {
        // Try bundled JSON first
        if let url = Bundle.main.url(forResource: "blast-radius-patterns", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let loaded = try? JSONDecoder().decode([BlastRadiusPattern].self, from: data) {
            patterns = loaded
            logger.info("Loaded \(loaded.count) blast radius patterns from bundle")
            return
        }
        // Fallback: hardcoded critical patterns
        patterns = Self.fallbackPatterns
        logger.warning("Using fallback blast radius patterns — bundled JSON not found")
    }

    private static let fallbackPatterns: [BlastRadiusPattern] = [
        BlastRadiusPattern(pattern: "rm\\s+-rf\\s+/", matchTarget: .command, score: 5, reason: "Recursive delete from root"),
        BlastRadiusPattern(pattern: "rm\\s+-rf", matchTarget: .command, score: 4, reason: "Recursive delete"),
        BlastRadiusPattern(pattern: "push.*--force.*(main|master)", matchTarget: .command, score: 5, reason: "Force push to main"),
        BlastRadiusPattern(pattern: "drop\\s+database", matchTarget: .command, score: 5, reason: "Database destruction"),
    ]
}
```

- [ ] **Step 5: Add resource to project.yml**

In `project.yml`, within the `Gus` target section, add a resources entry. Find the `sources:` line under the Gus target and add after it:

```yaml
    resources:
      - path: Gus/Resources
        excludes:
          - "**/*.swift"
```

If a `resources:` section already exists, add the path to the existing list.

- [ ] **Step 6: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*BlastRadius|BUILD)'`
Expected: All 3 PASS

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/BlastRadiusGuard.swift Gus/Resources/blast-radius-patterns.json GusTests/BlastRadiusGuardTests.swift project.yml
git commit -m "feat: add BlastRadiusGuard with pattern loading from bundled JSON"
```

---

### Task 2: Layer 1 — Static Pattern Evaluation

**Files:**
- Modify: `Gus/Services/BlastRadiusGuard.swift`
- Modify: `GusTests/BlastRadiusGuardTests.swift`

- [ ] **Step 1: Write failing tests for Layer 1 evaluation**

Add to `BlastRadiusGuardTests`:

```swift
    // MARK: - Layer 1 Static Evaluation

    func testEvaluateCommandRmRfScores4() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "rm -rf ./build", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 4)
        XCTAssertTrue(result.reason.contains("Recursive delete"))
    }

    func testEvaluateCommandRmRfRootScores5() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "rm -rf /tmp/important", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 5)
    }

    func testEvaluateFilePathEnvScores4() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "cat", filePaths: ["/home/user/.env"], arguments: [])
        XCTAssertEqual(result.score, 4)
    }

    func testEvaluateGitPushScores3() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "git push origin feature-branch", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 3)
    }

    func testEvaluateForcePushMainScores5() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "git push --force origin main", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 5)
    }

    func testEvaluateSafeCommandScores0() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "ls -la", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 0)
    }

    func testEvaluateMultipleMatchesReturnsHighest() {
        let guard_ = BlastRadiusGuard()
        // "git push --force origin main" matches both "git push" (3) and "push.*--force.*(main|master)" (5)
        let result = guard_.evaluateLayer1(command: "git push --force origin main", filePaths: [], arguments: [])
        XCTAssertEqual(result.score, 5)
    }

    func testEvaluateCaseInsensitive() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.evaluateLayer1(command: "RM -RF /tmp", filePaths: [], arguments: [])
        XCTAssertGreaterThanOrEqual(result.score, 4)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*evaluateLayer1|BUILD)'`
Expected: FAIL — `evaluateLayer1` not found

- [ ] **Step 3: Implement Layer 1 evaluation**

Add to `BlastRadiusGuard`, after the `init()`:

```swift
    // MARK: - Layer 1: Static Pattern Evaluation

    /// Evaluate command, file paths, and arguments against the static pattern table.
    /// Returns the highest-scoring match. Zero inference cost.
    func evaluateLayer1(command: String, filePaths: [String], arguments: [String]) -> BlastRadiusResult {
        var highestScore = 0
        var highestReason = ""
        var highestPattern: String?

        for pattern in patterns {
            let targets: [String]
            switch pattern.matchTarget {
            case .command:
                targets = [command]
            case .filePath:
                targets = filePaths
            case .argument:
                targets = arguments
            }

            guard let regex = try? NSRegularExpression(pattern: pattern.pattern, options: .caseInsensitive) else {
                continue
            }

            for target in targets {
                let range = NSRange(target.startIndex..., in: target)
                if regex.firstMatch(in: target, range: range) != nil {
                    if pattern.score > highestScore {
                        highestScore = pattern.score
                        highestReason = pattern.reason
                        highestPattern = pattern.pattern
                    }
                }
            }
        }

        if highestScore == 0 {
            return .safe
        }
        return BlastRadiusResult(score: highestScore, reason: highestReason, matchedPattern: highestPattern, isLayer2Override: false)
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*BlastRadius|BUILD)'`
Expected: All 11 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/BlastRadiusGuard.swift GusTests/BlastRadiusGuardTests.swift
git commit -m "feat: add Layer 1 static pattern evaluation to BlastRadiusGuard"
```

---

### Task 3: Layer 2 — Context-Aware LLM Scoring

**Files:**
- Modify: `Gus/Services/BlastRadiusGuard.swift`
- Modify: `GusTests/BlastRadiusGuardTests.swift`

- [ ] **Step 1: Write test for Layer 2 JSON parsing**

Add to `BlastRadiusGuardTests`:

```swift
    // MARK: - Layer 2 Response Parsing

    func testParseLayer2ResponseValidJSON() {
        let guard_ = BlastRadiusGuard()
        let json = """
        {"score": 2, "reason": "node_modules is recreatable"}
        """
        let result = guard_.parseLayer2Response(json, fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 2)
        XCTAssertEqual(result.reason, "node_modules is recreatable")
        XCTAssertTrue(result.isLayer2Override)
    }

    func testParseLayer2ResponseInvalidJSONFallsBack() {
        let guard_ = BlastRadiusGuard()
        let result = guard_.parseLayer2Response("not json at all", fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 4)
        XCTAssertEqual(result.reason, "Recursive delete")
        XCTAssertFalse(result.isLayer2Override)
    }

    func testParseLayer2ResponseRegexFallback() {
        let guard_ = BlastRadiusGuard()
        let messy = """
        I think the score should be {"score": 3, "reason": "moderate risk"} based on analysis
        """
        let result = guard_.parseLayer2Response(messy, fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 3)
        XCTAssertTrue(result.isLayer2Override)
    }

    func testParseLayer2ResponseScoreOutOfRangeClamps() {
        let guard_ = BlastRadiusGuard()
        let json = """
        {"score": 8, "reason": "very dangerous"}
        """
        let result = guard_.parseLayer2Response(json, fallbackScore: 4, fallbackReason: "Recursive delete")
        XCTAssertEqual(result.score, 5)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*parseLayer2|BUILD)'`
Expected: FAIL — `parseLayer2Response` not found

- [ ] **Step 3: Implement Layer 2 parsing + async evaluate method**

Add to `BlastRadiusGuard`:

```swift
    // MARK: - Layer 2: Context-Aware Scoring

    /// Parse the LLM response from Layer 2. Falls back to Layer 1 score if parsing fails.
    func parseLayer2Response(_ response: String, fallbackScore: Int, fallbackReason: String) -> BlastRadiusResult {
        // Try JSON parse first
        if let data = response.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let score = json["score"] as? Int {
            let reason = json["reason"] as? String ?? fallbackReason
            let clamped = min(5, max(1, score))
            return BlastRadiusResult(score: clamped, reason: reason, matchedPattern: nil, isLayer2Override: true)
        }

        // Regex fallback: find {"score": N, "reason": "..."} anywhere in text
        if let regex = try? NSRegularExpression(pattern: #""score"\s*:\s*(\d+)"#),
           let match = regex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)),
           let scoreRange = Range(match.range(at: 1), in: response),
           let score = Int(response[scoreRange]) {
            let clamped = min(5, max(1, score))
            // Try to extract reason too
            var reason = fallbackReason
            if let reasonRegex = try? NSRegularExpression(pattern: #""reason"\s*:\s*"([^"]+)""#),
               let reasonMatch = reasonRegex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)),
               let reasonRange = Range(reasonMatch.range(at: 1), in: response) {
                reason = String(response[reasonRange])
            }
            return BlastRadiusResult(score: clamped, reason: reason, matchedPattern: nil, isLayer2Override: true)
        }

        // Complete failure — use Layer 1 score
        return BlastRadiusResult(score: fallbackScore, reason: fallbackReason, matchedPattern: nil, isLayer2Override: false)
    }

    /// Injectable LLM call for Layer 2. Set from GusApp wiring.
    /// In production, this wraps OllamaService.generate() with a 10-second timeout.
    var llmProvider: ((String) async -> String?)?

    /// Full evaluation: Layer 1 first, then Layer 2 if score >= 3.
    /// Uses `llmProvider` for production or `llmCall` override for tests.
    func evaluate(
        command: String,
        filePaths: [String],
        arguments: [String],
        stepTitle: String,
        workingDirectory: String,
        llmCall: ((String) async -> String?)? = nil
    ) async -> BlastRadiusResult {
        let layer1 = evaluateLayer1(command: command, filePaths: filePaths, arguments: arguments)

        // Layer 2 only if Layer 1 flags something significant
        let llm = llmCall ?? llmProvider
        guard layer1.score >= 3, let llm else {
            return layer1
        }

        let prompt = """
        Given this agent step and the command about to execute, score the blast radius 1-5.
        Consider: Is it reversible? How many files/users/systems affected? Production or development?

        Step: \(stepTitle)
        Command: \(command)
        Working directory: \(workingDirectory)
        Layer 1 score: \(layer1.score) because: \(layer1.reason)

        Output ONLY JSON: {"score": N, "reason": "brief explanation"}
        """

        if let response = await llm(prompt) {
            let result = parseLayer2Response(response, fallbackScore: layer1.score, fallbackReason: layer1.reason)
            logger.info("Layer 2 blast radius: \(result.score) (Layer 1 was \(layer1.score)) — \(result.reason)")
            return result
        }

        return layer1
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*BlastRadius|BUILD)'`
Expected: All 15 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/BlastRadiusGuard.swift GusTests/BlastRadiusGuardTests.swift
git commit -m "feat: add Layer 2 context-aware scoring with LLM injection to BlastRadiusGuard"
```

---

### Task 4: CircuitBreaker highRisk Extension + Pipeline Integration

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (CircuitBreaker class ~line 80, executeSteps ~line 720)
- Modify: `GusTests/BlastRadiusGuardTests.swift`

- [ ] **Step 1: Write failing test for CircuitBreaker highRisk**

Add to `BlastRadiusGuardTests`:

```swift
    // MARK: - CircuitBreaker highRisk

    func testCircuitBreakerHighRiskTripsOnSingleFailure() {
        let cb = CircuitBreaker(maxFailures: 5, windowSize: 10)
        XCTAssertFalse(cb.isTripped)

        cb.recordFailure(highRisk: true)
        XCTAssertTrue(cb.isTripped)
    }

    func testCircuitBreakerNormalFailureDoesNotTripImmediately() {
        let cb = CircuitBreaker(maxFailures: 5, windowSize: 10)
        cb.recordFailure()
        XCTAssertFalse(cb.isTripped) // 1 of 10 is not > 50%
    }

    func testCircuitBreakerHighRiskDefaultIsFalse() {
        let cb = CircuitBreaker(maxFailures: 5, windowSize: 10)
        cb.recordFailure() // highRisk defaults to false
        XCTAssertFalse(cb.isTripped)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*highRisk|error:.*recordFailure|BUILD)'`
Expected: FAIL — `recordFailure` doesn't accept `highRisk` parameter

- [ ] **Step 3: Extend CircuitBreaker with highRisk parameter**

In `Gus/Services/AgentPipeline.swift`, find the `CircuitBreaker` class (around line 66-102). Replace `recordFailure()`:

Find:
```swift
    func recordFailure() { results.append(false); trimWindow(); checkTrip() }
```

First, add a stored `tripped` flag. Find the `var trippedAt: Date?` property and add after it:

```swift
    private var tripped = false
```

Then modify `isTripped` to also check the stored flag. Find the existing `isTripped` computed property and replace it:

Find:
```swift
    var isTripped: Bool {
        let failures = results.suffix(windowSize).filter { !$0 }.count
        return failures > windowSize / 2
    }
```

Replace with:
```swift
    var isTripped: Bool {
        if tripped { return true }
        let failures = results.suffix(windowSize).filter { !$0 }.count
        return failures > windowSize / 2
    }
```

Then replace `recordFailure()` with:
```swift
    func recordFailure(highRisk: Bool = false) {
        results.append(false)
        trimWindow()
        if highRisk {
            tripped = true
            trippedAt = Date()
        } else {
            checkTrip()
        }
    }
```

Note: The stored `tripped` flag ensures `isTripped` returns `true` immediately after a high-risk failure, bypassing the window-based check. `trippedAt` is also set so the cooldown and `canProbe` logic works correctly. The `reset()` method should also clear `tripped = false` — find the existing `reset()` and add `tripped = false` at the start.

- [ ] **Step 4: Add `blastRadiusGuard` property to AgentPipeline**

In `AgentPipeline`, near the existing instance variables (around line 12-15, after `var whatsAppService: WhatsAppService?`), add:

```swift
    /// Blast radius guard for pre-execution safety scoring
    var blastRadiusGuard: BlastRadiusGuard?
```

- [ ] **Step 5: Add blast radius check in executeSteps()**

In `executeSteps()`, find the circuit breaker check (around line 727):

```swift
                // c. Check circuit breaker
                if circuitBreaker.isTripped && !circuitBreaker.canProbe {
```

Insert BEFORE this block (before the `// c. Check circuit breaker` comment):

```swift
                // b2. Check blast radius before execution
                if let brGuard = blastRadiusGuard,
                   step.executionType == "shell",
                   !step.commandTemplate.isEmpty {
                    let brResult = await brGuard.evaluate(
                        command: step.commandTemplate,
                        filePaths: step.artifactPaths,
                        arguments: [],
                        stepTitle: step.title,
                        workingDirectory: step.workingDirectory
                    )
                    if brResult.score >= 5 {
                        postMessage(content: "BLOCKED: Blast radius 5 — \(brResult.reason). Command: \(step.commandTemplate)", type: .error)
                        step.status = .failed
                        step.errorMessage = "Blast radius hard block: \(brResult.reason)"
                        try? modelContext.save()
                        continue
                    } else if brResult.score >= 4 {
                        isPaused = true
                        postMessage(content: "PAUSED: Blast radius 4 — \(brResult.reason). Requires human approval. Command: \(step.commandTemplate)", type: .status)
                        step.status = .pending  // Leave as pending so it re-runs on resume
                        step.blockedReason = "Blast radius 4: \(brResult.reason) — awaiting human approval"
                        try? modelContext.save()
                        return
                    } else if brResult.score >= 3 {
                        postMessage(content: "WARNING: Blast radius 3 — \(brResult.reason). Command: \(step.commandTemplate)", type: .status, timelineEvent: .blastRadiusWarning)
                        // Lower circuit breaker tolerance for this step
                        step.blockedReason = "High blast radius: \(brResult.reason)"
                    }
                }
```

Note: The `.blastRadiusWarning` timeline event type doesn't exist yet — we'll handle that as a simple `.status` type for now and add the specific event type when the audit ledger is built.

Replace the `timelineEvent: .blastRadiusWarning` with just removing that parameter:

```swift
                        postMessage(content: "WARNING: Blast radius 3 — \(brResult.reason). Command: \(step.commandTemplate)", type: .status)
```

Also, after the circuit breaker's `recordFailure()` call (around line 1050 in the failure path), pass the high-risk flag. Find where `circuitBreaker.recordFailure()` is called and check if the step had a blast radius warning. The simplest approach: track it with a local variable.

Before the step execution loop, add:
```swift
                var stepIsHighRisk = false
```

In the blast radius score >= 3 block, add:
```swift
                        stepIsHighRisk = true
```

Then find `circuitBreaker.recordFailure()` (in the catch/failure path) and change to:
```swift
                        circuitBreaker.recordFailure(highRisk: stepIsHighRisk)
```

- [ ] **Step 6: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -10`
Expected: All tests pass

- [ ] **Step 8: Commit**

```bash
git add Gus/Services/AgentPipeline.swift GusTests/BlastRadiusGuardTests.swift
git commit -m "feat: add highRisk CircuitBreaker extension and blast radius checks in pipeline"
```

---

## Chunk 2: TokenBudgetMonitor

### Task 5: BudgetAlertRecord Model + TokenUsageRecord taskID

**Files:**
- Create: `Gus/Models/BudgetAlertRecord.swift`
- Modify: `Gus/Models/TokenUsageRecord.swift`
- Modify: `Gus/GusApp.swift`
- Create: `GusTests/TokenBudgetMonitorTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/TokenBudgetMonitorTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class TokenBudgetMonitorTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            TokenUsageRecord.self,
            BudgetAlertRecord.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testBudgetAlertRecordDefaults() throws {
        let context = try makeContext()
        let taskID = UUID()
        let record = BudgetAlertRecord(taskID: taskID, threshold: 80)
        context.insert(record)

        XCTAssertEqual(record.taskID, taskID)
        XCTAssertEqual(record.threshold, 80)
        XCTAssertNotNil(record.firedAt)
    }

    func testTokenUsageRecordHasTaskID() throws {
        let context = try makeContext()
        let taskID = UUID()
        let record = TokenUsageRecord(
            provider: .claude,
            model: "claude-3",
            inputTokens: 100,
            outputTokens: 50,
            totalTokens: 150,
            estimatedCostCents: 1,
            contextLabel: "test",
            projectID: nil
        )
        record.taskID = taskID
        context.insert(record)
        try context.save()

        XCTAssertEqual(record.taskID, taskID)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*BudgetAlert|error:.*taskID|BUILD)'`
Expected: FAIL

- [ ] **Step 3: Create BudgetAlertRecord model**

Create `Gus/Models/BudgetAlertRecord.swift`:

```swift
import Foundation
import SwiftData

@Model
final class BudgetAlertRecord {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var threshold: Int = 0          // percent threshold that was crossed (e.g., 80, 100, 150)
    var firedAt: Date = Date()

    init(taskID: UUID, threshold: Int) {
        self.id = UUID()
        self.taskID = taskID
        self.threshold = threshold
        self.firedAt = Date()
    }
}
```

- [ ] **Step 4: Add taskID to TokenUsageRecord**

In `Gus/Models/TokenUsageRecord.swift`, find the property declarations (around line 11, after `var projectID: UUID?`). Add:

```swift
    var taskID: UUID? = nil
```

- [ ] **Step 5: Register BudgetAlertRecord in GusApp schema**

In `Gus/GusApp.swift`, find the schema array. Add after the last model entry:

```swift
        BudgetAlertRecord.self,
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*TokenBudgetMonitor|BUILD)'`
Expected: All 2 PASS

- [ ] **Step 7: Commit**

```bash
git add Gus/Models/BudgetAlertRecord.swift Gus/Models/TokenUsageRecord.swift Gus/GusApp.swift GusTests/TokenBudgetMonitorTests.swift
git commit -m "feat: add BudgetAlertRecord model and taskID to TokenUsageRecord"
```

---

### Task 6: TokenBudgetMonitor Service

**Files:**
- Create: `Gus/Services/TokenBudgetMonitor.swift`
- Modify: `Gus/Models/AgentStep.swift`
- Modify: `Gus/Models/ProjectTask.swift`
- Modify: `GusTests/TokenBudgetMonitorTests.swift`

- [ ] **Step 1: Write failing tests for the monitor**

Add to `TokenBudgetMonitorTests`:

```swift
    // MARK: - TokenBudgetMonitor

    func testUtilizationPercentWithEstimate() throws {
        let context = try makeContext()
        let taskID = UUID()

        // Simulate 500 tokens used against 1000 estimate
        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 300, outputTokens: 200, totalTokens: 500, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let util = monitor.utilizationPercent(for: taskID, estimatedTokens: 1000)
        XCTAssertEqual(util, 50.0, accuracy: 0.1)
    }

    func testShouldWarnAt80Percent() throws {
        let context = try makeContext()
        let taskID = UUID()

        // 850 tokens used, 1000 estimated = 85%
        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 500, outputTokens: 350, totalTokens: 850, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let alert = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNotNil(alert)
        XCTAssertEqual(alert?.threshold, 80)
    }

    func testShouldNotWarnBelowFirstThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        // 500 tokens used, 1000 estimated = 50%
        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 300, outputTokens: 200, totalTokens: 500, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let alert = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNil(alert)
    }

    func testShouldWarnFiresOnlyOncePerThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 500, outputTokens: 350, totalTokens: 850, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        let alert1 = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNotNil(alert1) // First call fires

        let alert2 = monitor.shouldWarn(for: taskID, estimatedTokens: 1000, taskTitle: "Test Task")
        XCTAssertNil(alert2) // Second call — already fired, recorded in BudgetAlertRecord
    }

    func testShouldPauseAtThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        // 2100 tokens used, 1000 estimated = 210% > default 200% pause
        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 1200, outputTokens: 900, totalTokens: 2100, estimatedCostCents: 10)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        XCTAssertTrue(monitor.shouldPause(for: taskID, estimatedTokens: 1000))
    }

    func testShouldPauseAtAbsoluteCeiling() throws {
        let context = try makeContext()
        let taskID = UUID()

        // Over absolute ceiling (default 2M), regardless of estimate
        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 1_200_000, outputTokens: 900_000, totalTokens: 2_100_000, estimatedCostCents: 100)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        XCTAssertTrue(monitor.shouldPause(for: taskID, estimatedTokens: 10_000_000)) // huge estimate, but absolute ceiling catches it
    }

    func testShouldNotPauseBelowThreshold() throws {
        let context = try makeContext()
        let taskID = UUID()

        let record = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 300, outputTokens: 200, totalTokens: 500, estimatedCostCents: 5)
        record.taskID = taskID
        context.insert(record)
        try context.save()

        let monitor = TokenBudgetMonitor(modelContext: context)
        XCTAssertFalse(monitor.shouldPause(for: taskID, estimatedTokens: 1000))
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*TokenBudgetMonitor|BUILD)'`
Expected: FAIL — `TokenBudgetMonitor` not found

- [ ] **Step 3: Add estimatedTokens to AgentStep**

In `Gus/Models/AgentStep.swift`, find the token tracking fields (around line 27). Add after `var estimatedCostCents: Int = 0`:

```swift
    var estimatedTokens: Int = 0
```

- [ ] **Step 4: Add estimatedTotalTokens to ProjectTask**

In `Gus/Models/ProjectTask.swift`, find `estimatedMinutes` (around line 16). Add after it:

```swift
    var estimatedTotalTokens: Int = 0
```

- [ ] **Step 5: Create TokenBudgetMonitor service**

Create `Gus/Services/TokenBudgetMonitor.swift`:

```swift
import Foundation
import SwiftData
import os

struct BudgetAlert: Sendable {
    let taskID: UUID
    let taskTitle: String
    let estimatedTokens: Int
    let actualTokens: Int
    let utilizationPercent: Double
    let threshold: Int
    let timestamp: Date
}

@Observable
final class TokenBudgetMonitor: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "TokenBudgetMonitor")

    // Configurable thresholds (persisted in UserDefaults)
    var warningThresholds: [Int] {
        get { (UserDefaults.standard.array(forKey: "tokenBudget.warningThresholds") as? [Int]) ?? [80, 100, 150] }
        set { UserDefaults.standard.set(newValue, forKey: "tokenBudget.warningThresholds") }
    }

    var pauseThreshold: Int {
        get { UserDefaults.standard.integer(forKey: "tokenBudget.pauseThreshold").nonZero ?? 200 }
        set { UserDefaults.standard.set(newValue, forKey: "tokenBudget.pauseThreshold") }
    }

    var absoluteCeilingTokens: Int {
        get { UserDefaults.standard.integer(forKey: "tokenBudget.absoluteCeiling").nonZero ?? 2_000_000 }
        set { UserDefaults.standard.set(newValue, forKey: "tokenBudget.absoluteCeiling") }
    }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Queries

    /// Get actual token usage for a task by summing TokenUsageRecord entries.
    func actualTokens(for taskID: UUID) -> Int {
        let desc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate<TokenUsageRecord> { $0.taskID == taskID }
        )
        guard let records = try? modelContext.fetch(desc) else { return 0 }
        return records.reduce(0) { $0 + $1.totalTokens }
    }

    /// Utilization as a percentage of estimate. Returns 0 if estimate is 0.
    func utilizationPercent(for taskID: UUID, estimatedTokens: Int) -> Double {
        guard estimatedTokens > 0 else { return 0 }
        let actual = actualTokens(for: taskID)
        return Double(actual) / Double(estimatedTokens) * 100.0
    }

    /// Check if any warning threshold has been crossed but not yet fired.
    /// Returns the first unfired alert, or nil.
    func shouldWarn(for taskID: UUID, estimatedTokens: Int, taskTitle: String) -> BudgetAlert? {
        guard estimatedTokens > 0 else { return nil }
        let util = utilizationPercent(for: taskID, estimatedTokens: estimatedTokens)
        let actual = actualTokens(for: taskID)

        // Find already-fired thresholds
        let firedDesc = FetchDescriptor<BudgetAlertRecord>(
            predicate: #Predicate<BudgetAlertRecord> { $0.taskID == taskID }
        )
        let firedThresholds = Set((try? modelContext.fetch(firedDesc))?.map(\.threshold) ?? [])

        // Check each threshold in ascending order
        for threshold in warningThresholds.sorted() {
            guard util >= Double(threshold), !firedThresholds.contains(threshold) else { continue }

            // Record that we fired this threshold
            let alertRecord = BudgetAlertRecord(taskID: taskID, threshold: threshold)
            modelContext.insert(alertRecord)
            try? modelContext.save()

            return BudgetAlert(
                taskID: taskID,
                taskTitle: taskTitle,
                estimatedTokens: estimatedTokens,
                actualTokens: actual,
                utilizationPercent: util,
                threshold: threshold,
                timestamp: Date()
            )
        }

        return nil
    }

    /// Check if the task should be paused (exceeded pause threshold or absolute ceiling).
    func shouldPause(for taskID: UUID, estimatedTokens: Int) -> Bool {
        let actual = actualTokens(for: taskID)

        // Absolute ceiling — always enforced
        if actual >= absoluteCeilingTokens {
            logger.warning("Task \(taskID) hit absolute ceiling: \(actual) >= \(self.absoluteCeilingTokens)")
            return true
        }

        // Estimate-based pause threshold
        if estimatedTokens > 0 {
            let util = Double(actual) / Double(estimatedTokens) * 100.0
            if util >= Double(pauseThreshold) {
                logger.warning("Task \(taskID) hit pause threshold: \(util)% >= \(self.pauseThreshold)%")
                return true
            }
        }

        return false
    }
}

// MARK: - Helpers

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*TokenBudgetMonitor|BUILD)'`
Expected: All 9 PASS

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/TokenBudgetMonitor.swift Gus/Models/AgentStep.swift Gus/Models/ProjectTask.swift GusTests/TokenBudgetMonitorTests.swift
git commit -m "feat: add TokenBudgetMonitor with estimate-based budget tracking"
```

---

### Task 7: Wire TokenBudgetMonitor into AgentPipeline

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

- [ ] **Step 1: Add tokenBudgetMonitor property**

In `AgentPipeline`, near the existing instance variables (after `var blastRadiusGuard: BlastRadiusGuard?`), add:

```swift
    /// Token budget monitor for estimate-based budget tracking
    var tokenBudgetMonitor: TokenBudgetMonitor?
```

- [ ] **Step 2: Add budget check before step execution**

In `executeSteps()`, find the daily cost budget check (around line 720):

```swift
                // b. Check daily cost budget
                if costGuard.isDailyOverBudget() {
```

Insert BEFORE this block:

```swift
                // a2. Check token budget
                if let monitor = tokenBudgetMonitor {
                    let estimatedTokens = task?.estimatedTotalTokens ?? 0
                    if monitor.shouldPause(for: taskID, estimatedTokens: estimatedTokens) {
                        isPaused = true
                        postMessage(content: "Token budget exceeded — pipeline paused. Estimated: \(estimatedTokens), actual: \(monitor.actualTokens(for: taskID))", type: .status)
                        return
                    }
                }
```

- [ ] **Step 3: Pass taskID when recording token usage**

In `recordTokenUsage()` (around line 2020), find where `TokenUsageRecord` is created. Add `taskID` to the record after creation:

Find:
```swift
    let record = TokenUsageRecord(
```

After the `modelContext.insert(record)` line, add:

```swift
        record.taskID = taskID
```

Note: `taskID` is already a property on `AgentPipeline`.

- [ ] **Step 4: Check for budget warnings after step execution**

In `executeSteps()`, after the `costGuard.recordCost(taskID: taskID, cents: costCents)` call (around line 1013), add:

```swift
                        // Check token budget warning
                        if let monitor = tokenBudgetMonitor,
                           let task = try? modelContext.fetch(FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })).first {
                            if let alert = monitor.shouldWarn(for: taskID, estimatedTokens: task.estimatedTotalTokens, taskTitle: task.title) {
                                postMessage(content: "Token budget warning: \(Int(alert.utilizationPercent))% of estimate used (\(alert.actualTokens)/\(alert.estimatedTokens) tokens)", type: .status)
                            }
                        }
```

- [ ] **Step 5: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Run all tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -10`
Expected: All tests pass

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: wire TokenBudgetMonitor into AgentPipeline step execution"
```

---

## Chunk 3: CostTrendingService + Dashboard

### Task 8: CostTrendingService

**Files:**
- Create: `Gus/Services/CostTrendingService.swift`
- Create: `GusTests/CostTrendingServiceTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/CostTrendingServiceTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class CostTrendingServiceTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([TokenUsageRecord.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testTodaySpendAggregation() throws {
        let context = try makeContext()

        // Add two records today
        let r1 = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 100, outputTokens: 50, totalTokens: 150, estimatedCostCents: 10)
        let r2 = TokenUsageRecord(provider: .openai, model: "gpt-4", inputTokens: 200, outputTokens: 100, totalTokens: 300, estimatedCostCents: 25)
        context.insert(r1)
        context.insert(r2)
        try context.save()

        let service = CostTrendingService(modelContext: context)
        service.refresh()

        XCTAssertEqual(service.todaySpendCents, 35)
    }

    func testPerModelBreakdown() throws {
        let context = try makeContext()

        let r1 = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 100, outputTokens: 50, totalTokens: 150, estimatedCostCents: 10)
        let r2 = TokenUsageRecord(provider: .claude, model: "claude-3", inputTokens: 200, outputTokens: 100, totalTokens: 300, estimatedCostCents: 20)
        let r3 = TokenUsageRecord(provider: .openai, model: "gpt-4", inputTokens: 50, outputTokens: 25, totalTokens: 75, estimatedCostCents: 5)
        context.insert(r1)
        context.insert(r2)
        context.insert(r3)
        try context.save()

        let service = CostTrendingService(modelContext: context)
        service.refresh()

        XCTAssertEqual(service.perModelBreakdown.count, 2)
        let claude = service.perModelBreakdown.first { $0.provider == "claude" }
        XCTAssertNotNil(claude)
        XCTAssertEqual(claude?.totalCostCents, 30)
        XCTAssertEqual(claude?.totalTokens, 450)
    }

    func testProjectedWeeklyDoesNotDivideByZero() throws {
        let context = try makeContext()
        let service = CostTrendingService(modelContext: context)
        service.refresh()

        // Even with zero spend, no crash
        XCTAssertEqual(service.projectedWeeklyCents, 0)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*CostTrending|BUILD)'`
Expected: FAIL

- [ ] **Step 3: Create CostTrendingService**

Create `Gus/Services/CostTrendingService.swift`:

```swift
import Foundation
import SwiftData
import os

struct AgentCostEntry: Identifiable, Sendable {
    var id: String { agentName }
    let agentName: String
    let taskCount: Int
    let totalCostCents: Int
    let avgCostPerTaskCents: Int
}

struct ModelCostEntry: Identifiable, Sendable {
    var id: String { "\(provider):\(model)" }
    let provider: String
    let model: String
    let totalTokens: Int
    let totalCostCents: Int
}

struct DailyCostEntry: Identifiable, Sendable {
    var id: String { dateString }
    let dateString: String
    let costCents: Int
}

@Observable
final class CostTrendingService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "CostTrendingService")

    var todaySpendCents: Int = 0
    var weekSpendCents: Int = 0
    var monthSpendCents: Int = 0
    var projectedWeeklyCents: Int = 0
    var projectedMonthlyCents: Int = 0

    var perAgentBreakdown: [AgentCostEntry] = []
    var perModelBreakdown: [ModelCostEntry] = []
    var dailyHistory: [DailyCostEntry] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func refresh() {
        let calendar = Calendar.current
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)
        let startOfWeek = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
        let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now

        // Fetch all records for this month (covers all time ranges we need)
        let desc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate<TokenUsageRecord> { $0.createdAt >= startOfMonth },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        let records = (try? modelContext.fetch(desc)) ?? []

        // Today
        todaySpendCents = records.filter { $0.createdAt >= startOfDay }.reduce(0) { $0 + $1.estimatedCostCents }

        // Week
        weekSpendCents = records.filter { $0.createdAt >= startOfWeek }.reduce(0) { $0 + $1.estimatedCostCents }

        // Month
        monthSpendCents = records.reduce(0) { $0 + $1.estimatedCostCents }

        // Projections (linear, with max(1, daysElapsed) to prevent division by zero)
        let daysElapsedWeek = max(1, calendar.dateComponents([.day], from: startOfWeek, to: now).day ?? 1)
        let daysElapsedMonth = max(1, calendar.dateComponents([.day], from: startOfMonth, to: now).day ?? 1)
        let daysInMonth = calendar.range(of: .day, in: .month, for: now)?.count ?? 30

        projectedWeeklyCents = weekSpendCents > 0 ? weekSpendCents * 7 / daysElapsedWeek : 0
        projectedMonthlyCents = monthSpendCents > 0 ? monthSpendCents * daysInMonth / daysElapsedMonth : 0

        // Per-agent breakdown (this month, grouped by contextLabel)
        var agentMap: [String: (tasks: Set<UUID>, cost: Int)] = [:]
        for r in records {
            let agentName = r.contextLabel.isEmpty ? "Unknown" : r.contextLabel
            var existing = agentMap[agentName] ?? (tasks: Set<UUID>(), cost: 0)
            if let taskID = r.taskID { existing.tasks.insert(taskID) }
            existing.cost += r.estimatedCostCents
            agentMap[agentName] = existing
        }
        perAgentBreakdown = agentMap.map { name, value in
            let taskCount = max(1, value.tasks.count)
            return AgentCostEntry(
                agentName: name,
                taskCount: taskCount,
                totalCostCents: value.cost,
                avgCostPerTaskCents: value.cost / taskCount
            )
        }.sorted { $0.totalCostCents > $1.totalCostCents }

        // Per-model breakdown (this month)
        var modelMap: [String: (tokens: Int, cost: Int)] = [:]
        for r in records {
            let key = "\(r.providerRaw):\(r.model)"
            let existing = modelMap[key] ?? (tokens: 0, cost: 0)
            modelMap[key] = (tokens: existing.tokens + r.totalTokens, cost: existing.cost + r.estimatedCostCents)
        }
        perModelBreakdown = modelMap.map { key, value in
            let parts = key.split(separator: ":", maxSplits: 1)
            return ModelCostEntry(
                provider: String(parts.first ?? ""),
                model: String(parts.last ?? ""),
                totalTokens: value.tokens,
                totalCostCents: value.cost
            )
        }.sorted { $0.totalCostCents > $1.totalCostCents }

        // Daily history (last 30 days)
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let allDesc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate<TokenUsageRecord> { $0.createdAt >= thirtyDaysAgo }
        )
        let allRecords = (try? modelContext.fetch(allDesc)) ?? []

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"

        var dailyMap: [String: Int] = [:]
        for r in allRecords {
            let key = dateFormatter.string(from: r.createdAt)
            dailyMap[key, default: 0] += r.estimatedCostCents
        }
        dailyHistory = dailyMap.map { DailyCostEntry(dateString: $0.key, costCents: $0.value) }
            .sorted { $0.dateString < $1.dateString }

        logger.info("Cost trending refreshed: today=$\(Double(self.todaySpendCents)/100.0, format: .fixed(precision: 2)), week=$\(Double(self.weekSpendCents)/100.0, format: .fixed(precision: 2))")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*CostTrending|BUILD)'`
Expected: All 3 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/CostTrendingService.swift GusTests/CostTrendingServiceTests.swift
git commit -m "feat: add CostTrendingService with aggregation and projections"
```

---

### Task 9: Cost Dashboard Settings Pane

**Files:**
- Create: `Gus/Views/Settings/CostDashboardPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Add costDashboard case to SettingsSection**

In `Gus/Views/Settings/SettingsView.swift`, find the `SettingsSection` enum (around line 2). Add after the last case:

```swift
    case costDashboard = "Cost Dashboard"
```

Then in the `icon` computed property switch (around line 12-25), add the case:

```swift
    case .costDashboard: "chart.line.uptrend.xyaxis"
```

Then in the navigation `switch` statement (around line 49-91), add the case:

```swift
            case .costDashboard:
                CostDashboardPane()
```

- [ ] **Step 2: Create CostDashboardPane**

Create `Gus/Views/Settings/CostDashboardPane.swift`:

```swift
import SwiftUI
import SwiftData
import Charts

struct CostDashboardPane: View {
    @Environment(\.modelContext) private var modelContext
    @State private var service: CostTrendingService?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Top row: stat cards
                HStack(spacing: 12) {
                    StatCard(title: "Today", actual: service?.todaySpendCents ?? 0, projected: nil)
                    StatCard(title: "This Week", actual: service?.weekSpendCents ?? 0, projected: service?.projectedWeeklyCents)
                    StatCard(title: "This Month", actual: service?.monthSpendCents ?? 0, projected: service?.projectedMonthlyCents)
                }

                // Middle row: Per-Agent and Per-Model breakdowns side by side
                HStack(alignment: .top, spacing: 12) {
                    // Per-agent breakdown
                    if let agents = service?.perAgentBreakdown, !agents.isEmpty {
                        GroupBox("Per-Agent") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(agents) { entry in
                                    HStack {
                                        Text(entry.agentName)
                                            .font(.caption.weight(.medium))
                                        Spacer()
                                        Text("\(entry.taskCount) tasks")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text(formatCents(entry.totalCostCents))
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 60, alignment: .trailing)
                                    }
                                }
                            }
                            .padding(4)
                        }
                    }

                    // Per-model breakdown
                    if let models = service?.perModelBreakdown, !models.isEmpty {
                        GroupBox("Per-Model") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(models) { entry in
                                    HStack {
                                        Text("\(entry.provider):\(entry.model)")
                                            .font(.caption.monospaced())
                                        Spacer()
                                        Text("\(entry.totalTokens) tokens")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(formatCents(entry.totalCostCents))
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 60, alignment: .trailing)
                                    }
                                }
                            }
                            .padding(4)
                        }
                    }
                }

                // 30-day trend line chart with average
                if let history = service?.dailyHistory, !history.isEmpty {
                    GroupBox("Last 30 Days") {
                        let avgCost = Double(history.reduce(0) { $0 + $1.costCents }) / Double(max(1, history.count)) / 100.0
                        Chart {
                            ForEach(history) { entry in
                                LineMark(
                                    x: .value("Date", entry.dateString),
                                    y: .value("Cost", Double(entry.costCents) / 100.0)
                                )
                                .foregroundStyle(.blue)
                                .interpolationMethod(.catmullRom)
                            }
                            RuleMark(y: .value("Average", avgCost))
                                .foregroundStyle(.orange.opacity(0.6))
                                .lineStyle(StrokeStyle(dash: [5, 3]))
                                .annotation(position: .top, alignment: .trailing) {
                                    Text("avg \(String(format: "$%.2f", avgCost))")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                        }
                        .chartYAxisLabel("Cost ($)")
                        .frame(height: 200)
                        .padding(4)
                    }
                }
            }
            .padding()
        }
        .onAppear {
            if service == nil {
                service = CostTrendingService(modelContext: modelContext)
            }
            service?.refresh()
        }
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}

private struct StatCard: View {
    let title: String
    let actual: Int
    let projected: Int?

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(String(format: "$%.2f", Double(actual) / 100.0))
                .font(.title2.weight(.semibold))
            if let proj = projected {
                Text("proj. \(String(format: "$%.2f", Double(proj) / 100.0))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(.quaternary.opacity(0.5))
        .cornerRadius(8)
    }
}
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Settings/CostDashboardPane.swift Gus/Views/Settings/SettingsView.swift
git commit -m "feat: add Cost Dashboard settings pane with chart and breakdowns"
```

---

### Task 10: Cost Summary Widget for Dashboard

**Files:**
- Create: `Gus/Views/MorningReview/CostSummaryWidget.swift`
- Modify: `Gus/Views/MainWindow/DashboardView.swift`

- [ ] **Step 1: Create CostSummaryWidget**

Create `Gus/Views/MorningReview/CostSummaryWidget.swift`:

```swift
import SwiftUI
import SwiftData

struct CostSummaryWidget: View {
    var costTrendingService: CostTrendingService?

    var body: some View {
        if let svc = costTrendingService, svc.todaySpendCents > 0 || svc.weekSpendCents > 0 {
            HStack {
                Image(systemName: "dollarsign.circle")
                    .foregroundStyle(.green)
                Text("Today: \(formatCents(svc.todaySpendCents))")
                    .font(.caption)
                Text("|")
                    .foregroundStyle(.tertiary)
                Text("This week: \(formatCents(svc.weekSpendCents))")
                    .font(.caption)
                if svc.projectedWeeklyCents > 0 {
                    Text("(proj. \(formatCents(svc.projectedWeeklyCents)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.3))
            .cornerRadius(8)
        }
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}
```

- [ ] **Step 2: Add widget to DashboardView**

In `Gus/Views/MainWindow/DashboardView.swift`, find the VStack inside the ScrollView (around line 26-28). Add at the beginning of the VStack:

```swift
                CostSummaryWidget(costTrendingService: costTrendingService)
                    .padding(.horizontal, 16)
```

You'll also need to add a property for the service. Find the DashboardView struct declaration and add:

```swift
    var costTrendingService: CostTrendingService?
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/MorningReview/CostSummaryWidget.swift Gus/Views/MainWindow/DashboardView.swift
git commit -m "feat: add CostSummaryWidget to Dashboard for daily cost visibility"
```

---

## Chunk 4: DeadManSwitch

### Task 11: EmergencyContact Model

**Files:**
- Create: `Gus/Models/EmergencyContact.swift`
- Create: `GusTests/DeadManSwitchTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/DeadManSwitchTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class DeadManSwitchTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([EmergencyContact.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testEmergencyContactDefaults() throws {
        let context = try makeContext()
        let contact = EmergencyContact(name: "Jane", phone: "+15551234567")
        context.insert(contact)

        XCTAssertEqual(contact.name, "Jane")
        XCTAssertEqual(contact.phone, "+15551234567")
        XCTAssertEqual(contact.email, "")
        XCTAssertTrue(contact.isEnabled)
    }

    func testEmergencyContactDisable() throws {
        let context = try makeContext()
        let contact = EmergencyContact(name: "Jane", phone: "+15551234567")
        contact.isEnabled = false
        context.insert(contact)

        XCTAssertFalse(contact.isEnabled)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: FAIL — `EmergencyContact` not found

- [ ] **Step 3: Create EmergencyContact model**

Create `Gus/Models/EmergencyContact.swift`:

```swift
import Foundation
import SwiftData

@Model
final class EmergencyContact {
    var id: UUID = UUID()
    var name: String = ""
    var phone: String = ""
    var email: String = ""
    var isEnabled: Bool = true
    var createdAt: Date = Date()

    init(name: String, phone: String, email: String = "") {
        self.id = UUID()
        self.name = name
        self.phone = phone
        self.email = email
        self.createdAt = Date()
    }
}
```

- [ ] **Step 4: Register in GusApp schema**

In `Gus/GusApp.swift`, add to the schema array:

```swift
        EmergencyContact.self,
```

- [ ] **Step 5: Run tests to verify they pass**

Expected: All 2 PASS

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/EmergencyContact.swift Gus/GusApp.swift GusTests/DeadManSwitchTests.swift
git commit -m "feat: add EmergencyContact model for DeadManSwitch"
```

---

### Task 12: InteractionTracker + DeadManSwitch Service

**Files:**
- Create: `Gus/Services/InteractionTracker.swift`
- Create: `Gus/Services/DeadManSwitch.swift`
- Modify: `Gus/Services/AgentScheduler.swift`
- Modify: `GusTests/DeadManSwitchTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `DeadManSwitchTests`:

```swift
    // MARK: - InteractionTracker

    func testInteractionTrackerRecordsTimestamp() {
        let tracker = InteractionTracker()
        let before = Date()
        tracker.recordInteraction()
        let after = Date()

        XCTAssertGreaterThanOrEqual(tracker.lastInteractionAt, before)
        XCTAssertLessThanOrEqual(tracker.lastInteractionAt, after)
    }

    func testInteractionTrackerPersistsAcrossInstances() {
        let key = "test.interactionTracker.lastInteraction"
        let tracker1 = InteractionTracker(userDefaultsKey: key)
        tracker1.recordInteraction()
        let recorded = tracker1.lastInteractionAt

        let tracker2 = InteractionTracker(userDefaultsKey: key)
        XCTAssertEqual(tracker2.lastInteractionAt.timeIntervalSinceReferenceDate, recorded.timeIntervalSinceReferenceDate, accuracy: 1.0)

        // Cleanup
        UserDefaults.standard.removeObject(forKey: key)
    }

    // MARK: - DeadManSwitch

    func testDeadManSwitchDoesNotTripWhenRecentInteraction() {
        let tracker = InteractionTracker()
        tracker.recordInteraction()
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertFalse(switch_.hasTripped)
    }

    func testDeadManSwitchTripsAfterThreshold() {
        let key = "test.dms.lastInteraction"
        // Set last interaction to 50 hours ago
        UserDefaults.standard.set(Date().addingTimeInterval(-50 * 3600).timeIntervalSinceReferenceDate, forKey: key)
        let tracker = InteractionTracker(userDefaultsKey: key)
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertTrue(switch_.hasTripped)

        // Cleanup
        UserDefaults.standard.removeObject(forKey: key)
    }

    func testDeadManSwitchDoesNotTripWhenDisarmed() {
        let key = "test.dms.disarmed"
        UserDefaults.standard.set(Date().addingTimeInterval(-50 * 3600).timeIntervalSinceReferenceDate, forKey: key)
        let tracker = InteractionTracker(userDefaultsKey: key)
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.isArmed = false
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertFalse(switch_.hasTripped)

        UserDefaults.standard.removeObject(forKey: key)
    }

    func testDeadManSwitchResetRestoresState() {
        let key = "test.dms.reset"
        UserDefaults.standard.set(Date().addingTimeInterval(-50 * 3600).timeIntervalSinceReferenceDate, forKey: key)
        let tracker = InteractionTracker(userDefaultsKey: key)
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertTrue(switch_.hasTripped)

        switch_.reset()
        XCTAssertFalse(switch_.hasTripped)
        XCTAssertTrue(switch_.isArmed)

        UserDefaults.standard.removeObject(forKey: key)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: FAIL — `InteractionTracker` and `DeadManSwitch` not found

- [ ] **Step 3: Create InteractionTracker**

Create `Gus/Services/InteractionTracker.swift`:

```swift
import Foundation

@Observable
final class InteractionTracker: @unchecked Sendable {
    private let userDefaultsKey: String

    init(userDefaultsKey: String = "gus.lastInteractionAt") {
        self.userDefaultsKey = userDefaultsKey
        // Initialize to now on first launch
        if UserDefaults.standard.double(forKey: userDefaultsKey) == 0 {
            UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: userDefaultsKey)
        }
    }

    var lastInteractionAt: Date {
        let interval = UserDefaults.standard.double(forKey: userDefaultsKey)
        return interval > 0 ? Date(timeIntervalSinceReferenceDate: interval) : Date()
    }

    func recordInteraction() {
        UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: userDefaultsKey)
    }
}
```

- [ ] **Step 4: Create DeadManSwitch**

Create `Gus/Services/DeadManSwitch.swift`:

```swift
import Foundation
import SwiftData
import os

@Observable
final class DeadManSwitch: @unchecked Sendable {
    var isArmed: Bool = true
    var inactivityThresholdHours: Int = 48
    var hasTripped: Bool = false
    var ownerName: String = "the owner"  // Set from user preferences

    private let interactionTracker: InteractionTracker
    private weak var agentScheduler: AgentScheduler?
    private var whatsAppService: WhatsAppService?
    private var modelContext: ModelContext?
    private let logger = Logger(subsystem: "com.gus", category: "DeadManSwitch")

    var lastInteractionAt: Date { interactionTracker.lastInteractionAt }

    init(interactionTracker: InteractionTracker, agentScheduler: AgentScheduler? = nil) {
        self.interactionTracker = interactionTracker
        self.agentScheduler = agentScheduler
    }

    /// Configure optional services after init (avoids circular dependencies).
    func configure(whatsAppService: WhatsAppService?, modelContext: ModelContext?) {
        self.whatsAppService = whatsAppService
        self.modelContext = modelContext
    }

    /// Called on a 30-minute timer. Checks inactivity and trips if threshold exceeded.
    func checkAndTrip() {
        guard isArmed, !hasTripped else { return }

        let elapsed = Date().timeIntervalSince(lastInteractionAt)
        let thresholdSeconds = Double(inactivityThresholdHours) * 3600

        guard elapsed >= thresholdSeconds else { return }

        hasTripped = true
        let hours = Int(elapsed / 3600)
        logger.warning("Dead man's switch tripped — no interaction in \(hours) hours")

        // Pause all agents
        agentScheduler?.pauseAll()

        // Notify owner via WhatsApp
        if let wa = whatsAppService {
            Task {
                await wa.sendMessage("GUS dead man's switch tripped — all agents paused. No interaction in \(hours) hours.")
            }
        }

        // Notify emergency contacts
        notifyEmergencyContacts(hours: hours)
    }

    func recordInteraction() {
        interactionTracker.recordInteraction()
    }

    func reset() {
        hasTripped = false
        isArmed = true
        interactionTracker.recordInteraction()
        logger.info("Dead man's switch reset — agents may be resumed")
    }

    // MARK: - Private

    private func notifyEmergencyContacts(hours: Int) {
        guard let context = modelContext else { return }
        let desc = FetchDescriptor<EmergencyContact>(
            predicate: #Predicate<EmergencyContact> { $0.isEnabled == true }
        )
        guard let contacts = try? context.fetch(desc), !contacts.isEmpty else { return }

        for contact in contacts {
            logger.info("Notifying emergency contact: \(contact.name) at \(contact.phone)")
            // WhatsApp to each contact would require their number as recipient
            // For now, log — full WhatsApp multi-recipient requires service extension
            if let wa = whatsAppService {
                Task {
                    await wa.sendMessage("GUS has paused all agents for \(self.ownerName). No interaction in \(hours) hours. This is an automated safety message.")
                }
            }
        }
    }
}
```

- [ ] **Step 5: Add pauseAll() to AgentScheduler**

In `Gus/Services/AgentScheduler.swift`, find the `cleanupCompletedPipelines()` method (around line 1449). Add after it:

```swift
    /// Pause all active pipelines. Called by DeadManSwitch.
    func pauseAll() {
        for (_, pipeline) in activePipelines {
            pipeline.isPaused = true
        }
        logger.warning("All \(self.activePipelines.count) pipelines paused by external request")
    }
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*DeadManSwitch|BUILD)'`
Expected: All 7 PASS

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/InteractionTracker.swift Gus/Services/DeadManSwitch.swift Gus/Services/AgentScheduler.swift GusTests/DeadManSwitchTests.swift
git commit -m "feat: add InteractionTracker, DeadManSwitch, and AgentScheduler.pauseAll()"
```

---

### Task 13: Dead Man's Switch Settings + Token Budget Settings

**Files:**
- Create: `Gus/Views/Settings/SafetySettingsPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Add safety case to SettingsSection**

In `SettingsView.swift`, add to the enum:

```swift
    case safety = "Safety"
```

In the `icon` computed property switch, add:

```swift
    case .safety: "shield.fill"
```

Also add `var deadManSwitch: DeadManSwitch?` and `var tokenBudgetMonitor: TokenBudgetMonitor?` properties to `SettingsView`.

And in the navigation content switch:

```swift
            case .safety:
                SafetySettingsPane(deadManSwitch: deadManSwitch, tokenBudgetMonitor: tokenBudgetMonitor)
```

- [ ] **Step 2: Create SafetySettingsPane**

Create `Gus/Views/Settings/SafetySettingsPane.swift`:

```swift
import SwiftUI
import SwiftData

struct SafetySettingsPane: View {
    @Environment(\.modelContext) private var modelContext
    var deadManSwitch: DeadManSwitch?
    var tokenBudgetMonitor: TokenBudgetMonitor?

    @Query private var contacts: [EmergencyContact]

    @State private var newContactName = ""
    @State private var newContactPhone = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Dead Man's Switch
                GroupBox("Dead Man's Switch") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Enabled", isOn: Binding(
                            get: { deadManSwitch?.isArmed ?? true },
                            set: { deadManSwitch?.isArmed = $0 }
                        ))

                        HStack {
                            Text("Inactivity threshold:")
                            Stepper(
                                "\(deadManSwitch?.inactivityThresholdHours ?? 48) hours",
                                value: Binding(
                                    get: { deadManSwitch?.inactivityThresholdHours ?? 48 },
                                    set: { deadManSwitch?.inactivityThresholdHours = $0 }
                                ),
                                in: 12...168,
                                step: 12
                            )
                        }

                        if deadManSwitch?.hasTripped == true {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                Text("Switch has tripped — agents are paused")
                                Spacer()
                                Button("Reset & Resume") {
                                    deadManSwitch?.reset()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .padding(4)
                }

                // Emergency Contacts
                GroupBox("Emergency Contacts") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(contacts) { contact in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(contact.name).font(.caption.weight(.semibold))
                                    Text(contact.phone).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { contact.isEnabled },
                                    set: { contact.isEnabled = $0; try? modelContext.save() }
                                ))
                                .labelsHidden()
                                Button(role: .destructive) {
                                    modelContext.delete(contact)
                                    try? modelContext.save()
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }

                        Divider()

                        HStack {
                            TextField("Name", text: $newContactName)
                                .frame(width: 120)
                            TextField("Phone (+1...)", text: $newContactPhone)
                                .frame(width: 150)
                            Button("Add") {
                                guard !newContactName.isEmpty, !newContactPhone.isEmpty else { return }
                                let contact = EmergencyContact(name: newContactName, phone: newContactPhone)
                                modelContext.insert(contact)
                                try? modelContext.save()
                                newContactName = ""
                                newContactPhone = ""
                            }
                            .disabled(newContactName.isEmpty || newContactPhone.isEmpty)
                        }
                    }
                    .padding(4)
                }

                // Token Budget
                GroupBox("Token Budget Thresholds") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Pause at:")
                            Stepper(
                                "\(tokenBudgetMonitor?.pauseThreshold ?? 200)% of estimate",
                                value: Binding(
                                    get: { tokenBudgetMonitor?.pauseThreshold ?? 200 },
                                    set: { tokenBudgetMonitor?.pauseThreshold = $0 }
                                ),
                                in: 100...500,
                                step: 25
                            )
                        }

                        HStack {
                            Text("Absolute ceiling:")
                            TextField("Tokens", value: Binding(
                                get: { tokenBudgetMonitor?.absoluteCeilingTokens ?? 2_000_000 },
                                set: { tokenBudgetMonitor?.absoluteCeilingTokens = $0 }
                            ), format: .number)
                            .frame(width: 120)
                        }
                    }
                    .padding(4)
                }
            }
            .padding()
        }
    }
}
```

- [ ] **Step 3: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Settings/SafetySettingsPane.swift Gus/Views/Settings/SettingsView.swift
git commit -m "feat: add Safety settings pane with DeadManSwitch and token budget controls"
```

---

## Chunk 5: GusApp Wiring + Final Verification

### Task 14: Wire All Services in GusApp

**Files:**
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Add stored properties to GusApp**

In `GusApp`, find the existing stored properties (around lines 12-26, where `private var` declarations are). Add:

```swift
    private var blastRadiusGuard: BlastRadiusGuard?
    private var tokenBudgetMonitor: TokenBudgetMonitor?
    private var costTrendingService: CostTrendingService?
    private var interactionTracker: InteractionTracker?
    private var deadManSwitch: DeadManSwitch?
    private var dmsTimer: Timer?
```

These must be stored as instance properties — local `let` constants would be immediately deallocated.

- [ ] **Step 2: Create and wire services**

In `GusApp.init()`, find where services are wired (after the `self.calibrationEngine = calibration` line, around line 180, and before `let server = APIServer(...)`). Add:

```swift
        // Enhanced Circuit Breakers
        let circuitBreakerContext = ModelContext(container)
        let brGuard = BlastRadiusGuard()
        // Wire Layer 2 LLM provider with 10-second timeout
        brGuard.llmProvider = { prompt in
            // Use OllamaService for fast local model scoring
            try? await withTimeout(seconds: 10) {
                await ollamaService.generate(prompt: prompt, model: "qwen3:1.5b")
            }
        }
        self.blastRadiusGuard = brGuard

        let budgetMonitor = TokenBudgetMonitor(modelContext: circuitBreakerContext)
        self.tokenBudgetMonitor = budgetMonitor

        let costService = CostTrendingService(modelContext: circuitBreakerContext)
        self.costTrendingService = costService

        let tracker = InteractionTracker()
        self.interactionTracker = tracker

        let dms = DeadManSwitch(interactionTracker: tracker, agentScheduler: vm.agentScheduler)
        dms.configure(whatsAppService: vm.whatsAppService, modelContext: circuitBreakerContext)
        self.deadManSwitch = dms
```

Note: `vm` is the `MenuBarViewModel` — services like `agentScheduler` and `whatsAppService` live on it. `ollamaService` should be accessible from where the pipeline is configured. If `withTimeout` doesn't exist, use `Task` with `Task.sleep` and cancellation.

- [ ] **Step 3: Wire into pipeline**

Find where AgentPipeline is configured (look for existing pipeline property assignments). Add:

```swift
        pipeline.blastRadiusGuard = brGuard
        pipeline.tokenBudgetMonitor = budgetMonitor
```

- [ ] **Step 4: Set up the dead man's switch timer**

After the service wiring, add:

```swift
        // Dead man's switch check every 30 minutes
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms] _ in
            dms?.checkAndTrip()
        }
```

- [ ] **Step 5: Wire services into SettingsView**

Find where `SettingsView` is instantiated (in the settings window). Pass the new services:

```swift
        SettingsView(deadManSwitch: deadManSwitch, tokenBudgetMonitor: tokenBudgetMonitor)
```

Note: The exact wiring depends on how GusApp creates these services. Read `GusApp.swift` to find the right insertion points — `vm` is the `MenuBarViewModel`, services like `agentScheduler` and `whatsAppService` are accessed via `vm.agentScheduler` and `vm.whatsAppService`.

- [ ] **Step 6: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Gus/GusApp.swift Gus/Views/Settings/SettingsView.swift
git commit -m "feat: wire BlastRadiusGuard, TokenBudgetMonitor, CostTrending, and DeadManSwitch in GusApp"
```

---

### Task 15: Full Build + Test Verification

**Files:** None (verification only)

- [ ] **Step 1: Generate and build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: All tests pass

- [ ] **Step 3: Count new tests**

Run: `grep -c 'func test' GusTests/BlastRadiusGuardTests.swift GusTests/TokenBudgetMonitorTests.swift GusTests/CostTrendingServiceTests.swift GusTests/DeadManSwitchTests.swift`
Expected: ~30+ new tests total

- [ ] **Step 4: Verify no regressions**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep FAILED`
Expected: No output (no failures)
