# Smart Model Router Design

## Goal

Enhance the existing ModelRouter and APIProviderExecutor to add auto-fallback chains, quality-gated routing with retry-before-escalate, provider health tracking, automatic learning from outcomes, and a dashboard card — turning GUS's LLM routing from static assignment into an adaptive, self-improving system.

## Architecture

Enhance existing infrastructure (ModelRouter, APIProviderExecutor, CircuitBreaker, TokenUsageRecord) rather than rewrite. Four new classes (FallbackChainExecutor, QualityGate, ProviderHealthTracker, ModelLearningService) plug into the existing call path. The flow becomes: ModelRouter selects provider → FallbackChainExecutor manages the attempt chain → QualityGate grades each response → ProviderHealthTracker updates health → ModelLearningService records outcomes for future routing decisions.

## Tech Stack

- Swift 6, SwiftUI, SwiftData (existing stack)
- No new dependencies
- Existing: APIProviderExecutor, ModelRouter, CircuitBreaker, TokenUsageRecord, OllamaService

---

## Section 1: Auto-Fallback Chains

### What It Does

When a provider fails (network error, rate limit, timeout), automatically try the next provider in an ordered chain instead of failing the entire pipeline step.

### Where It Lives

New `FallbackChainExecutor` class that wraps `APIProviderExecutor`. Called by `ModelRouter` instead of calling `APIProviderExecutor` directly.

### Fallback Chain Order

```
Preferred provider (from ModelRouter selection)
  → retry same provider once (for transient: 429, 503) with 2s delay
  → next provider in tier
  → cross-tier escalation (local → cloudCheap → cloudPremium)
```

### Provider Tiers

| Tier | Providers | Cost |
|------|-----------|------|
| `.local` | Ollama (any pulled model) | Free |
| `.cloudCheap` | Gemini | ~$0.001/1K tokens |
| `.cloudPremium` | OpenAI, Grok, Claude | ~$0.01-0.06/1K tokens |

### Chain Construction

`FallbackChainExecutor.buildChain(preferred:stepType:)` returns an ordered `[LLMProvider]`:
1. Start with the preferred provider (from ModelRouter)
2. Add same-tier alternatives (sorted by health score)
3. Add next-tier-up alternatives (sorted by quality score for this step type)
4. Filter out providers with no API key configured
5. Filter out `.dead` providers (from ProviderHealthTracker)

### Retry Logic

- Transient errors (HTTP 429, 503, network timeout): retry same provider once after 2s delay
- Hard errors (HTTP 400, 401, 403, model not found): skip to next provider immediately
- Provider returns response but quality fails: handled by QualityGate (Section 2), not here

### Integration Point

`AgentPipeline` calls `ModelRouter.execute(prompt:stepType:)` which now delegates to `FallbackChainExecutor` instead of calling `APIProviderExecutor` directly. The pipeline doesn't know about fallback — it just gets a response or a final error.

---

## Section 2: Quality-Gated Routing

### What It Does

Grades every LLM response immediately after receiving it. If quality is poor, retries with the same model using enhanced prompting before escalating to a different model. Tracks whether better prompting helped (learning signal).

### The Flow

```
Provider returns response
  → QualityGate.grade(response, stepType, originalPrompt)
      → PASS: return response, log success
      → FAIL:
          1. Retry SAME model with enhanced prompt
             (prepend: "Be more precise. Previous attempt issue: {reason}")
          2. Log whether retry improved quality (learning signal)
          → PASS: return response, flag "needed-retry" in TokenUsageRecord
          → MARGINAL: check if "close enough" for task type
              (simple tasks: lower bar; code tasks: higher bar)
              → Accept with warning, OR
          → FAIL: escalate to next model in fallback chain
              (carry quality feedback as context for next model)
```

### Quality Criteria by Step Type

| Step Type | Quality Criteria |
|-----------|-----------------|
| `code` | Addresses the ask, no hallucinated APIs, syntactically plausible |
| `writing` | Coherent, appropriate tone, answers the question |
| `analysis` | Has evidence/reasoning, not just assertions |
| `simple` | Responsive to prompt, not off-topic |
| `data` | Structured correctly, values plausible |

### Grade Enum

```swift
enum QualityGrade: String, Codable, Sendable {
    case pass
    case marginal
    case fail
}

struct QualityAssessment: Sendable {
    let grade: QualityGrade
    let reason: String
    let stepType: StepType
}
```

### Self-Eval Approach

The quality gate uses the **same model** for grading (not a separate judge). This keeps it cheap and fast. The grading call is lightweight (~100 tokens) — a structured prompt asking "does this response adequately address the request?" with the step-type-specific criteria.

For code tasks specifically, a non-LLM syntax/structure check can supplement the self-eval (e.g., checking for balanced braces, presence of function signatures when asked to write a function).

### Marginal Acceptance Thresholds

- `simple`: Accept marginal (low stakes)
- `writing`: Accept marginal with warning
- `data`: Accept marginal with warning
- `analysis`: Reject marginal (escalate)
- `code`: Reject marginal (escalate)

### Where It Lives

New `QualityGate` class called by `FallbackChainExecutor` after every successful `APIProviderExecutor.execute()` call. Not inside the executor — the executor stays as a dumb HTTP dispatcher.

### Learning Signal

Every quality assessment is logged:
- `model`, `stepType`, `grade`, `didRetry`, `retryImproved` (Bool)
- Fed to `ModelLearningService` (Section 4) to build coachability scores

