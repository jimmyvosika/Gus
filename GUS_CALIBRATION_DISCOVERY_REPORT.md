# GUS Calibration Discovery Report

This document is **source-of-truth from the codebase** as of the report date. Claims are tagged **confirmed in code**, **inferred from code**, or **not found**.

---

## 1. Executive Verdict

**Confirmed in code:** Gus has a **real, implemented calibration and evaluation surface**, not only stubs. The primary named subsystem is **role calibration**: `RoleCalibrationEngine` runs a battery of prompts against **Ollama** models per `AgentRole`, scores outputs with a **Claude (Anthropic) API** rubric judge (`JudgePanel` + `callClaudeJudge`), persists per-response and per-evaluation rows, and rebuilds **`CalibrationMatrix`** aggregates. A separate track is **personality calibration**: `PersonalityCalibrationEngine` runs an N×M matrix via `ModelRouter.execute`, persists **`CalibrationScore`** rows to **`personality-calibration.json`**, and feeds **`PersonalityRegistry.setBestModel`**. **Adjacent (not “calibration” by name)** but tightly related: **`RefinementEvaluator`** + **`StepVerifier`** + **`QualityGate`** + **`ModelLearningService`** + **`OutcomeTracker`** implement step-level verification, confidence, learning, and outcome blending into the matrix.

**Inferred from code:** **`CalibratedModelSelector.selectModel`** and **`shouldEscalateToCloud`** exist but have **no production call sites** outside their defining type; **`calibratedConfidence`** is **used** from `AgentPipeline.runRefinementLoop` to populate `AgentStep.calibratedConfidence`.

**Not found:** No **`OpenClaw`** provider or integration in app code; **`LLMProvider`** lists `claude`, `claudeCode`, `ollama`, `bitnet`, `openai`, `gemini`, `grok` only.

---

## 2. Concrete Files Inspected

### Models
- `Gus/Models/CalibrationMatrix.swift`
- `Gus/Models/CalibrationRun.swift`
- `Gus/Models/CalibrationEvaluation.swift`
- `Gus/Models/CalibrationResponse.swift`
- `Gus/Models/CalibrationTestPrompt.swift`
- `Gus/Models/CalibrationScore.swift`
- `Gus/Models/OutcomeRecord.swift`
- `Gus/Models/TokenUsageRecord.swift`
- `Gus/Models/AgentStep.swift`
- `Gus/Models/StepEvidence.swift`
- `Gus/Models/AuditEvent.swift`
- `Gus/Models/AuditEventKind.swift`
- `Gus/Models/PolicyAuditEntry.swift`
- `Gus/Models/Enums.swift` (`LLMProvider`, related)
- `Gus/Models/SkillPackageManifest.swift` (`TestPromptCodable`)

### Services
- `Gus/Services/RoleCalibrationEngine.swift`
- `Gus/Services/PersonalityCalibrationEngine.swift`
- `Gus/Services/CalibrationTestBattery.swift`
- `Gus/Services/JudgePanel.swift`
- `Gus/Services/CalibratedModelSelector.swift`
- `Gus/Services/RefinementEvaluator.swift`
- `Gus/Services/ScoreNormalization.swift`
- `Gus/Services/ModelLearningService.swift`
- `Gus/Services/ModelRouter.swift`
- `Gus/Services/FallbackChainExecutor.swift`
- `Gus/Services/APIProviderExecutor.swift`
- `Gus/Services/QualityGate.swift`
- `Gus/Services/ProviderHealthTracker.swift`
- `Gus/Services/StepVerifier.swift`
- `Gus/Services/AgentPipeline.swift`
- `Gus/Services/PolicyEngine.swift`
- `Gus/Services/OutcomeTracker.swift`
- `Gus/Services/AuditLedgerService.swift`
- `Gus/Services/APIRouter.swift`
- `Gus/Services/CostTrendingService.swift`
- `Gus/Services/ModelSkillsFileCodec.swift`
- `Gus/Services/SkillPackageService.swift`
- `Gus/Services/ProjectConfigService.swift`
- `Gus/Services/LLMExtractionService.swift`
- `Gus/Services/Cognitive/ModelOrchestrator.swift`
- `Gus/Services/ProjectIntelService.swift`
- `Gus/GusApp.swift`

