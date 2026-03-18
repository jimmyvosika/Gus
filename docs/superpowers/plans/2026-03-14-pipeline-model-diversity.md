# Pipeline Model Diversity & Memory Management

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the agent pipeline use multiple models based on step type, personality calibration, and task complexity — instead of always defaulting to Gemini — and reduce memory usage during task execution.

**Architecture:** Three changes: (1) ModelRouter.bestModel() considers calibration scores and step type when selecting providers, (2) assignProviders() distributes steps across different models instead of giving every medium step to the same provider, (3) FallbackChainExecutor reorders its chain based on step type. Plus memory fixes: truncate stored outputs and use autorelease pools in the pipeline loop.

**Tech Stack:** Swift 6, SwiftData, macOS 15+

---

## Chunk 1: Model Diversity

### Task 1: Make ModelRouter.bestModel() use calibration + step-type preferences

**Files:**
- Modify: `Gus/Services/ModelRouter.swift:331-361` (bestModel method)
- Modify: `Gus/Services/ModelRouter.swift:11-12` (add calibrationEngine property)
- Modify: `Gus/Services/ModelRouter.swift:260-282` (assignProviders to pass personality)

**Root cause:** `bestModel()` for `.medium` complexity always returns `.cloudCheap` first — Gemini is the only `.cloudCheap` provider. No calibration or step-type logic influences the choice.

- [ ] **Step 1: Add calibrationEngine and activePersonalityID properties to ModelRouter**

```swift
// In ModelRouter, after line 21 (sanityChecker property):
var calibrationEngine: PersonalityCalibrationEngine?
var activePersonalityID: String?
```

- [ ] **Step 2: Add step-type-to-provider preference mapping**

```swift
// In ModelRouter, new private method:
/// Returns preferred provider tiers for each step type.
/// Writing/analysis benefit from premium models; code/data can use cheaper ones.
private func preferredTiers(for stepType: StepType) -> [ModelTier] {
    switch stepType {
    case .writing:  return [.cloudPremium, .cloudCheap, .local]
    case .analysis: return [.cloudPremium, .cloudCheap, .local]
    case .code:     return [.cloudPremium, .cloudCheap, .local]
    case .data:     return [.cloudCheap, .local, .cloudPremium]
    case .simple:   return [.cloudCheap, .local, .cloudPremium]
    }
}
```

- [ ] **Step 3: Rewrite bestModel() to check calibration first, then step-type preferences**

Replace the existing `bestModel(for:from:)` method (lines 331-361) with:

```swift
private func bestModel(
    for classification: StepClassification,
    from models: [ModelOption],
    personalityID: String? = nil
) -> ModelOption? {
    // 1. Calibration-aware: if we have scores for this personality, use them
    if let pid = personalityID ?? activePersonalityID,
       let calibration = calibrationEngine,
       let best = calibration.bestModel(for: pid, availableModels: models) {
        logger.info("Calibration pick for \(pid): \(best.provider.rawValue):\(best.model)")
        return best
    }

    // 2. Check learned skill ratings for this task type
    let typeKey = classification.type.rawValue
    let skilled = models.filter { m in
        let key = "\(m.provider.rawValue):\(m.model)"
        return (skillRatings.ratings[key]?.taskTypeScores[typeKey] ?? 0) > 0.8
    }
    if let best = skilled.max(by: { $0.capabilityScore < $1.capabilityScore }) {
        return best
    }

    // 3. Step-type-aware tier preferences (replaces old complexity-only logic)
    let tierOrder = preferredTiers(for: classification.type)

    switch classification.complexity {
    case .low:
        // Try local first for cost savings
        let localModels = models.filter { $0.tier == .local }
        let minScore: Double = (classification.type == .simple || classification.type == .data) ? 0.3 : 0.5
        if let local = localModels.first(where: { $0.capabilityScore >= minScore }) {
            return local
        }
        // Fall through to tier order
        for tier in tierOrder {
            if let match = models.first(where: { $0.tier == tier }) {
                return match
            }
        }
        return models.first

    case .medium:
        // Use step-type tier preferences instead of always cloudCheap
        for tier in tierOrder {
            if let match = models.first(where: { $0.tier == tier }) {
                return match
            }
        }
        return models.max(by: { $0.capabilityScore < $1.capabilityScore })

    case .high:
        return models.first { $0.tier == .cloudPremium }
            ?? models.max(by: { $0.capabilityScore < $1.capabilityScore })
    }
}
```