---

## Section 3: Provider Health Tracking

### What It Does

Tracks real-time health per provider so the fallback chain skips known-dead providers instead of wasting time and tokens.

### Where It Lives

New `ProviderHealthTracker` class. Enhances existing `CircuitBreaker` concept with richer state.

### Sliding Window Stats

Last 20 calls per provider:
- Success rate
- Average latency (ms)
- Average cost per call

### State Machine

```
.healthy → .degraded (>30% failures) → .dead (>70% failures or 3 consecutive timeouts)
.dead → .healthy (after cooldown probe succeeds)
.degraded → .healthy (success rate recovers above 80%)
```

### Cooldown Probes

When a provider is `.dead`, send one cheap probe call every 60 seconds (a minimal prompt like "respond with OK"). If it passes, flip back to `.healthy`. No flood of retries.

### How Fallback Uses It

- `.dead` providers: skipped entirely in fallback chain
- `.degraded` providers: tried but with shorter timeout (15s instead of 60s)
- `.healthy` providers: full timeout (60s)

### Storage

In-memory only (resets on app restart). Health is transient state, not historical data. The existing `TokenUsageRecord` already captures the historical view.

---

## Section 4: Automatic Learning from Outcomes

### What It Does

Builds a model of which providers handle which task types best, learning from every call's quality grade and retry outcome. Feeds back into ModelRouter's provider selection.

### Enhances Existing

`ModelRouter.recordOutcome()` already saves skill ratings to `~/.gus/model-skills.json`. We extend this with richer signals from the quality gate.

### New Signals Recorded

Per model × step type:
- `qualityScore` (0.0–1.0): Running average of quality grades (pass=1.0, marginal=0.5, fail=0.0)
- `coachabilityScore` (0.0–1.0): Rate at which retries with better prompting improve quality
- `retryImproveRate` (0.0–1.0): Fraction of retries that went from fail→pass
- `avgCostPerToken` (Float): Average cost for comparison

### Coachability

Models with high coachability (>0.6) get more retry attempts before escalation. Models with low coachability (<0.3) escalate faster — retrying them wastes tokens.

### Cost-Quality Pareto Ranking

For each step type, rank available models by `qualityScore / costPerToken`. Local models that pass quality gates for simple tasks float to the top automatically. This is how "local models as first-class citizens" works without manual config.

### No Manual Config

The system starts with sensible defaults:
- Cloud premium for code and analysis
- Cloud cheap for writing and data
- Local for simple tasks

Then adjusts based on observed outcomes. Users never touch model assignments — they just configure which API keys are available and which Ollama models are pulled.

### Storage

Extends existing `~/.gus/model-skills.json` with new fields. Same file, richer data structure.

---

## Section 5: Dashboard Card

### What It Does

Shows routing health and stats in the existing Dashboard — not a new tab.

### Card Contents

1. **Provider health dots** — green/yellow/red per configured provider
2. **Today's routing stats** — calls by tier (local/cheap/premium), total cost, retry rate
3. **Top 3 model-task pairings** — by quality score (what's working best)
4. **Active events** — any current fallback or degradation ("Gemini degraded, routing to OpenAI")

### Where It Lives

New `ModelRouterDashboardCard` view added to existing `DashboardView`. Reads from `ProviderHealthTracker` (live health) and `TokenUsageRecord` (today's stats via SwiftData query).

### Design

Small, informational, read-only. Follows existing dashboard card pattern. No interaction needed — pure observability.

---

## File Structure

### Create

| File | Responsibility |
|------|---------------|
| `Gus/Services/FallbackChainExecutor.swift` | Ordered provider chain, retry logic, delegates to APIProviderExecutor |
| `Gus/Services/QualityGate.swift` | Response grading, retry-with-better-prompt, marginal acceptance |
| `Gus/Services/ProviderHealthTracker.swift` | Per-provider health state machine, sliding window stats, cooldown probes |
| `Gus/Services/ModelLearningService.swift` | Outcome recording, coachability/quality scores, Pareto ranking, file I/O |
| `Gus/Views/Components/ModelRouterDashboardCard.swift` | Dashboard card view |

### Modify

| File | Changes |
|------|---------|
| `Gus/Services/ModelRouter.swift` | Route through FallbackChainExecutor instead of direct APIProviderExecutor calls; use ModelLearningService for provider selection |
| `Gus/Services/APIProviderExecutor.swift` | No changes — stays as dumb HTTP dispatcher |
| `Gus/Models/TokenUsageRecord.swift` | Add `qualityGrade`, `didRetry`, `retryImproved` fields |
| `Gus/Views/MainWindow/DashboardView.swift` | Add ModelRouterDashboardCard |
| `Gus/GusApp.swift` | Create and wire new services |

---

## Fallback Behavior

| Scenario | Behavior |
|----------|----------|
| All providers dead | Return final error with list of what was tried |
| No API keys configured | Use local-only if Ollama available, else error |
| Quality gate: model grades own output too high | Accepted risk — code tasks get supplemental non-LLM checks |
| Learning data missing (first run) | Use hardcoded defaults, learn from first calls |
| model-skills.json corrupted | Reset to defaults, log warning |
| Quality gate call itself fails | Skip grading, accept response as-is, log warning |
| Probe call on dead provider fails | Stay dead, try again in 60s |