### Views / ViewModels
- `Gus/Views/Settings/CalibrationSettingsPane.swift`
- `Gus/Views/Settings/CostDashboardPane.swift`
- `Gus/Views/Components/ModelRouterDashboardCard.swift`
- `Gus/ViewModels/TaskChatViewModel.swift`
- `Gus/Views/TaskIntake/TaskSpecReviewCard.swift`
- `Gus/ViewModels/AutopilotViewModel.swift` (trust pattern JSON export)

### Tests
- `GusTests/RoleCalibrationTests.swift`
- `GusTests/CalibratedModelSelectorTests.swift`
- `GusTests/ConfidencePipelineTests.swift`
- `GusTests/ScoreNormalizationTests.swift`
- `GusTests/ModelSkillsFileCodecTests.swift`
- `GusTests/OutcomeTrackerTests.swift` (listed in repo; referenced by naming in plan)

### Docs (roadmap / design — not runtime truth)
- `docs/superpowers/specs/2026-03-18-local-models-and-calibration-ux-design.md`
- `docs/superpowers/specs/2026-03-17-iterative-refinement-loop-design.md`
- `docs/superpowers/specs/2026-03-17-evidence-based-step-completion-design.md`
- `docs/superpowers/specs/2026-03-11-smart-model-router-design.md`
- `docs/superpowers/specs/2026-03-13-multi-agent-council-design.md`
- `docs/research/2026-03-09-competitive-research.md` (mentions OpenClaw in research text only)

---

## 3. What Exists Today

### Role calibration (AgentRole × Ollama model × prompts)
**Confirmed in code:** `RoleCalibrationEngine` (actor) in `RoleCalibrationEngine.swift`:
- Entry points: `runCalibrationIfIdle`, `runCalibrationThrowing`, `runCalibration`, `pauseCalibration`, `cancelCalibration`, `rebuildCalibrationMatrix`.
- Loads prompts via `CalibrationTestBattery.fetchPromptSnapshots(mode:projectScope:)`.
- Generates candidate responses with `OllamaService.generate` and role system prompts from `AgentRole` snapshots.
- If `claudeAPIKey` is set, scores via `evaluateResponse` → `callClaudeJudge` (Anthropic Messages API, fixed model id `claude-haiku-4-5-20251001`).
- Persists `CalibrationRun`, `CalibrationResponse`, `CalibrationEvaluation`; rebuilds `CalibrationMatrix`.
- Records audit kinds via `AuditLedgerService` (e.g. `calibrationStarted`, `calibrationPairCompleted`, `calibrationCompleted`, `matrixRebuilt`) — see `AuditEventKind`.

**Inferred from code:** `JudgePanel.selectJudges` returns Ollama model names for logging/progress labeling; **actual rubric scoring for role calibration uses Claude only** when the key is present (comments and `callClaudeJudge`).

### Personality calibration (personality × model)
**Confirmed in code:** `PersonalityCalibrationEngine` in `PersonalityCalibrationEngine.swift`:
- `calibrateAll()` loops personalities × models; `calibratePair` uses `ModelRouter.execute` for generation and judging.
- Judge preference order: Claude, OpenAI, Grok, Gemini, then local (`pickJudgeModel`).
- Scores 1–10 via JSON (`parseJudgeScore`); persists `[CalibrationScore]` to `~/Library/Application Support/GUS/personality-calibration.json`.
- `bestModel(for:availableModels:)` filters `score >= 5`; `updateBestModelIDs` calls `personalityRegistry.setBestModel`.

