# Smart Model Router Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add auto-fallback chains, quality-gated routing, provider health tracking, automatic learning from outcomes, and a dashboard card to GUS's LLM routing system.

**Architecture:** Four new service classes (ProviderHealthTracker, QualityGate, FallbackChainExecutor, ModelLearningService) plug into the existing ModelRouter → APIProviderExecutor call path. One new dashboard card view. TokenUsageRecord gets three new fields. AgentPipeline's three LLM call sites get refactored to use FallbackChainExecutor instead of direct APIProviderExecutor calls with manual fallback loops.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, existing APIProviderExecutor/ModelRouter/OllamaService

**Spec:** `docs/superpowers/specs/2026-03-11-smart-model-router-design.md`

---

## File Structure

### Create

| File | Responsibility |
|------|---------------|
| `Gus/Services/ProviderHealthTracker.swift` | Per-provider health state machine, sliding window stats, cooldown probes |
| `Gus/Services/QualityGate.swift` | Response grading via self-eval, retry-with-better-prompt, marginal acceptance |
| `Gus/Services/FallbackChainExecutor.swift` | Ordered provider chain, transient retry, delegates to APIProviderExecutor, calls QualityGate |
| `Gus/Services/ModelLearningService.swift` | Outcome recording, coachability/quality scores, Pareto ranking, file I/O |
| `Gus/Views/Components/ModelRouterDashboardCard.swift` | Dashboard card showing provider health dots, today's stats, top pairings |

### Modify

| File | Changes |
|------|---------|
| `Gus/Models/TokenUsageRecord.swift` | Add `qualityGradeRaw`, `didRetry`, `retryImproved` properties |
| `Gus/Services/ModelRouter.swift` | New `execute()` method that delegates to FallbackChainExecutor; use ModelLearningService for selection |
| `Gus/Services/AgentPipeline.swift` | Replace 3 manual fallback loops with `modelRouter.execute()` calls |
| `Gus/Views/MainWindow/DashboardView.swift` | Add ModelRouterDashboardCard |
| `Gus/GusApp.swift` | Create and wire new services |

---

## Chunk 1: Foundation (Tasks 1–3)

### Task 1: ProviderHealthTracker

**Files:**
- Create: `Gus/Services/ProviderHealthTracker.swift`
- Reference: `Gus/Services/AgentPipeline.swift:48-82` (existing CircuitBreaker pattern)

- [ ] **Step 1: Create ProviderHealthState enum and ProviderHealthTracker class skeleton**

```swift
// Gus/Services/ProviderHealthTracker.swift
import Foundation
import os

/// Tracks real-time health per LLM provider using a sliding window of recent calls.
/// In-memory only — resets on app restart.
final class ProviderHealthTracker: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ProviderHealth")
    private let lock = NSLock()

    enum HealthState: String, Sendable {
        case healthy
        case degraded   // >30% failures in window
        case dead       // >70% failures or 3 consecutive timeouts
    }

    struct ProviderStats: Sendable {
        var results: [CallResult] = []
        var state: HealthState = .healthy
        var lastProbeAt: Date?
        var consecutiveTimeouts: Int = 0
    }

    struct CallResult: Sendable {
        let succeeded: Bool
        let latencyMs: Int
        let costCents: Double
        let isTimeout: Bool
        let timestamp: Date
    }

    private let windowSize: Int
    private let probeIntervalSeconds: TimeInterval
    private var stats: [LLMProvider: ProviderStats] = [:]

    init(windowSize: Int = 20, probeIntervalSeconds: TimeInterval = 60) {
        self.windowSize = windowSize
        self.probeIntervalSeconds = probeIntervalSeconds
    }
}
```

- [ ] **Step 2: Implement recordCall() and state transitions**

```swift
extension ProviderHealthTracker {
    /// Record the outcome of an API call and update health state.
    func recordCall(provider: LLMProvider, succeeded: Bool, latencyMs: Int, costCents: Double = 0, isTimeout: Bool = false) {
        lock.lock()
        defer { lock.unlock() }

        var providerStats = stats[provider] ?? ProviderStats()

        let result = CallResult(
            succeeded: succeeded,
            latencyMs: latencyMs,
            costCents: costCents,
            isTimeout: isTimeout,
            timestamp: Date()
        )
        providerStats.results.append(result)

        // Trim to window
        if providerStats.results.count > windowSize {
            providerStats.results.removeFirst(providerStats.results.count - windowSize)
        }

        // Track consecutive timeouts
        if isTimeout {
            providerStats.consecutiveTimeouts += 1
        } else {
            providerStats.consecutiveTimeouts = 0
        }

        // Update state
        let failures = providerStats.results.filter { !$0.succeeded }.count
        let failureRate = Double(failures) / Double(providerStats.results.count)

        if providerStats.consecutiveTimeouts >= 3 || failureRate > 0.7 {
            if providerStats.state != .dead {
                logger.warning("\(provider.rawValue) marked DEAD (failureRate=\(String(format: "%.0f", failureRate * 100))%, timeouts=\(providerStats.consecutiveTimeouts))")
            }
            providerStats.state = .dead
        } else if failureRate > 0.3 {
            providerStats.state = .degraded
        } else {
            providerStats.state = .healthy
        }

        stats[provider] = providerStats
    }
}
```

- [ ] **Step 3: Implement health query methods**

