# ShyftBlox Roadmap Features Design

**Date:** 2026-03-07
**Scope:** WhatsApp wiring, Pre-Planning preferences, Multi-AI support, Autopilot integration

## Current State

| Feature | Status | Key Files |
|---------|--------|-----------|
| Autopilot UI (Phase 2) | ~95% done | AutopilotView, PolicyRuleEditor, AuditLogView, AutopilotViewModel, PolicyEngine |
| WhatsApp | ~70% done | WhatsAppService (outbound), MessageParser (inbound), WhatsAppSettingsView |
| Multi-AI | ~30% done | LLMProvider (claude/ollama), LLMExtractionService, ClaudeBinaryResolver |
| Pre-Planning | 0% | Nothing exists |

## Feature 1: WhatsApp Webhook + Wiring

### Problem
Outbound messaging and inbound parsing exist but aren't connected. No webhook endpoint receives messages. Outbound notifications (task complete, errors) aren't called from business logic.

### Design

**Webhook endpoint in APIRouter:**
- `GET /webhook/whatsapp` — Meta verification challenge (returns `hub.challenge` if `hub.verify_token` matches)
- `POST /webhook/whatsapp` — Receive inbound messages
  - Extract message text from Meta's webhook payload JSON
  - Call `MessageParser.parse(text)` to get structured command
  - `.taskAdd` → create ProjectTask, respond with confirmation via WhatsApp
  - `.statusQuery` → fetch status, respond via WhatsApp

**Wire outbound notifications:**
- `OvernightScheduler.checkSessionCompletions()` → `whatsAppService.sendOvernightBatchCompleted()` when batch finishes
- `OvernightScheduler.startQueueEntry()` failure → `whatsAppService.sendPolicyAlert()` with error details

**Files to modify:**
- `Services/APIRouter.swift` — Add webhook routes
- `Services/OvernightScheduler.swift` — Wire outbound notification calls
- `Services/APIServer.swift` — Pass WhatsAppService reference to APIRouter

## Feature 2: Pre-Planning Preferences

### Problem
When tasks are queued for overnight execution, there's no way to specify output preferences (format, special instructions). The agent uses defaults with no user input.

### Design

**New enum `OutputFormat`** in Enums.swift:
```
markdown | pdf | word | plain
```
Each with `.label`, `.fileExtension`, `.icon`.

**New field on `TonightQueueEntry`:**
- `outputFormatRaw: String = "markdown"` with computed `outputFormat: OutputFormat`

**Preferences sheet** (shown when queuing agent tasks):
- Triggered from ProjectTasksView context menu "Run Tonight" → "Claude Code"
- Quick `.sheet()` with:
  - Output format picker (segmented control, 4 options)
  - Notes/instructions field (TextEditor, 3 lines)
  - "Queue It" button / "Use Defaults" link
- If dismissed without choosing → defaults to Markdown

**Prompt integration** in `startQueueEntry()`:
- Prepend to agent prompt: "Output format: {format}. Save files to the working directory."

**Files to modify:**
- `Models/Enums.swift` — Add `OutputFormat` enum
- `Models/TonightQueueEntry.swift` — Add `outputFormatRaw` field
- `Views/MainWindow/ProjectTasksView.swift` — Add preferences sheet on queue action
- `Services/OvernightScheduler.swift` — Prepend format to prompt
- `Views/MainWindow/WorkGraphView.swift` — Show format in TonightQueueEditSheet

## Feature 3: Multi-AI Support

### Problem
Only Claude Code (CLI) is supported for agent execution. User wants to use OpenAI GPT, Google Gemini, and xAI Grok for tasks — especially text generation where CLI file access isn't needed.

### Design

**Expand `LLMProvider` enum:**
- Add: `.openai`, `.gemini`, `.grok`
- Each with `.label`, `.icon`, `.requiresAPIKey`, `.supportsCLI`

**New credential keys in `KeychainHelper`:**
- `openaiAPIKey`, `geminiAPIKey`, `grokAPIKey`

**New `APIProviderExecutor` service:**
```swift
struct APIProviderExecutor {
    static func execute(
        provider: LLMProvider,
        prompt: String,
        model: String?,
        apiKey: String,
        outputPath: String
    ) async throws -> (output: String, exitCode: Int)
}
```
- OpenAI: POST `https://api.openai.com/v1/chat/completions`
- Gemini: POST `https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent`
- Grok: POST `https://api.x.ai/v1/chat/completions` (OpenAI-compatible)
- Write response to `{outputPath}/{label}.{format extension}`

**Execution routing in `OvernightScheduler.startQueueEntry()`:**
- If provider is Claude Code → existing `ClaudeBinaryResolver` + tmux path (full CLI, file access)
- If provider is API-based (OpenAI/Gemini/Grok) → `APIProviderExecutor` (text generation, saves output file)

**New field on `TonightQueueEntry`:**
- `providerRaw: String = "claude-code"` with computed `provider: LLMProvider`

**UI changes:**
- `TonightQueueEditSheet`: Add provider picker (shows only providers with API keys configured)
- `WorkGraphView` LLM Configuration section: Add SecureFields for OpenAI, Gemini, Grok API keys
- Provider icon shown in `tonightQueueRow()`

**API-based execution flow:**
1. Read API key from KeychainHelper
2. Build HTTP request with provider-specific format
3. Send request, stream response
4. Write output to file in working directory
5. Create WorkbenchSession entry for tracking (reuse existing monitoring)

**Files to modify/create:**
- `Models/Enums.swift` — Expand `LLMProvider`
- `Models/TonightQueueEntry.swift` — Add `providerRaw`
- `Utilities/KeychainHelper.swift` — Add new API key cases
- `Services/APIProviderExecutor.swift` — NEW: API-based AI execution
- `Services/OvernightScheduler.swift` — Route to CLI vs API executor
- `Views/MainWindow/WorkGraphView.swift` — API key settings, provider in queue rows
- `Views/MainWindow/WorkGraphView.swift` (TonightQueueEditSheet) — Provider picker

## Implementation Order

1. **Pre-Planning Preferences** (smallest, standalone)
2. **WhatsApp Webhook + Wiring** (mostly wiring existing code)
3. **Multi-AI Support** (largest, builds on pre-planning fields)
4. **Autopilot Integration** (wire notifications, already working)

## Success Criteria

- Queue a task with "PDF" format → agent creates PDF in project folder
- Send WhatsApp message "add write report to True Food" → task appears in queue
- Queue a task with "OpenAI GPT-4o" → API call succeeds, output saved to working directory
- Overnight batch completes → WhatsApp notification received
- All 294+ tests continue to pass
