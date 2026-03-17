# 5E Iterative Refinement Loop — Design Spec

## Goal

Add a per-step quality refinement loop to GUS's agent pipeline. After a step executes, a different model evaluates the output using the verify-phase role's system prompt and scores it 0.0–1.0. If the score is below threshold, the step re-executes with the evaluator's feedback. The evaluator's final score becomes the step's `rawConfidence`, feeding into PolicyEngine autonomy decisions.

## Key Requirements

1. **Cross-model evaluation:** The evaluator must use a different model than the one that produced the output. Different model families provide independent judgment — Qwen evaluating Gemma's work, not Qwen evaluating Qwen's work.
2. **Role-aware evaluation:** The evaluator uses the verify-phase AgentRole's `systemPrompt` (from the StaffingPlan), not a generic prompt. A code output gets evaluated through the code-review lens; a research output through the research-review lens.
3. **Separate refinement budget:** `maxRefinementIterations = 3`, independent of `maxAttempts` (transient failure retries). Rate limit blips don't burn refinement chances.
4. **Confidence integration:** The evaluator's score becomes `rawConfidence` on the step → flows into `effectiveConfidence` → feeds PolicyEngine's `adjustForConfidence()`. A step scoring 0.6 after 3 refinement attempts gets flagged differently than one passing at 0.95 on first try.
5. **Full audit trail:** Each evaluation recorded as `refinementEvaluated` audit event with evaluator model ID, score, attempt number, and producer model ID.

## Architecture

### RefinementEvaluator

A lightweight struct that handles the evaluation LLM call.

```swift
struct RefinementEvaluator: Sendable {
    let roleSystemPrompt: String   // from verify-phase AgentRole
    let roleName: String           // for audit logging

    struct Evaluation: Sendable {
        let score: Double          // 0.0–1.0
        let feedback: String       // specific issues or praise
        let evaluatorModel: String // "provider:model" used for evaluation
        let passed: Bool           // score >= threshold
    }
}
```

**Model selection — "different from the producer":**
- Receives the producer's `provider:model` string and excludes it.
- Prefers a different local model first (producer was Qwen → evaluate with Gemma or Llama). Different model families provide the cross-model benefit without cloud cost.
- Falls back to cloud only if no other local model is available.
- Uses low temperature (0.3) for evaluation consistency.

**Evaluation prompt:**
```
System: {verify role's systemPrompt}

User: Evaluate this output against its requirements.

TASK INSTRUCTION:
{step.instruction}

OUTPUT TO EVALUATE:
{step.output}

Score 0.0-1.0 where:
- 0.0-0.3: Fundamentally wrong, missing key requirements
- 0.4-0.6: Partially meets requirements, significant gaps
- 0.7-0.8: Meets requirements with minor issues
- 0.9-1.0: Excellent, fully meets or exceeds requirements

Output ONLY: {"score": N.N, "feedback": "specific issues or praise"}
```

The role's system prompt does the heavy lifting — a code-review-specialist evaluates code through a code review lens, a research-analyst evaluates research through a rigor lens. The evaluation prompt itself stays generic.

**Response parsing:** JSON parse first, regex fallback `"score"\s*:\s*([\d.]+)` (same pattern as calibration scoring). Default to 0.5 if all parsing fails.

### Refinement Loop Placement

The loop lives inside `executeSteps()`, wrapping the existing per-step execution block. After a step completes and passes existing `StepVerifier` structural checks, the refinement evaluator runs.

**Flow:**
```
Step executes → StepVerifier structural checks (existing) → pass?
  ↓ yes
RefinementEvaluator scores output (different model, verify-role prompt)
  ↓ score >= threshold (0.7)?
    yes → step done, rawConfidence = evaluator score
    no  → refinementAttempt < maxRefinementIterations (3)?
      yes → embed feedback into prompt, re-execute step, loop back
      no  → step done anyway, rawConfidence = last evaluator score
```

**Key behaviors:**
- **Threshold:** 0.7, matching `PolicyEngine.confidenceThreshold`.
- **Feedback embedding:** Appended to the enriched prompt as `REFINEMENT FEEDBACK: {evaluator feedback}`. Same pattern as existing `verificationCorrection`.
- **Skip conditions:** Refinement is skipped when StepVerifier already failed structurally (hard failures like test failures, non-zero exit codes). Those go through the existing retry-with-correction path. Refinement is for output quality, not structural correctness.
- **Skip when no verify role:** If no role is assigned to the verify phase (no StaffingPlan, role not found), refinement is skipped and rawConfidence stays at the LLM's self-reported value.
- **Cost guard:** Each refinement iteration's LLM calls go through existing `costGuard` and `budgetEnforcementService`. Budget exhaustion mid-refinement terminates the loop with the current score.

### AgentStep Model Changes

```swift
// New fields (all with defaults for lightweight migration)
var refinementAttempts: Int = 0           // how many refinement iterations ran
var maxRefinementIterations: Int = 3      // separate from maxAttempts
var evaluatorModelID: String = ""         // "provider:model" that scored this step
var refinementScore: Double = 0.0         // last evaluator score (0.0–1.0)
```

After refinement, `rawConfidence` is set to the evaluator's final score. If no refinement ran, `rawConfidence` retains its existing value (LLM self-reported).

### Audit Event

```swift
case refinementEvaluated(
    stepID: UUID,
    attempt: Int,              // which refinement iteration (1, 2, 3)
    evaluatorModelID: String,  // "ollama:gemma2:9b"
    score: Double,             // 0.0–1.0
    passed: Bool,              // score >= threshold
    producerModelID: String    // what model produced the output
)
```

Recorded after each evaluation call. A step with 3 refinement attempts produces 3 `refinementEvaluated` events — the full refinement trajectory is reconstructable from the audit ledger.

**Discriminator:** `"refinementEvaluated"`

### Confidence Integration

No new infrastructure — the evaluator's score flows through existing systems:

- `rawConfidence` on the step ← evaluator's final score
- `effectiveConfidence` (computed: `calibratedConfidence ?? rawConfidence`) picks it up automatically
- `PolicyEngine.adjustForConfidence()` escalates approve→ask when `effectiveConfidence < 0.7` on medium/high risk
- `stepCompleted` audit event already carries `rawConfidence` — now reflects evaluated quality instead of self-assessment

## Files to Create

| File | Purpose |
|------|---------|
| `Gus/Services/RefinementEvaluator.swift` | Evaluation LLM call + score parsing |

## Files to Modify

| File | Change |
|------|--------|
| `Gus/Models/AgentStep.swift` | Add refinement fields (4 properties) |
| `Gus/Models/AuditEventKind.swift` | Add `refinementEvaluated` case + discriminator |
| `Gus/Services/AgentPipeline.swift` | Refinement loop in `executeSteps()` after StepVerifier |
| `Gus.xcodeproj/project.pbxproj` | Add new file (via xcodegen) |

## Existing Code to Reuse

- `FallbackChainExecutor.execute()` — for the evaluation LLM call
- `AgentPipeline.roleForPhase("verify")` — gets the verify role's system prompt
- `verificationCorrection` pattern — feedback embedding into retry prompt
- `costGuard` / `budgetEnforcementService` — cost tracking for evaluation calls
- `PolicyEngine.confidenceThreshold` (0.7) — reuse as refinement threshold
- `ModelRouter.availableModels()` — for finding a different model than the producer
- JSON + regex score parsing pattern from `PersonalityCalibrationEngine`
