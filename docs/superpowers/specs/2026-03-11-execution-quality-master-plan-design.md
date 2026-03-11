# GUS Execution Quality & UX Master Plan — Design Spec

**Date:** 2026-03-11
**Status:** Approved
**Priority:** Critical — addresses core execution quality failures and major UX gaps

---

## Problem Statement

GUS pipeline execution produces unreliable results: corrupt images pass as "completed," wrong content gets downloaded, deliverables go missing, and the AI generates scripts but doesn't run them. Meanwhile, the UI hides what's happening during execution, switches away from dev output on completion, shows incorrect token counts, and asks unnecessary questions during intake. The user has no visibility into which AI model is doing what, and no way to learn from past interactions.

---

## Section 1: Execution Quality Foundation

### 1A. Gemini Token Parsing Fix

**Problem:** Gemini shows 0 tokens / $0.00 in stats.

**Root cause:** `APIProviderExecutor.parseGeminiResponse` looks for `usageMetadata.promptTokenCount` / `candidatesTokenCount`. The Gemini flash models may return these as 0 or under alternative key names.

**Fix:**
- Check both camelCase and snake_case key variants in the JSON response
- If all token fields are 0 but content was returned, estimate from response length (~4 chars/token)
- Log a warning when token counts are 0 for diagnostics

### 1B. ModelRouter + Ollama Reliability

**Problem:** ModelRouter appears to only use Gemini. Ollama may not be running/available, causing silent failures.

**Design:**
- **Ollama health check on app launch:** `OllamaService` pings `GET /api/tags` on startup and every 5 minutes. Sets `ollamaAvailable: Bool` flag. Caches available model list.
- **ModelRouter works without Ollama:** Falls back to heuristic routing (Gemini for lightweight/quick tasks, Claude for complex/multi-step tasks) when Ollama classification isn't available.
- **StepVerifier works without Ollama:** Structural checks (magic bytes, file existence, HTML detection, exit codes) always run regardless of Ollama status. LLM content verification is a bonus layer.
- **Provider health indicator:** Small status dot in the UI showing provider availability. Green = all reachable, yellow = some down, red = none.

### 1C. Verification Must Actually Run

**Problem:** StepVerifier only gets created when `ollamaService` exists. No Ollama = no verification at all.

**Design:**
- **Decouple StepVerifier from Ollama:** Create StepVerifier unconditionally in AgentScheduler. Pass ollamaService as optional. Structural checks always run.
- **Mandatory deliverable check:** After all steps complete, before marking task done, iterate `TaskSpec.deliverables` and verify each exists on disk (files, folders). This catches "I said I made it but didn't" failures.
- **Retry on different provider:** When verification fails and retry is needed, prefer a different provider for the retry attempt (if available). Avoids the same model making the same mistake.
- **Never mark task complete if verification fails:** Currently the pipeline can mark steps complete even with failed verification. Fix: failed verification = step stays incomplete.

---

## Section 2: Preference Learning System

### 2A. Global Preference Store

New SwiftData model: `UserPreference`

| Property | Type | Description |
|----------|------|-------------|
| id | UUID | Primary key |
| category | String | e.g., "file_naming", "image_format", "output_location" |
| key | String | e.g., "cares_about_image_format" |
| value | String | e.g., "false" |
| confidence | Double | 0.0–1.0, increases with confirming observations |
| source | String | e.g., "inferred from 3 'I don't care' answers" |
| projectID | UUID? | nil = global, set = project-specific |
| lastObservedAt | Date | When last confirmed |
| createdAt | Date | When first observed |

### 2B. Preference Inference Engine

Post-task Q&A analysis:
- Detect "I don't care" / "whatever" / "doesn't matter" patterns → infer low preference for that question category
- Same question type answered same way 2+ times → confidence > 0.7 → auto-fill in future
- Project-specific answers stored with projectID
- Categories: file_naming, image_format, file_location, communication_style, detail_level, output_format

### 2C. Periodic Review

- Weekly (or when preferences exceed 10 unreviewed) surface a "What I've learned about you" card
- Shows in Morning Review inbox (when built) or as a system message in the main view
- User can confirm, edit, or delete any preference
- Confirmed preferences get confidence = 1.0

### 2D. Question Quality Filter

Harden IntakeEngine prompt rules:
- "Never ask about file naming conventions unless explicitly mentioned in the task"
- "Never ask about file format unless the task specifically requires a particular format"
- "If any competent person would know the answer, don't ask — just decide"
- "Limit to questions that genuinely change the execution plan"
- "If the user has previously expressed low preference for a topic (see USER PREFERENCES), skip it entirely"