```swift
extension ProviderHealthTracker {
    /// Get the current health state for a provider.
    func healthState(for provider: LLMProvider) -> HealthState {
        lock.lock()
        defer { lock.unlock() }
        return stats[provider]?.state ?? .healthy
    }

    /// Whether a dead provider is eligible for a probe (cooldown elapsed).
    func canProbe(provider: LLMProvider) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let providerStats = stats[provider], providerStats.state == .dead else { return false }
        guard let lastProbe = providerStats.lastProbeAt else { return true }
        return Date().timeIntervalSince(lastProbe) >= probeIntervalSeconds
    }

    /// Mark that a probe was sent to a dead provider.
    func markProbed(provider: LLMProvider) {
        lock.lock()
        defer { lock.unlock() }
        stats[provider]?.lastProbeAt = Date()
    }

    /// Get the recommended timeout for a provider based on health state.
    func timeout(for provider: LLMProvider) -> TimeInterval {
        switch healthState(for: provider) {
        case .healthy: return 60
        case .degraded: return 15
        case .dead: return 10  // only used for probes
        }
    }

    /// Get average latency in ms for a provider (from recent window).
    func averageLatencyMs(for provider: LLMProvider) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let providerStats = stats[provider], !providerStats.results.isEmpty else { return 0 }
        let successes = providerStats.results.filter(\.succeeded)
        guard !successes.isEmpty else { return 0 }
        return successes.reduce(0) { $0 + $1.latencyMs } / successes.count
    }

    /// Get success rate for a provider (0.0–1.0).
    func successRate(for provider: LLMProvider) -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard let providerStats = stats[provider], !providerStats.results.isEmpty else { return 1.0 }
        let successes = providerStats.results.filter(\.succeeded).count
        return Double(successes) / Double(providerStats.results.count)
    }

    /// Snapshot of all provider health states (for dashboard).
    func allHealthStates() -> [LLMProvider: HealthState] {
        lock.lock()
        defer { lock.unlock() }
        var result: [LLMProvider: HealthState] = [:]
        for (provider, providerStats) in stats {
            result[provider] = providerStats.state
        }
        return result
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/ProviderHealthTracker.swift
git commit -m "feat: add ProviderHealthTracker with sliding window and state machine"
```

### Task 2: QualityGate

**Files:**
- Create: `Gus/Services/QualityGate.swift`
- Reference: `Gus/Services/ModelRouter.swift:33-35` (StepType enum)
- Reference: `Gus/Services/APIProviderExecutor.swift:32-95` (execute method signature)

- [ ] **Step 1: Create QualityGrade enum and QualityGate class**

```swift
// Gus/Services/QualityGate.swift
import Foundation
import os

/// Grades LLM responses immediately after receiving them. If quality is poor,
/// requests a retry with enhanced prompting on the same model before escalating.
final class QualityGate: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "QualityGate")

    enum QualityGrade: String, Codable, Sendable {
        case pass
        case marginal
        case fail
    }

    struct Assessment: Sendable {
        let grade: QualityGrade
        let reason: String
        let stepType: ModelRouter.StepType
    }

    /// Whether marginal results should be accepted for a given step type.
    func shouldAcceptMarginal(stepType: ModelRouter.StepType) -> Bool {
        switch stepType {
        case .simple, .writing, .data: return true
        case .analysis, .code: return false
        }
    }
}
```

- [ ] **Step 2: Implement grade() method**

```swift
extension QualityGate {
    /// Grade a response using the same provider that generated it (self-eval).
    /// Returns a QualityAssessment with grade and reason.
    func grade(
        response: String,
        originalPrompt: String,
        stepType: ModelRouter.StepType,
        provider: LLMProvider,
        model: String?,
        apiKey: String
    ) async -> Assessment {
        // Build a compact grading prompt
        let criteria: String
        switch stepType {
        case .code:
            criteria = "addresses the ask, no hallucinated APIs, syntactically plausible"
        case .writing:
            criteria = "coherent, appropriate tone, answers the question"
        case .analysis:
            criteria = "has evidence/reasoning, not just assertions"
        case .simple:
            criteria = "responsive to prompt, not off-topic"
        case .data:
            criteria = "structured correctly, values plausible"
        }

        let gradingPrompt = """
        Grade this AI response. Return ONLY a JSON object, no other text.
        {"grade": "pass|marginal|fail", "reason": "one sentence explanation"}

        CRITERIA for \(stepType.rawValue) task: \(criteria)

        ORIGINAL REQUEST (first 300 chars):
        \(String(originalPrompt.prefix(300)))

        RESPONSE TO GRADE (first 500 chars):
        \(String(response.prefix(500)))

        JSON:
        """

        // For Ollama provider, skip grading (no self-eval cost)
        guard provider != .ollama else {
            return Assessment(grade: .pass, reason: "Local model — skipping self-eval", stepType: stepType)
        }

        do {
            let result = try await APIProviderExecutor.execute(
                provider: provider,
                prompt: gradingPrompt,
                model: model,
                apiKey: apiKey,
                outputPath: "",
                outputFormat: .plain,
                label: "quality-grade"
            )

            guard result.exitCode == 0 else {
                logger.warning("Quality gate call failed — accepting response as-is")
                return Assessment(grade: .pass, reason: "Grading call failed, accepting", stepType: stepType)
            }

            // Parse grade from response
            let cleaned = result.output
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let data = cleaned.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let gradeStr = json["grade"] as? String,
               let grade = QualityGrade(rawValue: gradeStr) {
                let reason = json["reason"] as? String ?? "No reason provided"
                return Assessment(grade: grade, reason: reason, stepType: stepType)
            }

            logger.warning("Could not parse quality grade — accepting response")
            return Assessment(grade: .pass, reason: "Parse failed, accepting", stepType: stepType)

        } catch {
            logger.warning("Quality gate error: \(error.localizedDescription) — accepting response")
            return Assessment(grade: .pass, reason: "Error: \(error.localizedDescription)", stepType: stepType)
        }
    }
}
```

- [ ] **Step 3: Implement buildRetryPrompt() for enhanced re-prompting**