- [ ] **Step 4: Update assignProviders() to pass personality context**

Update the `assignProviders` method signature and body to accept an optional personalityID:

```swift
func assignProviders(steps: [AgentStep], taskScope: TaskScope, modelContext: ModelContext, personalityID: String? = nil) async {
    // ... existing code ...
    for step in steps {
        let classification = classifications.first { $0.stepNumber == step.stepNumber }
            ?? StepClassification(stepNumber: step.stepNumber, type: .simple, complexity: .medium)

        if let best = bestModel(for: classification, from: models, personalityID: personalityID) {
            // ... rest unchanged ...
        }
    }
    // ... rest unchanged ...
}
```

- [ ] **Step 5: Update the call site in AgentPipeline.run()**

In `AgentPipeline.swift` around line 156, pass the personality ID:

```swift
await router.assignProviders(
    steps: steps, taskScope: scope, modelContext: modelContext,
    personalityID: activePersonality?.id
)
```

- [ ] **Step 6: Build and verify**

Run: `cd /Users/jimmyvosika/Desktop/Cowork/FlowShift && xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/ModelRouter.swift Gus/Services/AgentPipeline.swift
git commit -m "feat(router): calibration-aware + step-type model selection

bestModel() now checks calibration scores first, then learned skill
ratings, then step-type tier preferences. Writing/analysis steps prefer
premium models; data/simple steps prefer cheap. Replaces the old
'always pick cloudCheap for medium' logic that sent everything to Gemini."
```

---

### Task 2: Wire calibration engine into AgentScheduler pipeline creation

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift:1345-1425` (startAgentPipeline)
- Modify: `Gus/Services/AgentScheduler.swift:1300-1343` (resumeAgentPipeline)
- Modify: `Gus/Services/AgentScheduler.swift` (add calibrationEngine property)

**Root cause:** AgentScheduler creates ModelRouter instances for each pipeline but never sets `calibrationEngine` on them. The calibration system only affects CouncilOrchestrator's own `callLLM()`, not the pipeline's step execution.

- [ ] **Step 1: Add calibrationEngine property to AgentScheduler**

After the existing `personalityDiscovery` property:

```swift
var calibrationEngine: PersonalityCalibrationEngine?
```

- [ ] **Step 2: Wire calibrationEngine into startAgentPipeline()**

In `startAgentPipeline(for:)`, after `pipeline.modelRouter?.sanityChecker = sanityChecker` (line ~1359):

```swift
pipeline.modelRouter?.calibrationEngine = calibrationEngine
```

And after the council assigns a personality (line ~1401), also set it on the router:

```swift
pipeline.activePersonality = personality
pipeline.modelRouter?.activePersonalityID = personality.id
```

- [ ] **Step 3: Wire calibrationEngine into resumeAgentPipeline()**

In `resumeAgentPipeline(for:)`, after `pipeline.modelRouter?.sanityChecker = sanityChecker` (line ~1318):

```swift
pipeline.modelRouter?.calibrationEngine = calibrationEngine
```

And after the personality assignment (line ~1329):

```swift
pipeline.modelRouter?.activePersonalityID = personality.id
```

- [ ] **Step 4: Wire calibrationEngine in GusApp.swift**

In `GusApp.swift`, after creating the calibration engine and setting it on council, also set it on the scheduler:

```swift
scheduler.calibrationEngine = calibration
```

- [ ] **Step 5: Build and verify**

Run: `cd /Users/jimmyvosika/Desktop/Cowork/FlowShift && xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/AgentScheduler.swift Gus/GusApp.swift
git commit -m "feat(scheduler): wire calibration engine into pipeline creation