### Matrix-backed selection and step confidence
**Confirmed in code:** `CalibratedModelSelector` reads `CalibrationMatrix`, implements `selectModel` (filters + utility ranking), `shouldEscalateToCloud`, and `calibratedConfidence` → `CalibrationMatrix.normalizedEffectiveQuality`.
**Confirmed in code:** `AgentPipeline.runRefinementLoop` sets `step.rawConfidence` from `RefinementEvaluator`, then optionally `step.calibratedConfidence` from `calibratedModelSelector.calibratedConfidence(modelID:roleSlug:projectScope:)` using **implement** role slug and project slug.

### Router, quality gate, learning
**Confirmed in code:** `ModelRouter` classifies steps with Ollama JSON, assigns providers, uses `PersonalityCalibrationEngine` when wired, uses `ModelLearningService.qualityScore` / `taskTypeScores` thresholds (`skilledRoutingThreshold` 0.8). `FallbackChainExecutor` chains providers, calls `QualityGate.grade`, `ModelLearningService.recordOutcome`, `ProviderHealthTracker.recordCall`.

### Wiring
**Confirmed in code:** `GusApp.swift` constructs `JudgePanel`, `CalibrationTestBattery`, `RoleCalibrationEngine`, seeds battery, sets Claude key from secrets, `CalibratedModelSelector`, `OutcomeTracker` (with `modelLearningService` bridge), wires `roleCalibrationEngine` / `calibratedModelSelector` / `outcomeTracker` on `AgentScheduler`.

---

## 4. Current Run Types

| Path | Trigger (confirmed / inferred) | Inputs | Outputs recorded |
|------|-------------------------------|--------|------------------|
| **Role calibration run** | **Confirmed:** `CalibrationSettingsPane` “Run / Resume”; **inferred:** `runCalibrationIfIdle` comment mentions `AgentScheduler` night-shift | `CalibrationMode`, selected Ollama model names, active `AgentRole`s, `CalibrationTestPrompt` rows | `CalibrationRun`, `CalibrationResponse`, `CalibrationEvaluation`, `CalibrationMatrix`, `AuditEvent` kinds |
| **Personality calibration** | **Inferred:** UI/personality settings calling `calibrateAll` (engine exposes `@MainActor calibrateAll`) | Enabled personalities, `ModelRouter.availableModels`, static `testPrompt` + judge prompts | `personality-calibration.json`, `PersonalityRegistry` best model IDs |
| **Refinement evaluation** | **Confirmed:** After `StepVerifier` pass/warn on step path in `AgentPipeline` | `step.instruction`, `step.output`, verify role `systemPrompt`, producer `provider:model` | `step.rawConfidence`, `refinementScore`, `evaluatorModelID`, `AuditEventKind.refinementEvaluated`, learning via `ModelRouter.recordOutcome` |
| **StepVerifier** | **Confirmed:** `AgentPipeline` after evidence collection | Evidence entries, command results, optional Ollama content check | Verdict pass/warn/fail, issues; gates whether refinement runs |
| **QualityGate** | **Confirmed:** `FallbackChainExecutor` after API success (unless `skipQualityGate`) | Response text, step type, same provider self-grade | Grades pass/marginal/fail; retries; `ModelLearningService` updates |
| **Outcome aggregation** | **Confirmed:** `OutcomeTracker.aggregateOutcomes` (timer in `GusApp` daily maintenance) | `OutcomeRecord` rows | Updates `CalibrationMatrix.feedbackScore`, `feedbackCount`, `recomputeBlendedScore` |
| **Token / cost records** | **Confirmed:** `AgentPipeline.recordTokenUsage` | Provider usage from `APIProviderExecutor.TokenUsage` | `TokenUsageRecord` in SwiftData |
| **Policy evaluation** | **Confirmed:** `PolicyEngine.evaluate`; HTTP `POST /v1/policy/evaluate` | `PolicyRequest` | `PolicyAuditEntry`; optional `PolicyEngine.adjustForConfidence` on decisions |
| **Cost trending UI** | **Confirmed:** `CostDashboardPane` | Aggregates `TokenUsageRecord` | Display only |
| **Model router dashboard** | **Confirmed:** `ModelRouterDashboardCard` | `ProviderHealthTracker` + today’s `TokenUsageRecord` | Display only |