Add `USER PREFERENCES` section to the IntakeEngine prompt template containing high-confidence preferences.

---

## Section 3: Unified Execution View

### 3A. One View, One Thread

**Delete:** `ActivityStreamView.swift`, `CompletedTaskDetailView.swift`

**Merge into:** `TaskChatView.swift` — the single view for the entire task lifecycle.

Pipeline execution messages stream directly into the TaskMessage-backed chat thread. The PipelineObserver callbacks create TaskMessage records instead of ActivityLogEntry items. The user sees messages flow in real-time during execution, and they're all still there when the task completes. No view switching.

### 3B. Dev Toggle as Filter

- Dev toggle button in the chat toolbar (defaults to ON per user preference)
- **Dev OFF:** Shows milestones, step completions, errors, questions, plan, verification results
- **Dev ON:** Also shows API call details (provider, model, tokens, duration), command outputs, routing decisions, raw response previews
- New property on TaskMessage: `isDev: Bool = false`
- Chat view filters messages based on toggle state

### 3C. Per-Model Stats Bar

Stats bar at bottom of chat showing:
- Total tokens, total cost, total duration
- Expandable per-model breakdown when tapped:
  - Provider logo + model name + input/output tokens + cost
  - e.g., "Gemini (gemini-2.5-flash): 506 in / 159 out, $0.0001"
  - e.g., "Ollama (llama3.2): 1200 in / 800 out, $0.00"

### 3D. Completion as Message

When pipeline finishes:
- Post a `.summary` message with execution summary and deliverables checklist
- No full-screen "Task Complete!" takeover
- "Start New Task" button stays in the toolbar
- Chat thread remains fully scrollable with all history

### 3E. Export Buttons

Two buttons in chat toolbar:
- **Copy to Clipboard:** Copies the full chat thread as formatted markdown text
- **Export JSON:** Downloads the complete execution log as JSON (all messages, tokens, timings, provider info, step details)

---

## Section 4: Chat Input + Text Selection

### 4A. Expandable Text Input

Replace `TextField("Reply...", text:)` with a `TextField` using `axis: .vertical`:
- Starts at 1 line height
- Grows line-by-line with content
- Max 8 visible lines, then scrolls internally
- Uses `.lineLimit(1...8)` (macOS 15+ native support)

### 4B. Selectable Content Fix

Ensure all text in the chat thread is selectable:
- All `Text()` views use `.textSelection(.enabled)` (already done in ChatMessageView)
- If `List` container interferes with text selection, switch to `ScrollView + LazyVStack`
- Verify plan message and header content are selectable

### 4C. Q&A Display as Project Brief

After intake Q&A completes, post a "Project Brief" message (type `.plan`) showing:
- Original prompt
- Key decisions from Q&A (summarized, not raw question/answer pairs)
- Deliverables and success criteria
- Expandable "Show full Q&A" section revealing each question + answer pair

---

## Section 5: Token/Cost Tracking + Model Observability

### 5A. Gemini Token Parsing (see 1A)

Covered in Section 1.

### 5B. Per-Model Token Breakdown

- Group `TokenUsageRecord` by `providerRaw + model`
- Display in expandable stats section
- Each row: provider logo, model name, input/output tokens, estimated cost

### 5C. Ollama Health Check (see 1B)

Covered in Section 1.

### 5D. Runtime Provider Logging

Every API call creates a dev-level TaskMessage showing:
- Provider logo + model name
- Input/output token counts
- Duration in ms
- Cost estimate
- Truncated response preview (first 200 chars)

Replaces the current `ActivityLogEntry` system with `TaskMessage` records.

---

## Implementation Order

1. **Gemini token fix + Ollama health check** (quick wins, enables debugging everything else)
2. **Decouple StepVerifier from Ollama** (structural verification always runs)
3. **Mandatory deliverable check** (catches the "said I did it but didn't" problem)
4. **TaskMessage isDev property + dev message creation** (bridge PipelineObserver → TaskMessage)
5. **Unified view: merge ActivityStreamView into TaskChatView** (biggest change)
6. **Expandable text input + selectable content fixes** (quick UX wins)
7. **Preference learning model + inference engine** (new system)
8. **IntakeEngine prompt hardening + preference integration** (uses new system)
9. **Per-model stats bar + export buttons** (polish)
10. **Question quality filter + periodic preference review** (refinement)

---

## Out of Scope

- Morning Review inbox (Phase 3 roadmap item — will benefit from these changes)
- Calendar-aware scheduling
- True idle detection
- Multi-agent parallel execution