Pipeline's ModelRouter now receives calibrationEngine and personality ID
so step-level model selection uses calibration scores."
```

---

### Task 3: Diversify FallbackChainExecutor ordering by step type

**Files:**
- Modify: `Gus/Services/FallbackChainExecutor.swift:62-109` (buildChain method)

**Root cause:** `buildChain()` always orders providers as Gemini → OpenAI → Grok → Claude regardless of what kind of work is being done. Writing tasks should try premium models first.

- [ ] **Step 1: Add stepType parameter to buildChain()**

```swift
func buildChain(
    preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
    stepType: ModelRouter.StepType = .simple
) -> [ChainEntry] {
    var chain: [ChainEntry] = []
    var seen: Set<String> = []

    // Helper (unchanged)
    func tryAdd(provider: LLMProvider, model: String?, apiKey: String, tier: ModelRouter.ModelTier) {
        // ... same as existing ...
    }

    // 1. Preferred provider first (unchanged)
    if let pref = preferred {
        tryAdd(provider: pref.provider, model: pref.model, apiKey: pref.apiKey,
               tier: Self.tierFor(pref.provider))
    }

    // 2. Order remaining providers by step type
    let providerKeys: [(LLMProvider, KeychainHelper.Key, ModelRouter.ModelTier)] = {
        switch stepType {
        case .writing, .analysis, .code:
            // Premium first for quality-sensitive work
            return [
                (.openai, .openaiAPIKey, .cloudPremium),
                (.grok, .grokAPIKey, .cloudPremium),
                (.gemini, .geminiAPIKey, .cloudCheap),
            ]
        case .data, .simple:
            // Cheap first for cost-sensitive work
            return [
                (.gemini, .geminiAPIKey, .cloudCheap),
                (.openai, .openaiAPIKey, .cloudPremium),
                (.grok, .grokAPIKey, .cloudPremium),
            ]
        }
    }()

    for (provider, keychainKey, tier) in providerKeys {
        if let key = KeychainHelper.load(key: keychainKey), !key.isEmpty {
            tryAdd(provider: provider, model: nil, apiKey: key, tier: tier)
        }
    }

    // Claude (always last — most expensive)
    if let key = KeychainHelper.load(key: .claudeAPIKey), !key.isEmpty {
        tryAdd(provider: .claude, model: nil, apiKey: key, tier: .cloudPremium)
    }

    return chain
}
```

- [ ] **Step 2: Update execute() to pass stepType to buildChain()**

In `execute()` (line 126), change:
```swift
let chain = buildChain(preferred: preferred)
```
to:
```swift
let chain = buildChain(preferred: preferred, stepType: stepType)
```

- [ ] **Step 3: Update AgentPipeline to pass step type through fallback executor**

In `AgentPipeline.swift`, where the smart path calls `executor.execute()` (around line 863), pass the classified step type:

```swift
let classifiedType: ModelRouter.StepType = {
    if let provider = LLMProvider(rawValue: step.providerRaw) { return .simple }
    // Infer from step title/instruction keywords
    let title = step.title.lowercased()
    if title.contains("write") || title.contains("draft") || title.contains("article") { return .writing }
    if title.contains("research") || title.contains("analyze") || title.contains("review") { return .analysis }
    if title.contains("code") || title.contains("implement") || title.contains("build") { return .code }
    if title.contains("data") || title.contains("download") || title.contains("fetch") { return .data }
    return .simple
}()

let callResult = try await executor.execute(
    prompt: enrichedPromptBase,
    stepType: classifiedType,
    preferred: preferred,
    label: "step-\(step.stepNumber)-\(tid.uuidString.prefix(8))"
)
```

- [ ] **Step 4: Build and verify**

Run: `cd /Users/jimmyvosika/Desktop/Cowork/FlowShift && xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/FallbackChainExecutor.swift Gus/Services/AgentPipeline.swift
git commit -m "feat(fallback): reorder provider chain by step type