---

## 5. Prompts / Question Sets / Test Cases

### Centralized role-calibration battery
**Confirmed in code:** `CalibrationTestBattery.makeStaticPrompts()` in `CalibrationTestBattery.swift` — large static set of `CalibrationTestPrompt` factories (domains: `general`, `engineering`, `research`, `business`, `creative`, `negative_constraint`). Seeded by `seedIfNeeded()` into SwiftData if fewer than 10 active prompts.
**Confirmed in code:** Mode filters in `fetchPrompts`: `.standard` excludes `domain == "negative_constraint"`; `.quick` / `.full` / `.projectScoped` use broader sets per switch.

### Rubric judge prompt (role calibration)
**Confirmed in code:** `JudgePanel.buildJudgePrompt(role:)` — fixed rubric text, JSON output schema for dimensions 1–5 and `constraint_violations`, `reasoning`.

### Personality calibration
**Confirmed in code:** `PersonalityCalibrationEngine.testPrompt` (static multi-line string) and `judgeSystemPrompt(for:)` (1–10 JSON `{"score": N, "reason": "..."}`).

### Refinement / verification / quality / extraction
**Confirmed in code:** `RefinementEvaluator.buildEvaluationPrompt` — 0.0–1.0 scale + JSON `score`/`feedback`.
**Confirmed in code:** `StepVerifier.runContentVerification` — JSON `verdict` / `issues`.
**Confirmed in code:** `QualityGate.grade` — JSON `grade` / `reason` with step-type criteria strings.
**Confirmed in code:** `LLMExtractionService.buildSystemPrompt` — meeting action-item JSON schema (`ExtractedItem.confidence` per item).

**Not found:** A single separate “benchmark suite” type or repo-wide **centralized question bank** beyond the above; task-specific prompts live throughout pipeline/intake/email services (out of scope for exhaustive listing here).

---

## 6. Scoring / Ranking / Pass-Fail Logic

### Role calibration composite (0–100)
**Confirmed in code:** `JudgePanel.compositeScore(from:)` — weighted sum of five 1–5 dimensions × 20 → 0–100. Weights: adherence 35%, priority 25%, factual 20%, tone 10%, format 10%.
**Confirmed in code:** Per pair, multiple judge calls: `RoleCalibrationEngine` averages scores where `score >= 0`; parse failures yield sentinel handling in `CalibrationEvaluation` (`judgeParseSuccess`, `compositeScore == -1`).
**Confirmed in code:** `rebuildCalibrationMatrix`: per `(roleSlug, modelID, projectScope)` group — mean/stddev of composites, bootstrap CI (`bootstrapCI` 95%, 500 iterations), rubric dimension means, `constraintPassRate` from `CalibrationResponse.constraintValidations`, avg latency/tokens, `runCount`, `promptCount`.

### Matrix effective score and blending
**Confirmed in code:** `CalibrationMatrix.stalenessDiscount` — 1% per day since `lastCalibrated`, floor 0.7. `effectiveScore = (blendedScore ?? compositeMean) * stalenessDiscount`.
**Confirmed in code:** `recomputeBlendedScore` — requires `feedbackCount >= 10` and `feedbackScore`; `feedbackWeight = min(0.6, feedbackCount/100)`; `blendedScore = weight*feedbackScore + (1-weight)*compositeMean`.

### Outcome signals (0–100 for matrix)
**Confirmed in code:** `OutcomeSignal.qualityScore` — accepted 100, edited 60, ignored 50, corrected 30, reopened 10. `OutcomeTracker.aggregateOutcomes` weighted rolling average into `feedbackScore`.