```swift
extension QualityGate {
    /// Build an enhanced prompt for retrying the same model after a quality failure.
    func buildRetryPrompt(originalPrompt: String, failureReason: String) -> String {
        return """
        IMPORTANT: Your previous response was graded as inadequate.
        Issue: \(failureReason)

        Please be more precise and thorough in your response. Address the issue above.

        === ORIGINAL REQUEST ===
        \(originalPrompt)
        """
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/QualityGate.swift
git commit -m "feat: add QualityGate with self-eval grading and retry prompting"
```

### Task 3: TokenUsageRecord — Add Quality Fields

**Files:**
- Modify: `Gus/Models/TokenUsageRecord.swift`

- [ ] **Step 1: Add three new properties to TokenUsageRecord**

Add these properties after `createdAt` (line 15) with defaults for lightweight migration:

```swift
var qualityGradeRaw: String = ""    // "pass", "marginal", "fail", or "" (not graded)
var didRetry: Bool = false
var retryImproved: Bool = false
```

- [ ] **Step 2: Add computed property for QualityGrade**

```swift
var qualityGrade: QualityGate.QualityGrade? {
    QualityGate.QualityGrade(rawValue: qualityGradeRaw)
}
```

- [ ] **Step 3: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/TokenUsageRecord.swift
git commit -m "feat: add quality grade and retry tracking fields to TokenUsageRecord"
```

## Chunk 2: Core Service (Tasks 4–5)

### Task 4: ModelLearningService

**Files:**
- Create: `Gus/Services/ModelLearningService.swift`
- Reference: `Gus/Services/ModelRouter.swift:47-87` (existing SkillRatings/ModelRating structs and persistence)

This service extracts and extends the learning logic currently in ModelRouter. The existing `SkillRatings` and `ModelRating` structs get richer fields. ModelRouter will delegate to this service.

- [ ] **Step 1: Create ModelLearningService with extended data structures**

```swift
// Gus/Services/ModelLearningService.swift
import Foundation
import os