Writing/analysis/code steps now try premium providers first (OpenAI →
Grok → Gemini). Data/simple steps keep cheap-first ordering. Prevents
all work from defaulting to Gemini."
```

---

## Chunk 2: Memory Management

### Task 4: Reduce memory usage during pipeline execution

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (output truncation + autorelease)
- Modify: `Gus/Models/AgentStep.swift` (add output size cap)

**Root cause:** Full LLM responses (potentially 10K+ chars each) are stored verbatim in `step.output` (SwiftData String field) and `TaskMessage.content`. Multiple steps × multiple pipeline runs accumulate in-memory SwiftData objects with no truncation or release.

- [ ] **Step 1: Add output size constants and truncation helper to AgentPipeline**

Near the top of AgentPipeline, add:

```swift
// MARK: - Memory Constants

/// Max chars to store in step.output (SwiftData). Full output is in artifact files.
private static let maxStepOutputChars = 4000
/// Max chars for a single chat message
private static let maxMessageChars = 3000

/// Truncate text with a "[truncated]" marker if over limit.
private static func truncate(_ text: String, limit: Int) -> String {
    guard text.count > limit else { return text }
    return String(text.prefix(limit)) + "\n\n[… truncated — \(text.count - limit) chars omitted]"
}
```

- [ ] **Step 2: Apply truncation to step.output assignments**

In the smart path (around line 922), change:
```swift
step.output = outputParts.joined(separator: "\n\n")
```
to:
```swift
step.output = Self.truncate(outputParts.joined(separator: "\n\n"), limit: Self.maxStepOutputChars)
```

And the raw fallback (around line 925):
```swift
step.output = callResult.output
```
to:
```swift
step.output = Self.truncate(callResult.output, limit: Self.maxStepOutputChars)
```

Apply the same pattern to the legacy path (around lines 1087 and 1090).

- [ ] **Step 3: Apply truncation to postMessage calls**

In the `postMessage` helper, truncate content:

Find the `postMessage` method and add truncation at the top:

```swift
private func postMessage(content: String, type: TaskMessageType, provider: LLMProvider? = nil, model: String? = nil, stepNumber: Int? = nil, isDev: Bool = false) {
    let safeContent = Self.truncate(content, limit: Self.maxMessageChars)
    // ... rest uses safeContent instead of content ...
}
```

- [ ] **Step 4: Add autoreleasepool around step execution loop**

In `executeSteps()`, wrap the per-step body in an autoreleasepool to release temporary strings between steps. Find the main `for step in steps` loop and wrap:

```swift
for step in steps {
    autoreleasepool {
        // ... existing step execution body ...
    }
}
```

Note: Since the loop body is async, we need a slightly different approach — save the model context after each step to flush SwiftData's change tracking, and nil out large temporaries:

After each step completes (after `try? modelContext.save()`), add:
```swift
// Flush SwiftData change tracking to reduce memory pressure
modelContext.processPendingChanges()
```

- [ ] **Step 5: Cap investigation and decomposition response storage**

In `investigate()`, after parsing the JSON response (around line 426), truncate the summary:
```swift
summary = Self.truncate(json["summary"] as? String ?? result.output, limit: 2000)
```

In `decompose()`, the LLM output is only used for JSON parsing (step creation), so it doesn't need storage truncation — but ensure we don't store the full decompose output as a message. It's already not stored as step output.

- [ ] **Step 6: Build and verify**

Run: `cd /Users/jimmyvosika/Desktop/Cowork/FlowShift && xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "fix(memory): truncate stored outputs + flush SwiftData between steps

Cap step.output at 4K chars and messages at 3K chars. Full content
remains in artifact files on disk. Call processPendingChanges() after
each step to reduce SwiftData memory pressure during long task runs."
```

---

## Summary

After these 4 tasks:

| Before | After |
|--------|-------|
| Every step → Gemini (cloudCheap) | Writing/analysis → premium first; data/simple → cheap first |
| Calibration scores unused in pipeline | Calibration picks best model per personality |
| No step-type awareness | Step type influences both ModelRouter and FallbackChainExecutor |
| Full LLM outputs stored in SwiftData | Capped at 4K/3K chars with truncation markers |
| No memory release between steps | processPendingChanges() flushes after each step |
