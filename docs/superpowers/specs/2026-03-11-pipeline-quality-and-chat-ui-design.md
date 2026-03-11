# Pipeline Quality & Chat UI Design

**Date:** 2026-03-11
**Status:** Approved

## Problem

1. ModelRouter is implemented but `assignProviders()` is never called — all tasks default to Gemini
2. Steps are marked complete without verifying output quality (corrupt images, wrong content, failed downloads)
3. Original prompt and plan disappear from chat once messages start flowing
4. Chat UI doesn't show which AI model produced each message

## Design

### 1. ModelRouter Bug Fix

The `assignProviders()` call is missing from `AgentPipeline.run()`. The routing integration between decompose and execute phases didn't persist from the previous session.

**Fix:**
- Add `await modelRouter?.assignProviders(steps:taskScope:modelContext:)` call in `run()` after decompose phase creates steps
- In `executeSteps()`, when `step.provider` is set by the router, use it as the primary provider (current code already checks `step.provider` but it's always nil because assignProviders never ran)
- Ensure Ollama provider is included in the fallback chain (currently only Gemini/OpenAI/Grok are hardcoded)

### 2. Self-Verification Loop

Every step gets a verification pass after execution. Uses a local Ollama model as an independent verifier — the model that did the work is NOT the one checking it.

#### Phase A: Structural Checks (no LLM)
- Downloaded files: magic byte validation (JPEG FF D8, PNG 89 50 4E 47, PDF 25 50 44 46), non-zero size
- Shell commands: exit code != 0 = automatic fail
- Written files: exist on disk, non-empty

#### Phase B: Content Verification (local Ollama)
- Send step instruction + output + artifact metadata to local Ollama model
- Artifact metadata gathered via shell: file sizes (`stat`), image dimensions (`sips -g pixelWidth -g pixelHeight`), file type (`file` command), directory listings
- Prompt template: "Given this task and its output, does the output satisfy the requirements? Respond with JSON: {verdict: pass|warn|fail, issues: [string]}"
- Verifier model: smallest available local Ollama model (fast, cheap)

#### Phase C: Retry Logic
- `fail` verdict: step stays `.running`, corrective instruction built from verifier feedback, re-execute (max 2 retries)
- `warn` verdict: step marked `.completed`, warning posted to chat
- Retries exhausted: step marked `.failed`, question posted to user

#### New Service: `StepVerifier`
- `StepVerifier` class with `ollamaService` dependency
- Method: `verify(step: AgentStep, taskInstruction: String, modelContext: ModelContext) async -> VerificationResult`
- `VerificationResult`: struct with `verdict` (pass/warn/fail), `issues: [String]`, `verifierModel: String`
- Called from `executeSteps()` after each step's output is processed

### 3. Original Prompt as First Message

When `run()` begins execution (after decompose, before executeSteps), post a `.plan` message containing:

1. **Original prompt**: `task.title`
2. **Q&A answers**: from `taskSpec.intakeAnswers` (question + answer pairs)
3. **Decomposed steps**: step number, title, instruction, assigned provider/model, expected deliverables
4. **Success criteria**: from `taskSpec.successCriteria`

This is always the first message in the chat thread. It stays there as you scroll through execution messages.

**Data model additions:**
- `TaskMessageType` gets `.plan` case
- `MessageSender` gets `.system` case

### 4. Chat UI with Provider Attribution

#### Data Model
- `TaskMessage` gets `providerRaw: String = ""` and `modelRaw: String = ""` fields
- `postMessage()` extended to accept optional `provider`/`model` parameters
- During step execution, capture the executing step's provider/model when posting messages

#### LLMProvider Extensions
- `logoImageName: String` — asset catalog name for provider's official logo (28x28 @2x)
- `brandColor: Color` — brand color for each provider

Provider logo assets to bundle:
- `logo-gemini` — Google Gemini sparkle logo
- `logo-claude` — Anthropic Claude logo
- `logo-openai` — OpenAI logo
- `logo-grok` — xAI logo
- `logo-ollama` — Ollama llama logo
- SF Symbol `person.crop.circle.fill` for user
- SF Symbol `gearshape.fill` for system

#### Chat Layout (Hybrid — Option C)
All messages rendered full-width (no left/right iMessage alignment). Each message:

```
[28x28 logo] Provider Name              Step 2 · 2:34 PM
[rounded card with message content                      ]
```

- Provider logo (square, 6pt corner radius) from asset catalog
- Provider name + model as label (e.g., "Gemini 2.5 Flash")
- Step number + timestamp right-aligned
- Message in rounded card, background varies by sender:
  - AI messages: subtle dark card (`#222238` equivalent)
  - User messages: blue-tinted card
  - System messages: neutral gray card
  - Verification messages: border color by verdict (green/orange/red)

#### New Message Types Rendering
- `.plan`: Full-width reference card with sections for prompt, Q&A, steps, criteria. No avatar — uses system gear icon.
- `.verification`: Shows verifier model's logo + name, verdict badge (checkmark/warning/x), issues list if any.

## Files to Modify

### New Files
- `Gus/Services/StepVerifier.swift` — verification logic
- `Assets.xcassets/` — 5 provider logo image assets

### Modified Files
- `Gus/Services/AgentPipeline.swift` — add assignProviders call, verification loop, plan message posting, provider tracking on messages
- `Gus/Models/Enums.swift` — new TaskMessageType cases (.plan, .verification), new MessageSender case (.system), LLMProvider extensions (logoImageName, brandColor)
- `Gus/Models/ProjectTask.swift` or TaskMessage model — add providerRaw/modelRaw fields
- `Gus/Views/Components/ChatMessageView.swift` — complete rewrite for hybrid layout with provider avatars
- `Gus/Views/MainWindow/TaskChatView.swift` — update to use new message rendering
- `Gus/Services/ModelRouter.swift` — no changes needed, already complete
- `project.yml` — add new asset references if needed