/// Records LLM call outcomes and builds model-per-task-type quality/coachability scores.
/// Persists to ~/Library/Application Support/Gus/model-skills.json.
final class ModelLearningService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ModelLearning")
    private let lock = NSLock()
    private(set) var ratings: [String: EnrichedModelRating] = [:]

    struct EnrichedModelRating: Codable, Sendable {
        var successCount: Int = 0
        var failureCount: Int = 0
        var avgQuality: Double = 0.5
        var taskTypeScores: [String: Double] = [:]
        // New fields
        var qualityScores: [String: Double] = [:]       // stepType → 0.0-1.0
        var coachabilityScore: Double = 0.5             // 0.0-1.0
        var retryImproveRate: Double = 0.0              // 0.0-1.0
        var avgCostPerToken: Double = 0.0               // dollars per token
        var totalRetries: Int = 0
        var retriesImproved: Int = 0
    }

    private var fileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("Gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        return gusDir.appendingPathComponent("model-skills.json")
    }

    init() {
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: EnrichedModelRating].self, from: data) else {
            return
        }
        ratings = decoded
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ratings) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
```

- [ ] **Step 2: Implement recordOutcome() with quality and coachability tracking**

```swift
extension ModelLearningService {
    /// Record the outcome of an LLM call with quality and retry information.
    func recordOutcome(
        provider: LLMProvider,
        model: String,
        stepType: String,
        succeeded: Bool,
        qualityGrade: QualityGate.QualityGrade? = nil,
        didRetry: Bool = false,
        retryImproved: Bool = false,
        costCents: Double = 0,
        totalTokens: Int = 0
    ) {
        lock.lock()
        defer { lock.unlock() }

        let key = "\(provider.rawValue):\(model)"
        var rating = ratings[key] ?? EnrichedModelRating()

        // Basic success/failure tracking (backward compatible)
        if succeeded {
            rating.successCount += 1
        } else {
            rating.failureCount += 1
        }

        // Exponential moving average for overall quality
        let newValue: Double = succeeded ? 1.0 : 0.0
        rating.avgQuality = rating.avgQuality * 0.7 + newValue * 0.3

        // Per-task-type score (backward compatible)
        let currentTypeScore = rating.taskTypeScores[stepType] ?? 0.5
        rating.taskTypeScores[stepType] = currentTypeScore * 0.7 + newValue * 0.3

        // Quality grade tracking (new)
        if let grade = qualityGrade {
            let gradeValue: Double
            switch grade {
            case .pass: gradeValue = 1.0
            case .marginal: gradeValue = 0.5
            case .fail: gradeValue = 0.0
            }
            let currentQuality = rating.qualityScores[stepType] ?? 0.5
            rating.qualityScores[stepType] = currentQuality * 0.7 + gradeValue * 0.3
        }

        // Coachability tracking (new)
        if didRetry {
            rating.totalRetries += 1
            if retryImproved {
                rating.retriesImproved += 1
            }
            rating.retryImproveRate = rating.totalRetries > 0
                ? Double(rating.retriesImproved) / Double(rating.totalRetries)
                : 0.0
            rating.coachabilityScore = rating.coachabilityScore * 0.8 + (retryImproved ? 1.0 : 0.0) * 0.2
        }

        // Cost tracking (new)
        if totalTokens > 0 && costCents > 0 {
            let costPerToken = (costCents / 100.0) / Double(totalTokens)
            if rating.avgCostPerToken == 0 {
                rating.avgCostPerToken = costPerToken
            } else {
                rating.avgCostPerToken = rating.avgCostPerToken * 0.9 + costPerToken * 0.1
            }
        }

        ratings[key] = rating
        save()
    }
}
```

- [ ] **Step 3: Implement query methods for routing decisions**

```swift
extension ModelLearningService {
    /// Get the quality score for a model on a given step type (0.0-1.0).
    func qualityScore(provider: LLMProvider, model: String, stepType: String) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(provider.rawValue):\(model)"
        return ratings[key]?.qualityScores[stepType] ?? ratings[key]?.avgQuality ?? 0.5
    }

    /// Get the coachability score for a model (0.0-1.0).
    /// High coachability = retries with better prompting usually work.
    func coachabilityScore(provider: LLMProvider, model: String) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(provider.rawValue):\(model)"
        return ratings[key]?.coachabilityScore ?? 0.5
    }

    /// Whether this model should get extra retry attempts before escalation.
    /// True if coachability > 0.6 (retries usually help).
    func shouldRetryBeforeEscalating(provider: LLMProvider, model: String) -> Bool {
        coachabilityScore(provider: provider, model: model) > 0.6
    }

    /// Cost-quality Pareto ranking: models sorted by qualityScore/costPerToken for a step type.
    /// Returns model keys sorted best-to-worst.
    func paretoRanking(stepType: String) -> [(key: String, score: Double)] {
        lock.lock()
        defer { lock.unlock() }
        return ratings.map { key, rating in
            let quality = rating.qualityScores[stepType] ?? rating.avgQuality
            let cost = max(rating.avgCostPerToken, 0.0000001) // avoid division by zero
            let paretoScore = quality / cost
            return (key: key, score: paretoScore)
        }.sorted { $0.score > $1.score }
    }

    /// Get the overall rating for backward compatibility with ModelRouter.
    func legacyRating(provider: LLMProvider, model: String) -> (avgQuality: Double, taskTypeScores: [String: Double])? {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(provider.rawValue):\(model)"
        guard let rating = ratings[key] else { return nil }
        return (avgQuality: rating.avgQuality, taskTypeScores: rating.taskTypeScores)
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/ModelLearningService.swift
git commit -m "feat: add ModelLearningService with quality scores, coachability, and Pareto ranking"
```

### Task 5: FallbackChainExecutor

**Files:**
- Create: `Gus/Services/FallbackChainExecutor.swift`
- Reference: `Gus/Services/AgentPipeline.swift:333-365` (existing manual fallback pattern)
- Reference: `Gus/Services/APIProviderExecutor.swift:32-95` (execute method)
- Reference: `Gus/Services/AgentPipeline.swift:636-689` (step-level provider resolution)

This is the central class that replaces all manual `for entry in availableProviders` loops. It orchestrates: build chain → try provider → quality gate → retry/escalate → record outcomes.

- [ ] **Step 1: Create FallbackChainExecutor class with result types**

```swift
// Gus/Services/FallbackChainExecutor.swift
import Foundation
import os

/// Orchestrates LLM calls with automatic fallback, quality gating, and retry logic.
/// Replaces the manual `for entry in availableProviders` loops in AgentPipeline.
final class FallbackChainExecutor: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "FallbackChain")
    let healthTracker: ProviderHealthTracker
    let qualityGate: QualityGate
    let learningService: ModelLearningService

    struct CallResult: Sendable {
        let output: String
        let provider: LLMProvider
        let model: String
        let usage: APIProviderExecutor.TokenUsage
        let qualityGrade: QualityGate.QualityGrade
        let didRetry: Bool
        let retryImproved: Bool
        let attemptCount: Int
    }

    enum CallError: LocalizedError, Sendable {
        case noProvidersAvailable
        case allProvidersFailed(lastError: String)

        var errorDescription: String? {
            switch self {
            case .noProvidersAvailable: "No LLM providers available (no API keys configured)"
            case .allProvidersFailed(let err): "All providers failed. Last error: \(err)"
            }
        }
    }

    init(healthTracker: ProviderHealthTracker, qualityGate: QualityGate, learningService: ModelLearningService) {
        self.healthTracker = healthTracker
        self.qualityGate = qualityGate
        self.learningService = learningService
    }
}
```

- [ ] **Step 2: Implement buildChain() — ordered provider list with health filtering**

```swift
extension FallbackChainExecutor {
    struct ChainEntry: Sendable {
        let provider: LLMProvider
        let model: String
        let apiKey: String
        let tier: ModelRouter.ModelTier
    }

    /// Build an ordered fallback chain starting from the preferred provider.
    /// Skips dead providers. Sorts same-tier alternatives by health.
    func buildChain(
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        stepType: ModelRouter.StepType? = nil
    ) -> [ChainEntry] {
        var chain: [ChainEntry] = []
        var seen: Set<String> = []  // "provider:model" dedup

        // Helper to add if not duplicate and not dead
        func tryAdd(provider: LLMProvider, model: String?, apiKey: String, tier: ModelRouter.ModelTier) {
            let effectiveModel = model ?? provider.defaultModel
            let key = "\(provider.rawValue):\(effectiveModel)"
            guard !seen.contains(key) else { return }
            guard healthTracker.healthState(for: provider) != .dead else {
                logger.info("Skipping \(provider.rawValue) — marked dead")
                return
            }
            seen.insert(key)
            chain.append(ChainEntry(provider: provider, model: effectiveModel, apiKey: apiKey, tier: tier))
        }

        // 1. Preferred provider first
        if let pref = preferred {
            tryAdd(provider: pref.provider, model: pref.model, apiKey: pref.apiKey,
                   tier: pref.provider == .ollama ? .local : (pref.provider == .gemini ? .cloudCheap : .cloudPremium))
        }

        // 2. Resolve all available providers
        let providerKeys: [(LLMProvider, KeychainHelper.Key, ModelRouter.ModelTier)] = [
            (.gemini, .geminiAPIKey, .cloudCheap),
            (.openai, .openaiAPIKey, .cloudPremium),
            (.grok, .grokAPIKey, .cloudPremium),
        ]

        // Add cloud cheap first, then cloud premium
        for (provider, keychainKey, tier) in providerKeys {
            if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
                tryAdd(provider: provider, model: nil, apiKey: key, tier: tier)
            }
        }