### CalibratedModelSelector filters and utility
**Confirmed in code:** Filters: `compositeMean >= 30`, `constraintPassRate >= 70` (or nil treated as 100 in penalty), `compositeStddev <= 20`, exclude models, staleness **≤ 90 days** by `lastCalibrated`. Utility: `effectiveScore - uncertainty - latencyPenalty - constraintPenalty + loadedBonus` (see `CalibratedModelSelector.swift`).

### `calibratedConfidence` (0–1)
**Confirmed in code:** `CalibratedModelSelector.calibratedConfidence` returns `CalibrationMatrix.normalizedEffectiveQuality` → `ScoreNormalization.unitIntervalFromPercent100(effectiveScore)`.

### Refinement pass/fail
**Confirmed in code:** `RefinementEvaluator` default threshold **0.7**; `passed = score >= threshold`. Cloud fallback may not exclude producer model (documented warning in code).

### Policy confidence
**Confirmed in code:** `PolicyEngine.confidenceThreshold` static **0.7**; `adjustForConfidence` escalates approve → ask for non-low risk when `effectiveConfidence < threshold`.

### ModelLearningService
**Confirmed in code:** EMA updates: e.g. `qualityScores[stepType] = current*0.7 + sample*0.3`; coachability from retries; `shouldRetryBeforeEscalating` if `coachabilityScore > 0.6`; `paretoRanking(stepType)` = `quality / avgCostPerToken`.

### QualityGate marginal acceptance
**Confirmed in code:** `shouldAcceptMarginal` — simple/writing/data accept marginal; analysis/code do not.

---

## 7. Data Model / Storage

### SwiftData (@Model) — calibration / outcomes / steps / telemetry / audit
**Confirmed in code:**
- **`CalibrationRun`**: mode, timestamps, judge metadata fields, `totalPairs` / `completedPairs`, `status`, `projectScope`, `configSnapshot`.
- **`CalibrationResponse`**: per-run response text (capped), tokens, timing, `constraintValidationsData`.
- **`CalibrationEvaluation`**: rubric fields, `compositeScore`, judge output, parse flag.
- **`CalibrationMatrix`**: aggregates + `feedbackScore` / `blendedScore` / staleness-related effective score fields.
- **`CalibrationTestPrompt`**: prompt store (seeded from battery).
- **`OutcomeRecord`**: task/model/role/signal/weight/aggregation flag.
- **`TokenUsageRecord`**: provider, model, tokens, `estimatedCostCents`, `contextLabel`, `taskID`, `qualityGradeRaw`, retry flags.
- **`AgentStep`**: `rawConfidence`, `calibratedConfidence`, `effectiveConfidence` computed; `evidenceData`; refinement fields.
- **`AuditEvent`**: `kindRaw` + encoded `AuditEventKind` payload.
- **`PolicyAuditEntry`**: tool policy decisions for API `/v1/audit/log`.

### JSON / filesystem (confirmed paths from code)
- **`~/Library/Application Support/GUS/personality-calibration.json`** — `PersonalityCalibrationEngine`.
- **`~/Library/Application Support/Gus/model-skills.json`** — `ModelSkillsFileCodec` / `ModelLearningService` (versioned envelope `{ version, ratings }`).
- **`~/Library/Application Support/GUS/audit-archive-YYYY-MM-DD.json`** — `AuditLedgerService.archiveIfNeeded` when event count exceeds threshold.
- **`<project>/.gus/gus-intel.json`** — `ProjectIntelService`.
- **Skill packages** — `SkillPackageService.skillsDirectory`: `Application Support/Gus/Skills/<name>/` with `skill.json`, `roles/*.json`, optional `test-prompts/*.json`.
- **Project config export** — `ProjectConfigService.configsDirectory` + `project.json` + embedded skill packages.

**Inferred:** Other app JSON paths exist (credentials, email skills, sanity reports) per grep/docs; not all enumerated here.

---

## 8. Provider / Model Execution Paths