        // Claude
        if let key = KeychainHelper.load(key: .claudeAPIKey), !key.isEmpty {
            tryAdd(provider: .claude, model: nil, apiKey: key, tier: .cloudPremium)
        }

        return chain
    }
}
```

- [ ] **Step 3: Implement execute() — the main orchestration method**

```swift
extension FallbackChainExecutor {
    /// Execute a prompt with automatic fallback, quality gating, and retry.
    ///
    /// Flow: try provider → grade quality → if poor, retry same model with better prompt
    /// → if still poor, escalate to next provider in chain.
    func execute(
        prompt: String,
        stepType: ModelRouter.StepType = .simple,
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        label: String = "fallback",
        maxRetriesPerProvider: Int = 1,
        skipQualityGate: Bool = false
    ) async throws -> CallResult {
        let chain = buildChain(preferred: preferred, stepType: stepType)

        guard !chain.isEmpty else {
            throw CallError.noProvidersAvailable
        }

        var lastError = ""
        var totalAttempts = 0

        for entry in chain {
            let callStart = Date()
            totalAttempts += 1

            // First attempt
            let firstResult: APIProviderExecutor.Result
            do {
                firstResult = try await APIProviderExecutor.execute(
                    provider: entry.provider,
                    prompt: prompt,
                    model: entry.model,
                    apiKey: entry.apiKey,
                    outputPath: "",
                    outputFormat: .plain,
                    label: label
                )
            } catch {
                let latencyMs = Int(Date().timeIntervalSince(callStart) * 1000)
                let isTimeout = error.localizedDescription.contains("timed out")
                healthTracker.recordCall(provider: entry.provider, succeeded: false, latencyMs: latencyMs, isTimeout: isTimeout)
                lastError = "\(entry.provider.rawValue): \(error.localizedDescription)"
                logger.warning("Provider \(entry.provider.rawValue) threw: \(error.localizedDescription)")

                // Retry transient errors once with delay
                if isTransientError(error) {
                    try? await Task.sleep(nanoseconds: 2_000_000_000) // 2s
                    do {
                        let retryResult = try await APIProviderExecutor.execute(
                            provider: entry.provider, prompt: prompt, model: entry.model,
                            apiKey: entry.apiKey, outputPath: "", outputFormat: .plain, label: label
                        )
                        if retryResult.exitCode == 0 {
                            let latencyMs2 = Int(Date().timeIntervalSince(callStart) * 1000)
                            healthTracker.recordCall(provider: entry.provider, succeeded: true, latencyMs: latencyMs2)
                            return CallResult(
                                output: retryResult.output, provider: entry.provider, model: entry.model,
                                usage: retryResult.usage, qualityGrade: .pass, didRetry: false,
                                retryImproved: false, attemptCount: totalAttempts
                            )
                        }
                    } catch {
                        // Transient retry also failed — move to next provider
                    }
                }
                continue
            }

            let latencyMs = Int(Date().timeIntervalSince(callStart) * 1000)

            // Check for HTTP-level failure
            if firstResult.exitCode != 0 {
                healthTracker.recordCall(provider: entry.provider, succeeded: false, latencyMs: latencyMs)
                let errorText = firstResult.output.lowercased()
                if errorText.contains("429") || errorText.contains("quota") || errorText.contains("rate") || errorText.contains("limit") {
                    logger.info("\(entry.provider.rawValue) rate limited — trying next")
                    lastError = "\(entry.provider.rawValue): rate limited"
                    continue
                }
                lastError = "\(entry.provider.rawValue): exit code \(firstResult.exitCode)"
                continue
            }

            healthTracker.recordCall(
                provider: entry.provider, succeeded: true, latencyMs: latencyMs,
                costCents: Double(TokenCost.estimateCents(provider: entry.provider, model: entry.model,
                    inputTokens: firstResult.usage.inputTokens, outputTokens: firstResult.usage.outputTokens))
            )

            // Skip quality gate if requested (e.g., for simple status calls)
            if skipQualityGate {
                learningService.recordOutcome(
                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                    succeeded: true, totalTokens: firstResult.usage.totalTokens
                )
                return CallResult(
                    output: firstResult.output, provider: entry.provider, model: entry.model,
                    usage: firstResult.usage, qualityGrade: .pass, didRetry: false,
                    retryImproved: false, attemptCount: totalAttempts
                )
            }

            // Quality gate
            let assessment = await qualityGate.grade(
                response: firstResult.output, originalPrompt: prompt, stepType: stepType,
                provider: entry.provider, model: entry.model, apiKey: entry.apiKey
            )

            if assessment.grade == .pass {
                learningService.recordOutcome(
                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                    succeeded: true, qualityGrade: .pass, totalTokens: firstResult.usage.totalTokens
                )
                return CallResult(
                    output: firstResult.output, provider: entry.provider, model: entry.model,
                    usage: firstResult.usage, qualityGrade: .pass, didRetry: false,
                    retryImproved: false, attemptCount: totalAttempts
                )
            }

            // Quality failed — try retry with enhanced prompt on same model
            logger.info("Quality gate: \(assessment.grade.rawValue) for \(entry.provider.rawValue) — \(assessment.reason)")

            let retryPrompt = qualityGate.buildRetryPrompt(originalPrompt: prompt, failureReason: assessment.reason)
            let retryStart = Date()
            totalAttempts += 1

            do {
                let retryResult = try await APIProviderExecutor.execute(
                    provider: entry.provider, prompt: retryPrompt, model: entry.model,
                    apiKey: entry.apiKey, outputPath: "", outputFormat: .plain, label: "\(label)-retry"
                )

                let retryLatencyMs = Int(Date().timeIntervalSince(retryStart) * 1000)
                healthTracker.recordCall(provider: entry.provider, succeeded: retryResult.exitCode == 0, latencyMs: retryLatencyMs)

                if retryResult.exitCode == 0 {
                    let retryAssessment = await qualityGate.grade(
                        response: retryResult.output, originalPrompt: prompt, stepType: stepType,
                        provider: entry.provider, model: entry.model, apiKey: entry.apiKey
                    )

                    let retryImproved = retryAssessment.grade.rawValue >= assessment.grade.rawValue
                        && retryAssessment.grade != .fail

                    if retryAssessment.grade == .pass || (retryAssessment.grade == .marginal && qualityGate.shouldAcceptMarginal(stepType: stepType)) {
                        learningService.recordOutcome(
                            provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                            succeeded: true, qualityGrade: retryAssessment.grade,
                            didRetry: true, retryImproved: retryImproved,
                            totalTokens: retryResult.usage.totalTokens
                        )
                        return CallResult(
                            output: retryResult.output, provider: entry.provider, model: entry.model,
                            usage: retryResult.usage, qualityGrade: retryAssessment.grade,
                            didRetry: true, retryImproved: retryImproved, attemptCount: totalAttempts
                        )
                    }

                    // Retry didn't help enough — record and escalate
                    learningService.recordOutcome(
                        provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                        succeeded: false, qualityGrade: retryAssessment.grade,
                        didRetry: true, retryImproved: false
                    )
                }
            } catch {
                // Retry threw — escalate
                logger.warning("Retry on \(entry.provider.rawValue) threw: \(error.localizedDescription)")
            }

            // Check if original marginal result is acceptable
            if assessment.grade == .marginal && qualityGate.shouldAcceptMarginal(stepType: stepType) {
                learningService.recordOutcome(
                    provider: entry.provider, model: entry.model, stepType: stepType.rawValue,
                    succeeded: true, qualityGrade: .marginal,
                    totalTokens: firstResult.usage.totalTokens
                )
                return CallResult(
                    output: firstResult.output, provider: entry.provider, model: entry.model,
                    usage: firstResult.usage, qualityGrade: .marginal, didRetry: true,
                    retryImproved: false, attemptCount: totalAttempts
                )
            }

            // Escalate to next provider
            lastError = "\(entry.provider.rawValue): quality gate failed — \(assessment.reason)"
            logger.info("Escalating from \(entry.provider.rawValue) to next provider")
        }

        throw CallError.allProvidersFailed(lastError: lastError)
    }

    private func isTransientError(_ error: Error) -> Bool {
        let desc = error.localizedDescription.lowercased()
        return desc.contains("429") || desc.contains("503") || desc.contains("timed out")
            || desc.contains("rate") || desc.contains("temporarily")
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/FallbackChainExecutor.swift
git commit -m "feat: add FallbackChainExecutor with quality-gated fallback and retry logic"
```

## Chunk 3: Integration (Tasks 6–8)

### Task 6: Wire Services into ModelRouter

**Files:**
- Modify: `Gus/Services/ModelRouter.swift`

Replace the standalone `SkillRatings`/`ModelRating` persistence with `ModelLearningService` delegation. Add an `execute()` convenience method that wraps `FallbackChainExecutor`.

- [ ] **Step 1: Add service dependencies to ModelRouter**

Add after the `ollamaService` property (line 14):

```swift
var healthTracker: ProviderHealthTracker?
var qualityGate: QualityGate?
var learningService: ModelLearningService?
private var _fallbackExecutor: FallbackChainExecutor?

var fallbackExecutor: FallbackChainExecutor? {
    if let existing = _fallbackExecutor { return existing }
    guard let ht = healthTracker, let qg = qualityGate, let ls = learningService else { return nil }
    let executor = FallbackChainExecutor(healthTracker: ht, qualityGate: qg, learningService: ls)
    _fallbackExecutor = executor
    return executor
}
```

- [ ] **Step 2: Add execute() convenience method**

Add to ModelRouter after `assignProviders()` (after line 249):

```swift
/// Execute a prompt with automatic fallback, quality gating, and retry.
/// This is the main entry point for all LLM calls going through the router.
func execute(
    prompt: String,
    stepType: StepType = .simple,
    preferredProvider: LLMProvider? = nil,
    preferredModel: String? = nil,
    label: String = "router",
    skipQualityGate: Bool = false
) async throws -> FallbackChainExecutor.CallResult {
    guard let executor = fallbackExecutor else {
        // Fallback: direct call without quality gating
        let providers = AgentPipeline.resolveProviders()
        guard let first = providers.first else {
            throw FallbackChainExecutor.CallError.noProvidersAvailable
        }
        let result = try await APIProviderExecutor.execute(
            provider: first.provider, prompt: prompt, model: nil,
            apiKey: first.apiKey, outputPath: "", outputFormat: .plain, label: label
        )
        return FallbackChainExecutor.CallResult(
            output: result.output, provider: first.provider,
            model: first.provider.defaultModel, usage: result.usage,
            qualityGrade: .pass, didRetry: false, retryImproved: false, attemptCount: 1
        )
    }

    var preferred: (provider: LLMProvider, model: String, apiKey: String)?
    if let prov = preferredProvider {
        let apiKey: String
        if prov == .ollama {
            apiKey = ""
        } else if let keychainKey = prov.apiKeychainKey, let key = KeychainHelper.load(key: keychainKey) {
            apiKey = key
        } else {
            apiKey = ""
        }
        preferred = (prov, preferredModel ?? prov.defaultModel, apiKey)
    }

    return try await executor.execute(
        prompt: prompt, stepType: stepType, preferred: preferred,
        label: label, skipQualityGate: skipQualityGate
    )
}
```

- [ ] **Step 3: Update recordOutcome() to delegate to ModelLearningService**

Replace the existing `recordOutcome` method (lines 287-306) with:

```swift
/// Record the outcome of a step execution to improve future routing.
func recordOutcome(
    stepProvider: LLMProvider,
    stepModel: String,
    taskType: String,
    succeeded: Bool,
    qualityGrade: QualityGate.QualityGrade? = nil,
    didRetry: Bool = false,
    retryImproved: Bool = false,
    costCents: Double = 0,
    totalTokens: Int = 0
) {
    // Delegate to ModelLearningService if available
    if let ls = learningService {
        ls.recordOutcome(
            provider: stepProvider, model: stepModel, stepType: taskType,
            succeeded: succeeded, qualityGrade: qualityGrade,
            didRetry: didRetry, retryImproved: retryImproved,
            costCents: costCents, totalTokens: totalTokens
        )
        return
    }

    // Legacy fallback — update local SkillRatings
    let key = "\(stepProvider.rawValue):\(stepModel)"
    var rating = skillRatings.ratings[key] ?? ModelRating()
    if succeeded { rating.successCount += 1 } else { rating.failureCount += 1 }
    let newValue: Double = succeeded ? 1.0 : 0.0
    rating.avgQuality = rating.avgQuality * 0.7 + newValue * 0.3
    let currentTypeScore = rating.taskTypeScores[taskType] ?? 0.5
    rating.taskTypeScores[taskType] = currentTypeScore * 0.7 + newValue * 0.3
    skillRatings.ratings[key] = rating
    saveRatings()
}
```

- [ ] **Step 4: Update availableModels() to use ModelLearningService for score adjustments**

Replace lines 143-149 (the score adjustment loop) with:

```swift
// 3. Adjust scores using learned skill ratings
for i in models.indices {
    let key = "\(models[i].provider.rawValue):\(models[i].model)"
    if let ls = learningService {
        let quality = ls.qualityScore(provider: models[i].provider, model: models[i].model, stepType: "general")
        let adjustment = (quality - 0.5) * 0.2
        models[i].capabilityScore = min(1.0, max(0.1, models[i].capabilityScore + adjustment))
    } else if let rating = skillRatings.ratings[key] {
        let adjustment = (rating.avgQuality - 0.5) * 0.2
        models[i].capabilityScore = min(1.0, max(0.1, models[i].capabilityScore + adjustment))
    }
}
```

- [ ] **Step 5: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/ModelRouter.swift
git commit -m "feat: wire FallbackChainExecutor and ModelLearningService into ModelRouter"
```

### Task 7: Wire Services in GusApp

**Files:**
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Create service instances in GusApp.init()**

Add after `self.simulatorAutomationService = ...` (around line 125):

```swift
// Create model routing services
let healthTracker = ProviderHealthTracker()
let qualityGate = QualityGate()
let learningService = ModelLearningService()
```

- [ ] **Step 2: Wire services into MenuBarViewModel → ModelRouter**

After `let vm = MenuBarViewModel(...)` (line 109), add:

```swift
// Wire smart routing services into ModelRouter
if let router = vm.agentScheduler.modelRouter {
    router.healthTracker = healthTracker
    router.qualityGate = qualityGate
    router.learningService = learningService
}
```

Note: Check the actual path from MenuBarViewModel → AgentScheduler → ModelRouter. If `agentScheduler` doesn't expose `modelRouter` directly, trace the actual property chain and adjust.

- [ ] **Step 3: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 4: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat: create and wire ProviderHealthTracker, QualityGate, ModelLearningService in GusApp"
```

### Task 8: Dashboard Card

**Files:**
- Create: `Gus/Views/Components/ModelRouterDashboardCard.swift`
- Modify: `Gus/Views/MainWindow/DashboardView.swift`

- [ ] **Step 1: Create ModelRouterDashboardCard view**

```swift
// Gus/Views/Components/ModelRouterDashboardCard.swift
import SwiftUI
import SwiftData

struct ModelRouterDashboardCard: View {
    let healthTracker: ProviderHealthTracker
    let modelContext: ModelContext

    @State private var healthStates: [LLMProvider: ProviderHealthTracker.HealthState] = [:]
    @State private var todaysCost: Double = 0
    @State private var todaysCallCount: Int = 0
    @State private var todaysRetryRate: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(.blue)
                Text("Model Router")
                    .font(.caption.weight(.semibold))
                Spacer()
            }

            // Provider health dots
            HStack(spacing: 6) {
                ForEach(Array(healthStates.keys.sorted(by: { $0.rawValue < $1.rawValue })), id: \.rawValue) { provider in
                    HStack(spacing: 3) {
                        Circle()
                            .fill(colorForState(healthStates[provider] ?? .healthy))
                            .frame(width: 8, height: 8)
                        Text(provider.rawValue)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Today's stats
            HStack(spacing: 12) {
                statItem(label: "Calls", value: "\(todaysCallCount)")
                statItem(label: "Cost", value: String(format: "$%.2f", todaysCost))
                if todaysRetryRate > 0 {
                    statItem(label: "Retries", value: String(format: "%.0f%%", todaysRetryRate * 100))
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.blue.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.blue.opacity(0.15), lineWidth: 1)
        )
        .task {
            refreshStats()
        }
    }

    private func statItem(label: String, value: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
            Text(label)
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
        }
    }

    private func colorForState(_ state: ProviderHealthTracker.HealthState) -> Color {
        switch state {
        case .healthy: .green
        case .degraded: .yellow
        case .dead: .red
        }
    }

    private func refreshStats() {
        healthStates = healthTracker.allHealthStates()

        // Query today's TokenUsageRecords
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let descriptor = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate { $0.createdAt >= startOfDay }
        )
        if let records = try? modelContext.fetch(descriptor) {
            todaysCallCount = records.count
            todaysCost = records.reduce(0.0) { $0 + $1.estimatedCostDollars }
            let retried = records.filter(\.didRetry).count
            todaysRetryRate = records.isEmpty ? 0 : Double(retried) / Double(records.count)
        }
    }
}
```

- [ ] **Step 2: Add card to DashboardView**

In `DashboardView.swift`, add the card after the calendar strip and before the triage section (after line 32). First, add a property to DashboardView:

```swift
var healthTracker: ProviderHealthTracker?
```

Then add this view after the CalendarStripView block:

```swift
// Model Router health card
if let ht = healthTracker {
    ModelRouterDashboardCard(healthTracker: ht, modelContext: modelContext)
        .padding(.horizontal, 16)
}
```

- [ ] **Step 3: Thread healthTracker through MainWindowView to DashboardView**

In `MainWindowView.swift`, add `var healthTracker: ProviderHealthTracker?` property. Pass it to `DashboardView(... healthTracker: healthTracker)`.

In `GusApp.swift`, pass `healthTracker` to `MainWindowView`.

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Components/ModelRouterDashboardCard.swift Gus/Views/MainWindow/DashboardView.swift Gus/Views/MainWindow/MainWindowView.swift Gus/GusApp.swift
git commit -m "feat: add ModelRouterDashboardCard to DashboardView with provider health dots and stats"
```

## Chunk 4: Pipeline Integration (Task 9)

### Task 9: Refactor AgentPipeline to Use FallbackChainExecutor

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

This is the biggest integration task. We replace the three manual `for entry in availableProviders` loops (investigate, decompose, execute) with calls to `modelRouter.execute()`. The existing loops at lines 333-365, 479-510, and 680-850+ all get simplified.

- [ ] **Step 1: Add fallbackExecutor property to AgentPipeline**

After the `modelRouter` property (around line 21):

```swift
/// Fallback chain executor — if nil, uses legacy manual fallback loops.
var fallbackExecutor: FallbackChainExecutor?
```

- [ ] **Step 2: Refactor investigate() to use FallbackChainExecutor**

Replace the `for entry in availableProviders` loop at lines 333-400 with:

```swift
// 6. Call LLM with smart fallback
var investigateResult: APIProviderExecutor.Result?
var usedProvider: LLMProvider?

if let executor = fallbackExecutor {
    do {
        let callResult = try await executor.execute(
            prompt: prompt,
            stepType: .analysis,
            label: "investigate-\(tid.uuidString.prefix(8))",
            skipQualityGate: true  // investigation is meta — don't grade it
        )
        let costCents = TokenCost.estimateCents(
            provider: callResult.provider, model: callResult.model,
            inputTokens: callResult.usage.inputTokens, outputTokens: callResult.usage.outputTokens
        )
        observer?.pipelineDidReceiveAPIResponse(
            provider: callResult.provider, model: callResult.model,
            responseTokens: callResult.usage.outputTokens, costCents: Double(costCents),
            durationMs: 0, truncatedOutput: String(callResult.output.prefix(500)), taskID: taskID
        )
        // Build a compatible Result
        investigateResult = APIProviderExecutor.Result(
            output: callResult.output, exitCode: 0, usage: callResult.usage
        )
        usedProvider = callResult.provider
        recordTokenUsage(provider: callResult.provider, usage: callResult.usage, label: "investigate")
        costGuard.recordCost(taskID: taskID, cents: costCents)
    } catch {
        postMessage(content: "Investigation failed: \(error.localizedDescription)", type: .error)
        return
    }
} else {
    // Legacy fallback loop (existing code)
    let availableProviders = Self.resolveProviders()
    guard !availableProviders.isEmpty else {
        postMessage(content: "No API keys configured — waiting for human setup", type: .status)
        return
    }
    // ... keep existing loop as-is for backward compatibility
}
```

Note: The implementer should keep the existing loop as the `else` branch so the feature can be toggled. Once validated, the legacy branch can be removed in a follow-up.

- [ ] **Step 3: Refactor decompose() similarly**

Apply the same pattern to the decompose loop at lines 479-510. Use `stepType: .analysis` and `skipQualityGate: true` (decomposition is structural).

- [ ] **Step 4: Refactor step execution to use FallbackChainExecutor**

This is the most impactful change. Replace the `providerLoop` at lines 680-940 with a call to `fallbackExecutor.execute()` that uses:
- `stepType` from the step's classification (if available via ModelRouter)
- `preferred` provider from the step's assigned provider/model
- `skipQualityGate: false` — this is where quality gating matters most

The existing verification gate (lines 880-936) stays as-is — it runs after FallbackChainExecutor returns. The verification gate is a separate concern (structural/content check of artifacts) vs. the quality gate (is the LLM response itself adequate).

- [ ] **Step 5: Wire fallbackExecutor into AgentPipeline from AgentScheduler**

In the code that creates `AgentPipeline` instances (likely in `AgentScheduler`), set:

```swift
pipeline.fallbackExecutor = modelRouter?.fallbackExecutor
```

- [ ] **Step 6: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5
```

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: refactor AgentPipeline to use FallbackChainExecutor for all LLM calls"
```

---

## Verification

1. `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build`
2. Open app → Dashboard → verify Model Router card appears with provider dots
3. Create a task → run it → verify in Console.app logs:
   - `[FallbackChain]` logs showing provider selection
   - `[QualityGate]` logs showing grading results
   - `[ProviderHealth]` logs showing state transitions
   - `[ModelLearning]` logs showing outcome recording
4. With one provider's API key removed → verify fallback to next provider
5. Check `~/Library/Application Support/Gus/model-skills.json` → verify enriched fields appear
6. Kill a provider mid-task (e.g., disconnect network) → verify health tracker marks it degraded/dead
7. Verify dashboard card shows correct today's stats after running a few tasks