**Confirmed in code — `LLMProvider`** (`Enums.swift`): `claude`, `claudeCode`, `ollama`, `bitnet`, `openai`, `gemini`, `grok`. No `OpenClaw`.

| Provider | Primary execution | Notes |
|----------|-------------------|--------|
| **Ollama** | `OllamaService.generate` / `APIProviderExecutor.callOllama` → `http://127.0.0.1:11434/api/generate` | Role calibration generation; router classification; `RefinementEvaluator` prefers local; `StepVerifier` content phase |
| **Anthropic Claude (API)** | Direct `URLSession` in `RoleCalibrationEngine.callClaudeJudge`, `LLMExtractionService.extractViaClaude`, `EmailClassifier` (claude case), etc. | **Not** routed through `APIProviderExecutor` (which throws `unsupportedProvider` for `.claude`) |
| **OpenAI** | `APIProviderExecutor.callOpenAI` | Used via `FallbackChainExecutor` / `ModelRouter.execute` |
| **Gemini** | `APIProviderExecutor.callGemini` | Same |
| **Grok** | `APIProviderExecutor.callGrok` | Same |
| **BitNet** | `APIProviderExecutor.callBitNet` (local conda subprocess) | Same |
| **Claude Code (CLI)** | `ClaudeBinaryResolver` + `AgentScheduler` / processes | `LLMProvider.claudeCode`; distinct from Messages API |

**Confirmed in code — gap:** `FallbackChainExecutor.buildChain` can append `.claude` with API key, but **`APIProviderExecutor.execute` default branch throws for `.claude`** — chain entries for Claude API may fail unless another code path handles them.

**Flow (simplified):** Triggers (UI, scheduler, pipeline, email, calibration) → **`ModelRouter`** / **`ModelOrchestrator`** / direct services → **`FallbackChainExecutor`** or **`OllamaService`** or **direct Anthropic HTTP** → outcomes → **`TokenUsageRecord`**, **`AuditEvent`**, **`ModelLearningService.save`**, **`CalibrationMatrix`**, etc.

---

## 9. Export / Import / Distribution Readiness

**Confirmed in code — exists:**
- **`model-skills.json`**: versioned codec `ModelSkillsFileCodec`; single writer `ModelLearningService`.
- **Skill packages**: `SkillPackageService.exportSkillPackage` / `importSkillPackage` — roles + optional `CalibrationTestPrompt` export as `TestPromptCodable` JSON; `skill.json` manifest.
- **Project config**: `ProjectConfigService.exportProjectConfig` / `importProjectConfig` bundles skill packs + optional MCP JSON.
- **Clipboard JSON**: `TaskChatViewModel.exportChatJSON` (task/messages/steps); `TaskSpecReviewCard.copyPlanJSON` (task spec + Q&A).
- **Trust patterns**: `AutopilotViewModel.exportTrustPatterns` → JSON `Data`.
- **Policy audit**: `GET /v1/audit/log` returns recent `PolicyAuditEntry` rows (not full `AuditEvent` ledger).

**Not found:** Dedicated **“calibration matrix export”** or **downloadable recommendations file** for `CalibrationMatrix` / `CalibrationRun` / raw evaluations as a first-class feature. Closest reuse: **skill package test-prompt export** + **SwiftData models** (would need new export job).

**Inferred from code:** A Krogi “calibration pack” could align with **`ModelSkillsFileCodec` envelope** and/or **`SkillPackageManifest` + test-prompt JSON**, plus a **new** artifact type for matrix rows if desired.

---

## 10. Krogi.ai + Jetson Offload Recommendation

### What maps naturally (confirmed in code)
- **Heavy inference loops:** Ollama generation in `RoleCalibrationEngine`, optional parallel batching on Jetson.
- **Judge calls:** Isolated HTTP to Anthropic in `callClaudeJudge` — could run from worker with secret injection (policy decision outside this repo).
- **Deterministic aggregation:** `rebuildCalibrationMatrix` math and `CalibrationMatrix` fields are well-defined Swift — could be reimplemented on server or **accept worker-submitted rows** and validate in Gus.

### Preferred architecture (one) — **grounded**
**Krogi control plane + Jetson calibration worker; Gus remains source of truth for UX, secrets, and SwiftData.**

1. **Gus (or Krogi API on behalf of user)** enqueues a **CalibrationJob** spec: mode, model list, role set snapshot or ids, battery version / prompt hash (`judgePromptHash`, `batteryVersion` already on `CalibrationRun`).
2. **Jetson worker** runs Ollama inference + optional local pre-checks; **calls the same judge contract** as `JudgePanel.buildJudgePrompt` + JSON parser semantics, or sends raw responses to a **judge service** (Claude) controlled by Krogi.
3. Worker POSTs **append-only results** (responses + evaluations or minimal scored rows) to Krogi; **Gus pulls or imports** into `CalibrationResponse` / `CalibrationEvaluation` / matrix rebuild — reusing `rebuildCalibrationMatrix` logic or shared spec.

**Why:** Minimizes duplication of **prompt battery** (`CalibrationTestBattery`) and **matrix semantics** already in SwiftData; aligns with existing **run/progress** model (`CalibrationRun.completedPairs`); secrets for Claude can stay off Jetson if judge runs in Krogi.

### Three architectures (short)
1. **Worker-heavy:** Jetson runs full loop + judge; Gus only imports final matrix. *Risk: drift from `JudgePanel` / parsing.*
2. **Split judge (recommended above):** Jetson generates; judge + aggregation in trusted tier; Gus stores.
3. **Gus-only remote Ollama:** Gus still orchestrates but `OllamaService` base URL points to Jetson HTTP proxy. *Least new services; still loads Mac CPU/network.*

---

## 11. Gaps / Unknowns

- **Not found:** Production call sites for **`CalibratedModelSelector.selectModel`** / **`shouldEscalateToCloud`** (only definitions).
- **Inferred:** Full list of **UI entry points** for `PersonalityCalibrationEngine.calibrateAll` not traced in this pass.
- **Unknown without runtime trace:** Exact **`AgentScheduler`** invocation of `runCalibrationIfIdle` and frequency.
- **Not found:** **`OpenClaw`** as a Gus provider or executor.
- **Spec vs code:** Design docs describe additional behaviors; **runtime truth** is the Swift files cited above (e.g. evidence “acceptance criteria on steps” — design notes; **verdict** still from `StepVerifier` + refinement).

---

## 12. Top 10 Next-Step Implementation Targets

1. **`Gus/Services/RoleCalibrationEngine.swift`** — job spec, idempotency, remote runner hook, progress API.
2. **`Gus/Services/CalibrationTestBattery.swift`** — version bumps, export hash alignment with worker.
3. **`Gus/Services/JudgePanel.swift`** — shared rubric text / parsing as portable contract (e.g. OpenAPI or JSON schema file).
4. **`Gus/Models/CalibrationRun.swift`** + **`CalibrationResponse`** + **`CalibrationEvaluation`** — import path from worker payloads.
5. **`Gus/Services/CalibratedModelSelector.swift`** — wire `selectModel` into router or remove dead API; document escalation policy.
6. **`Gus/Services/ModelRouter.swift`** + **`FallbackChainExecutor.swift`** — fix or document **`.claude` in chain vs `APIProviderExecutor`** gap.
7. **`Gus/Services/ModelSkillsFileCodec.swift`** + **`ModelLearningService.swift`** — extend envelope for calibration-derived recommendations if needed.
8. **`Gus/Services/SkillPackageService.swift`** — optional pack type for “calibration export” (matrix slice + prompts).
9. **`Gus/Services/APIRouter.swift` / APIServer** — authenticated endpoints for job status and result ingest (pattern exists for policy/workbench).
10. **`Gus/Services/OllamaService.swift`** — configurable base URL / remote Jetson cluster target for generation-only offload.

---

*End of report.*
