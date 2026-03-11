# Execution Quality & UX Master Plan — Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix execution reliability (verification, token tracking, model routing), unify the execution view into the task chat, add preference learning, and improve chat UX.

**Architecture:** Bottom-up approach — fix foundation issues first (token parsing, Ollama health, verification decoupling), then layer UI changes (unified view, expandable input), then add new systems (preference learning, intake hardening). Each chunk produces working software.

**Tech Stack:** SwiftUI, SwiftData, Swift 6 concurrency, macOS 15+, XcodeGen, Ollama REST API

---

## Chunk 1: Execution Quality Foundation

Fixes token tracking, Ollama reliability, and verification decoupling. After this chunk, the pipeline produces accurate token counts, handles Ollama being unavailable gracefully, and always runs structural verification.

### Task 1: Fix Gemini Token Parsing

**Files:**
- Modify: `Gus/Services/APIProviderExecutor.swift:241-264` (parseGeminiResponse)

- [ ] **Step 1: Fix parseGeminiResponse to check both key formats**

In `Gus/Services/APIProviderExecutor.swift`, replace the `parseGeminiResponse` method:

```swift
    private static func parseGeminiResponse(_ data: Data) throws -> (content: String, usage: TokenUsage) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let firstPart = parts.first,
              let text = firstPart["text"] as? String else {
            throw ExecutionError.unexpectedResponse
        }

        let usage: TokenUsage
        if let meta = json["usageMetadata"] as? [String: Any] {
            // Check both camelCase (newer API) and snake_case (older API) key formats
            let inputTokens = (meta["promptTokenCount"] as? Int)
                ?? (meta["prompt_token_count"] as? Int)
                ?? 0
            let outputTokens = (meta["candidatesTokenCount"] as? Int)
                ?? (meta["candidates_token_count"] as? Int)
                ?? 0
            let totalTokens = (meta["totalTokenCount"] as? Int)
                ?? (meta["total_token_count"] as? Int)
                ?? (inputTokens + outputTokens)

            // If API returned 0 tokens but we got content, estimate from text length
            if totalTokens == 0 && !text.isEmpty {
                let estimatedTotal = max(text.count / 4, 1) // ~4 chars per token rough estimate
                usage = TokenUsage(inputTokens: 0, outputTokens: estimatedTotal, totalTokens: estimatedTotal)
            } else {
                usage = TokenUsage(inputTokens: inputTokens, outputTokens: outputTokens, totalTokens: totalTokens)
            }
        } else {
            // No usage metadata at all — estimate from response
            let estimatedTotal = max(text.count / 4, 1)
            usage = TokenUsage(inputTokens: 0, outputTokens: estimatedTotal, totalTokens: estimatedTotal)
        }

        return (content: text, usage: usage)
    }
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/APIProviderExecutor.swift
git commit -m "fix: Gemini token parsing — check both key formats, estimate when 0"
```

---

### Task 2: Add Ollama Health Check with Periodic Polling

**Files:**
- Modify: `Gus/Services/OllamaService.swift:10-15` (add ollamaAvailable property + periodic check)
- Modify: `Gus/ViewModels/MenuBarViewModel.swift` (trigger periodic health check)

- [ ] **Step 1: Add periodic health check polling in MenuBarViewModel**

In `Gus/Services/OllamaService.swift`, the `checkStatus()` method already exists and sets `isRunning`. No new code needed in OllamaService itself — `isRunning` IS the health flag.

In `Gus/ViewModels/MenuBarViewModel.swift`, add a stored property for the health check task (near line 43, after `private var taskTimerObserver: Any?`):

```swift
    private var ollamaHealthTask: Task<Void, Never>?
```

Then after line 69 (`self.agentScheduler.ollamaService = self.ollamaService`), add:

```swift
// Start Ollama health check — runs on launch and every 5 minutes
self.ollamaHealthTask = Task {
    await self.ollamaService.checkStatus()
    while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(300))
        await self.ollamaService.checkStatus()
    }
}
```

In the `deinit` (or wherever other timers are cancelled), add: `ollamaHealthTask?.cancel()`

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/OllamaService.swift Gus/ViewModels/MenuBarViewModel.swift
git commit -m "feat: periodic Ollama health check every 5 minutes"
```

---

### Task 3: Decouple StepVerifier from Ollama

**Files:**
- Modify: `Gus/Services/StepVerifier.swift` (make ollamaService optional, always run structural checks)
- Modify: `Gus/Services/AgentScheduler.swift` (always create StepVerifier)

- [ ] **Step 1: Make StepVerifier.ollamaService optional**

In `Gus/Services/StepVerifier.swift`, change the initializer and property:

```swift
final class StepVerifier: @unchecked Sendable {
    private let ollamaService: OllamaService?
    private let logger = Logger(subsystem: "com.gus.app", category: "StepVerifier")

    init(ollamaService: OllamaService? = nil) {
        self.ollamaService = ollamaService
    }
```

Note: Do NOT add `@Observable` — the current class doesn't have it and doesn't need it.

In the `verify()` method, replace the Phase B section (lines 41-64, everything after the `hasHardFail` early return). Keep the `hasHardFail` early return block intact (lines 35-39). Replace only the Phase B content verification block:

```swift
        // Phase B: Content verification via local Ollama (if available)
        if let ollama = ollamaService, ollama.isRunning {
            let contentResult = await runContentVerification(
                stepInstruction: stepInstruction,
                stepOutput: stepOutput,
                artifactPaths: artifactPaths,
                structuralIssues: structuralIssues
            )
            issues.append(contentsOf: contentResult.issues)

            // Structural issues override to fail. For LLM-only issues, trust LLM verdict.
            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else {
                verdict = contentResult.verdict
            }

            return VerificationResult(verdict: verdict, issues: issues, verifierModel: contentResult.verifierModel)
        } else {
            // No Ollama — structural checks only
            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else if !issues.isEmpty {
                verdict = .warn
            } else {
                verdict = .pass
            }
            return VerificationResult(verdict: verdict, issues: issues, verifierModel: "structural-only")
        }
```

Also in `runContentVerification()` (line 121): the method accesses `ollamaService` as non-optional (e.g., line 128: `ollamaService.refreshInstalledModels()`). Since we guard `ollama.isRunning` in `verify()` before calling this method, the force-unwrap will be safe. But update line 128 to use optional chaining: `try? await ollamaService?.refreshInstalledModels()` and line 129 to: `guard let verifierModel = ollamaService?.installedModels.min(by: { $0.sizeGB < $1.sizeGB }) else {`

- [ ] **Step 2: Always create StepVerifier in AgentScheduler**

In `Gus/Services/AgentScheduler.swift`, in both `startAgentPipeline()` and `resumeOrStartPipeline()`, change the StepVerifier creation from conditional to unconditional:

Before:
```swift
if let ollama = ollamaService {
    pipeline.modelRouter = ModelRouter(ollamaService: ollama)
    pipeline.stepVerifier = StepVerifier(ollamaService: ollama)
}
```

After:
```swift
if let ollama = ollamaService {
    pipeline.modelRouter = ModelRouter(ollamaService: ollama)
}
// Always create verifier — structural checks work without Ollama
pipeline.stepVerifier = StepVerifier(ollamaService: ollamaService)
```

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/StepVerifier.swift Gus/Services/AgentScheduler.swift
git commit -m "feat: decouple StepVerifier from Ollama — structural checks always run"
```

---

### Task 4: Mandatory Deliverable Check Before Task Completion

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift:990-1060` (deliver method — add deliverable verification)

- [ ] **Step 1: Add deliverable verification to deliver()**

In `Gus/Services/AgentPipeline.swift`, in the `deliver()` method, before the summary message posting (line ~1036), add a deliverable existence check:

```swift
        // 4b. Verify deliverables exist on disk
        var missingDeliverables: [String] = []
        if let spec = task?.taskSpec {
            for deliverable in spec.deliverables {
                // Check if deliverable mentions a folder or file
                let lower = deliverable.lowercased()
                if lower.contains("folder") || lower.contains("directory") {
                    // Extract folder name in quotes or after "named"
                    if let match = deliverable.range(of: "'[^']+'", options: .regularExpression) {
                        let folderName = String(deliverable[match]).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                        // Check if any artifact path contains this folder
                        let folderExists = allArtifacts.contains { $0.contains(folderName) } ||
                            FileManager.default.fileExists(atPath: (task?.project?.localPath ?? "") + "/" + folderName)
                        if !folderExists {
                            missingDeliverables.append(deliverable)
                        }
                    }
                } else if lower.contains("image") || lower.contains("file") || lower.contains("comic") || lower.contains("photo") {
                    // For file-based deliverables, check if any artifacts match
                    if allArtifacts.isEmpty {
                        missingDeliverables.append(deliverable)
                    }
                }
            }
        }

        if !missingDeliverables.isEmpty {
            let warningContent = "⚠️ Some deliverables may be missing:\n" + missingDeliverables.map { "- \($0)" }.joined(separator: "\n")
            postMessage(content: warningContent, type: .verification)

            // Block completion — set task back to inProgress for retry
            task?.progressRaw = TaskProgress.inProgress.rawValue
            try? modelContext.save()
            logger.warning("Deliverable check failed — task not marked complete")
            return  // Do not proceed to awaitingReview
        }
```

Note: This matches the spec's requirement that "missing deliverables should prevent completion." The heuristic matching is intentionally simple for v1 and will improve over time.

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: mandatory deliverable check before task completion"
```

---

### Task 5: Add isDev Property to TaskMessage

**Files:**
- Modify: `Gus/Models/TaskMessage.swift` (add isDev property)
- Modify: `Gus/Services/AgentPipeline.swift` (update postMessage to accept isDev)

- [ ] **Step 1: Add isDev to TaskMessage**

In `Gus/Models/TaskMessage.swift`, add a new property after `stepNumber`:

```swift
    var stepNumber: Int = 0
    var isDev: Bool = false  // true = dev-level detail, hidden by default
```

- [ ] **Step 2: Update postMessage to accept isDev**

In `Gus/Services/AgentPipeline.swift`, update the `postMessage` signature:

```swift
    func postMessage(content: String, type: TaskMessageType = .text, provider: LLMProvider? = nil, model: String? = nil, stepNumber: Int = 0, isDev: Bool = false) {
        let sender: MessageSender = (type == .plan || type == .verification) ? .system : .ai
        let msg = TaskMessage(taskID: taskID, content: content, sender: sender, messageType: type)
        if let provider { msg.providerRaw = provider.rawValue }
        if let model { msg.modelRaw = model }
        msg.stepNumber = stepNumber
        msg.isDev = isDev
        modelContext.insert(msg)
        try? modelContext.save()
        observer?.pipelineDidPostMessage(content, type: type.rawValue, taskID: taskID)
    }
```

- [ ] **Step 3: Add dev-level messages for API calls in executeSteps**

In the `executeSteps()` method, after the `observer?.pipelineDidReceiveAPIResponse(...)` call (around line 852), add a dev message:

```swift
                            // Dev-level message with API call details
                            let devContent = "\(currentProvider.label) [\(effectiveModel)] — \(result.usage.inputTokens) in / \(result.usage.outputTokens) out, \(stepCallDurationMs)ms, $\(String(format: "%.4f", Double(costCents) / 100))\n\(String(result.output.prefix(200)))"
                            postMessage(content: devContent, type: .status, provider: currentProvider, model: effectiveModel, stepNumber: step.stepNumber, isDev: true)
```

- [ ] **Step 4: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/TaskMessage.swift Gus/Services/AgentPipeline.swift
git commit -m "feat: add isDev to TaskMessage, post dev-level API call details"
```

---

## Chunk 2: Unified Execution View

Merges ActivityStreamView into TaskChatView so pipeline messages stream directly into the chat. Dev toggle becomes a filter. Completion is just another message, no view switching.

### Task 6: Add Dev Toggle and Filtering to TaskChatView

**Files:**
- Modify: `Gus/Views/MainWindow/TaskChatView.swift` (add dev toggle, filter messages)
- Modify: `Gus/ViewModels/TaskChatViewModel.swift` (add showDevDetails property)

- [ ] **Step 1: Add showDevDetails to TaskChatViewModel**

In `Gus/ViewModels/TaskChatViewModel.swift`, add a property:

```swift
    var showDevDetails: Bool = true  // default ON per user preference
```

Update the `messages` computed property (or the fetch) to respect this filter. If messages are fetched as an array, add a filtered version:

```swift
    var filteredMessages: [TaskMessage] {
        if showDevDetails {
            return messages
        } else {
            return messages.filter { !$0.isDev }
        }
    }
```

- [ ] **Step 2: Add dev toggle button to TaskChatView toolbar**

In `Gus/Views/MainWindow/TaskChatView.swift`, in the header area (near TaskChatHeaderView), add a dev toggle. In the `body` View, add to the `TaskChatHeaderView` or alongside it:

```swift
Toggle(isOn: $viewModel.showDevDetails) {
    Label("Dev", systemImage: "wrench.and.screwdriver")
        .font(.caption)
}
.toggleStyle(.button)
.controlSize(.small)
```

- [ ] **Step 3: Use filteredMessages instead of messages everywhere in the chat thread**

In `TaskChatView.swift`, update ALL references from `viewModel.messages` to `viewModel.filteredMessages`:
1. Line 187: `viewModel.messages.isEmpty` → `viewModel.filteredMessages.isEmpty`
2. Line 193: `ForEach(viewModel.messages, id: \.id)` → `ForEach(viewModel.filteredMessages, id: \.id)`
3. Line 203: `.onChange(of: viewModel.messages.count)` → `.onChange(of: viewModel.filteredMessages.count)`
4. Line 204: `viewModel.messages.last` → `viewModel.filteredMessages.last`

- [ ] **Step 4: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/MainWindow/TaskChatView.swift Gus/ViewModels/TaskChatViewModel.swift
git commit -m "feat: add dev toggle to task chat with message filtering"
```

---

### Task 7: Add Copy-to-Clipboard and Per-Model Stats

**Files:**
- Modify: `Gus/ViewModels/TaskChatViewModel.swift` (add copyToClipboard, per-model stats)
- Modify: `Gus/Views/Components/TaskChatHeaderView.swift` (add clipboard button)
- Modify: `Gus/Views/MainWindow/TaskChatView.swift` (add stats bar)

- [ ] **Step 1: Add copyToClipboard to TaskChatViewModel**

In `Gus/ViewModels/TaskChatViewModel.swift`, add:

```swift
    func copyToClipboard() {
        guard let taskID = selectedTaskID else { return }
        let msgDesc = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.taskID == taskID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        let msgs = (try? modelContext.fetch(msgDesc)) ?? []

        let formatted = msgs.map { msg in
            let provider = msg.provider?.label ?? (msg.sender == .human ? "You" : "System")
            let time = msg.createdAt.formatted(date: .omitted, time: .shortened)
            return "[\(time)] \(provider): \(msg.content)"
        }.joined(separator: "\n\n")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
    }

    /// Per-model token breakdown for the current task
    var perModelStats: [(provider: String, model: String, inputTokens: Int, outputTokens: Int, cost: Double)] {
        guard let taskID = selectedTaskID else { return [] }
        let label = String(taskID.uuidString.prefix(8))
        let desc = FetchDescriptor<TokenUsageRecord>(
            predicate: #Predicate { $0.contextLabel.contains(label) }
        )
        let records = (try? modelContext.fetch(desc)) ?? []

        var grouped: [String: (input: Int, output: Int, cost: Int)] = [:]
        for r in records {
            let key = "\(r.providerRaw)|\(r.model)"
            var existing = grouped[key] ?? (0, 0, 0)
            existing.input += r.inputTokens
            existing.output += r.outputTokens
            existing.cost += r.estimatedCostCents
            grouped[key] = existing
        }

        return grouped.map { key, val in
            let parts = key.split(separator: "|")
            let providerName = LLMProvider(rawValue: String(parts[0]))?.label ?? String(parts[0])
            let modelName = parts.count > 1 ? String(parts[1]) : "default"
            return (provider: providerName, model: modelName, inputTokens: val.input, outputTokens: val.output, cost: Double(val.cost) / 100.0)
        }.sorted { $0.inputTokens + $0.outputTokens > $1.inputTokens + $1.outputTokens }
    }
```

- [ ] **Step 2: Add clipboard button to TaskChatHeaderView**

In `Gus/Views/Components/TaskChatHeaderView.swift`, add a new callback and menu item:

Add property: `var onCopyClipboard: (() -> Void)?`

In the Menu, after the "Copy Chat as JSON" button, add:

```swift
Button {
    onCopyClipboard?()
} label: {
    Label("Copy Chat as Text", systemImage: "doc.on.doc")
}
```

- [ ] **Step 3: Wire up in TaskChatView**

In `Gus/Views/MainWindow/TaskChatView.swift`, pass the new callback:

```swift
TaskChatHeaderView(
    task: task,
    onPause: { ... },
    onResume: { ... },
    onDelete: { ... },
    onExportJSON: { viewModel.exportChatJSON() },
    onCopyClipboard: { viewModel.copyToClipboard() }
)
```

- [ ] **Step 4: Add stats bar at bottom of TaskChatView**

In `Gus/Views/MainWindow/TaskChatView.swift`, after the inputBar, add a simple stats bar:

```swift
    @ViewBuilder
    private var statsBar: some View {
        let stats = viewModel.perModelStats
        if !stats.isEmpty {
            HStack(spacing: 12) {
                ForEach(stats, id: \.model) { stat in
                    Text("\(stat.provider) (\(stat.model)): \(stat.inputTokens + stat.outputTokens) tok")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                let totalCost = stats.reduce(0.0) { $0 + $1.cost }
                Text("$\(String(format: "%.4f", totalCost))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial)
        }
    }
```

- [ ] **Step 5: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 6: Commit**

```bash
git add Gus/ViewModels/TaskChatViewModel.swift Gus/Views/Components/TaskChatHeaderView.swift Gus/Views/MainWindow/TaskChatView.swift
git commit -m "feat: clipboard copy, per-model token stats in chat footer"
```

---

### Task 8: Expandable Text Input

**Files:**
- Modify: `Gus/Views/MainWindow/TaskChatView.swift:257-274` (inputBar)

- [ ] **Step 1: Replace TextField with auto-growing TextEditor**

In `Gus/Views/MainWindow/TaskChatView.swift`, replace the `inputBar`:

```swift
    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Reply...", text: $viewModel.replyText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...8)
                .onKeyPress(.return, phases: .down) { press in
                    // Shift+Return inserts newline (let it through), plain Return sends
                    if press.modifiers.contains(.shift) {
                        return .ignored
                    }
                    viewModel.sendReply()
                    return .handled
                }

            Button {
                viewModel.sendReply()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(viewModel.replyText.isEmpty ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.replyText.isEmpty)
        }
        .padding(12)
    }
```

The key changes: `axis: .vertical` and `.lineLimit(1...8)` make the TextField grow vertically up to 8 lines. `.onKeyPress(.return)` replaces `.onSubmit` because multi-line TextFields don't fire `.onSubmit` on Enter — they insert newlines instead. The handler sends on Enter and lets Shift+Enter insert newlines. `HStack` alignment is `.bottom` so the send button stays at the bottom when the input grows.

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/MainWindow/TaskChatView.swift
git commit -m "feat: auto-growing text input, expands up to 8 lines"
```

---

## Chunk 3: Preference Learning System

New SwiftData model for learned preferences, inference engine, and IntakeEngine prompt integration.

### Task 9: Create UserPreference Model

**Files:**
- Create: `Gus/Models/UserPreference.swift`

- [ ] **Step 1: Create the model file**

Create `Gus/Models/UserPreference.swift`:

```swift
import Foundation
import SwiftData

@Model
final class UserPreference {
    var id: UUID = UUID()
    var category: String = ""      // e.g., "file_naming", "image_format"
    var key: String = ""           // e.g., "cares_about_image_format"
    var value: String = ""         // e.g., "false"
    var confidence: Double = 0.0   // 0.0–1.0
    var source: String = ""        // e.g., "inferred from 3 'I don't care' answers"
    var projectID: UUID?           // nil = global, set = project-specific
    var lastObservedAt: Date = Date()
    var createdAt: Date = Date()
    var isConfirmedByUser: Bool = false  // true after user reviews and confirms

    init(
        category: String,
        key: String,
        value: String,
        confidence: Double = 0.5,
        source: String = "",
        projectID: UUID? = nil
    ) {
        self.id = UUID()
        self.category = category
        self.key = key
        self.value = value
        self.confidence = confidence
        self.source = source
        self.projectID = projectID
        self.lastObservedAt = Date()
        self.createdAt = Date()
    }
}
```

- [ ] **Step 2: Register UserPreference in SwiftData schema**

In `Gus/GusApp.swift`, add `UserPreference.self` to the `schema` array (line 14-35). Add it after `IntakeQuestion.self`:

```swift
        IntakeQuestion.self,
        UserPreference.self
```

Without this registration, any `FetchDescriptor<UserPreference>` will crash at runtime.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/UserPreference.swift Gus/GusApp.swift
git commit -m "feat: add UserPreference SwiftData model for preference learning"
```

---

### Task 10: Create PreferenceInferenceEngine

**Files:**
- Create: `Gus/Services/PreferenceInferenceEngine.swift`

- [ ] **Step 1: Create the inference engine**

Create `Gus/Services/PreferenceInferenceEngine.swift`:

```swift
import Foundation
import SwiftData
import os

/// Analyzes Q&A answers to infer user preferences that carry across tasks.
///
/// After each task's intake Q&A completes, this engine looks for patterns like
/// "I don't care" answers and repeated same-category answers to build a preference
/// profile. High-confidence preferences auto-fill future questions.
final class PreferenceInferenceEngine: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "PreferenceInference")

    /// Phrases that indicate the user doesn't care about a topic
    private static let dontCarePatterns = [
        "don't care", "dont care", "doesn't matter", "doesnt matter",
        "whatever", "i don't care", "up to you", "your call",
        "any", "default", "no preference"
    ]

    /// Maps question keywords to preference categories
    private static let categoryKeywords: [String: String] = [
        "filename": "file_naming",
        "file name": "file_naming",
        "naming": "file_naming",
        "format": "file_format",
        "file type": "file_format",
        "extension": "file_format",
        "location": "output_location",
        "folder": "output_location",
        "directory": "output_location",
        "style": "communication_style",
        "tone": "communication_style"
    ]

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Analyze answered intake questions and update preference store.
    func analyzeAnswers(_ questions: [IntakeQuestion], projectID: UUID?) {
        for question in questions where question.isAnswered {
            let answer = question.resolvedAnswer.lowercased()
            let qText = question.question.lowercased()

            // Detect "don't care" answers
            let isDontCare = Self.dontCarePatterns.contains { answer.contains($0) }

            // Determine category from question text
            let category = Self.categoryKeywords.first { qText.contains($0.key) }?.value ?? "general"

            if isDontCare {
                upsertPreference(
                    category: category,
                    key: "cares_about_\(category)",
                    value: "false",
                    source: "Answer '\(question.resolvedAnswer)' to '\(question.question)'",
                    projectID: projectID
                )
            } else if !answer.isEmpty {
                // Store the actual answer as a preference
                upsertPreference(
                    category: category,
                    key: "preferred_\(category)",
                    value: question.resolvedAnswer,
                    source: "Direct answer to '\(question.question)'",
                    projectID: projectID
                )
            }
        }
    }

    /// Get high-confidence preferences formatted for LLM prompts.
    func getPreferencesForPrompt(projectID: UUID?) -> String {
        // Note: #Predicate cannot capture local variables — must use inline literal
        let desc = FetchDescriptor<UserPreference>(
            predicate: #Predicate { $0.confidence >= 0.6 }
        )
        let allPrefs = (try? modelContext.fetch(desc)) ?? []

        // Filter: global preferences + project-specific ones
        let relevant = allPrefs.filter { pref in
            pref.projectID == nil || pref.projectID == projectID
        }

        if relevant.isEmpty { return "" }

        var lines = ["USER PREFERENCES (learned from previous tasks):"]
        for pref in relevant {
            let scope = pref.projectID != nil ? " [project-specific]" : ""
            lines.append("- \(pref.category): \(pref.key) = \(pref.value) (confidence: \(String(format: "%.0f%%", pref.confidence * 100))\(scope))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private func upsertPreference(category: String, key: String, value: String, source: String, projectID: UUID?) {
        // Check if preference already exists
        // Note: #Predicate cannot capture local variables — bind to let constants first
        let catMatch = category
        let keyMatch = key
        let desc = FetchDescriptor<UserPreference>(
            predicate: #Predicate { $0.category == catMatch && $0.key == keyMatch }
        )
        let existing = (try? modelContext.fetch(desc)) ?? []

        // Filter for matching projectID
        if let match = existing.first(where: { $0.projectID == projectID }) {
            // Bump confidence
            match.confidence = min(match.confidence + 0.2, 1.0)
            match.lastObservedAt = Date()
            match.source = source
            if match.value != value { match.value = value }
        } else {
            // Create new preference
            let pref = UserPreference(
                category: category,
                key: key,
                value: value,
                confidence: 0.5,
                source: source,
                projectID: projectID
            )
            modelContext.insert(pref)
        }
        try? modelContext.save()
        logger.info("Upserted preference: \(category)/\(key) = \(value)")
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/PreferenceInferenceEngine.swift
git commit -m "feat: preference inference engine — analyzes Q&A for user preference patterns"
```

---

### Task 11: Integrate Preferences into IntakeEngine

**Files:**
- Modify: `Gus/Services/IntakeEngine.swift:115-191` (buildQuestionPrompt — add preferences + hardened rules)
- Modify: `Gus/ViewModels/TaskIntakeViewModel.swift` (trigger preference analysis after Q&A)

- [ ] **Step 1: Add preference section to IntakeEngine prompt**

In `Gus/Services/IntakeEngine.swift`, add a `preferenceEngine` property and inject preferences into the prompt.

Add property:
```swift
    var preferenceEngine: PreferenceInferenceEngine?
```

First, update the `generateQuestions` signature to accept `projectID`:

```swift
    func generateQuestions(... , projectID: UUID? = nil) async throws -> [IntakeQuestion] {
```

Then update `buildQuestionPrompt` to also accept `projectID`:

```swift
    private func buildQuestionPrompt(... , projectID: UUID? = nil) -> String {
```

In `buildQuestionPrompt()`, in the `RULES:` string (around line 133), add these hardened rules after the existing rules:

```swift
        - NEVER ask about file naming conventions unless the user explicitly mentioned naming requirements in their task
        - NEVER ask about file format (jpg, png, etc.) unless the task specifically requires a particular format
        - NEVER ask about filenames for generated output — use descriptive defaults
        - If the answer is something any competent person would know, don't ask — just decide and move on
        - Limit to questions that would genuinely change the execution plan
        - If the USER PREFERENCES section below indicates the user doesn't care about a topic, skip it entirely
```

Before line 173 (the `sections.append("""Return ONLY a JSON array...` block), add the preferences section:

```swift
        if let prefEngine = preferenceEngine {
            let prefsText = prefEngine.getPreferencesForPrompt(projectID: projectID)
            if !prefsText.isEmpty {
                sections.append(prefsText)
            }
        }
```

- [ ] **Step 2: Trigger preference analysis after Q&A completes**

In `Gus/ViewModels/TaskIntakeViewModel.swift`, add a property near the top:
```swift
var preferenceInferenceEngine: PreferenceInferenceEngine?
```

In the `determineScopeAndReview()` method (around line 384), before the scope determination LLM call, add:

```swift
// Analyze answers for preference learning
if let prefEngine = preferenceInferenceEngine {
    let projectID = currentTask?.project?.id
    prefEngine.analyzeAnswers(allQuestions, projectID: projectID)
}
```

Wire it up in `Gus/Views/MainWindow/MainWindowView.swift` (line 79-86) where `TaskIntakeViewModel` is created. Update the creation to pass the engine:

```swift
TaskIntakeView(
    viewModel: {
        let vm = TaskIntakeViewModel(
            modelContext: modelContext,
            agentScheduler: menuBarVM.agentScheduler,
            intakeEngine: IntakeEngine(modelContext: modelContext),
            contextScanner: ProjectContextScanner(),
            knowledgeManager: KnowledgeFileManager()
        )
        vm.preferenceInferenceEngine = PreferenceInferenceEngine(modelContext: modelContext)
        let engine = IntakeEngine(modelContext: modelContext)
        engine.preferenceEngine = vm.preferenceInferenceEngine
        vm.intakeEngine = engine
        return vm
    }()
)
```

Note: You may need to adjust this if `TaskIntakeViewModel.intakeEngine` is a `let` — change it to `var` if needed.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/IntakeEngine.swift Gus/ViewModels/TaskIntakeViewModel.swift
git commit -m "feat: integrate preferences into intake Q&A — hardened rules + auto-skip"
```

---

## Chunk 4: Q&A Display + Polish

Project brief card in chat, selectable content verification, and cleanup.

### Task 12: Post Project Brief After Intake

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (post Q&A brief as enriched plan message)

- [ ] **Step 1: Enrich the plan message with Q&A summary**

In `Gus/Services/AgentPipeline.swift`, in the plan message posting block (lines 153-192), enhance it to include Q&A answers. Insert after the `// User preferences from intake Q&A` block (around line 165) and before the `// Success criteria` section (line 167):

```swift
                // Q&A answers from intake
                let questionDescriptor = FetchDescriptor<IntakeQuestion>(
                    predicate: #Predicate { $0.taskID == tid && $0.isSkipped == false },
                    sortBy: [SortDescriptor(\IntakeQuestion.round)]
                )
                if let questions = try? modelContext.fetch(questionDescriptor), !questions.isEmpty {
                    let answeredQuestions = questions.filter { $0.isAnswered }
                    if !answeredQuestions.isEmpty {
                        planContent += "\n## Q&A Summary\n"
                        for q in answeredQuestions {
                            planContent += "**Q:** \(q.question)\n**A:** \(q.resolvedAnswer)\n\n"
                        }
                    }
                }
```

Note: Verify that `IntakeQuestion` has `taskID`, `isSkipped`, `isAnswered`, `resolvedAnswer`, `question`, and `round` properties by checking the model file.

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: include Q&A summary in plan message"
```

---

### Task 13: Verify Text Selection Works in Chat

**Files:**
- Modify: `Gus/Views/MainWindow/TaskChatView.swift` (verify LazyVStack doesn't eat selection)

- [ ] **Step 1: Verify ChatMessageView has text selection**

Open `Gus/Views/Components/ChatMessageView.swift` and confirm `.textSelection(.enabled)` is present on all `Text` views that display message content. If not, add it. This was implemented in a previous session but verify it's still there.

- [ ] **Step 2: Verify the chat thread uses ScrollView + LazyVStack (not List)**

Open `Gus/Views/MainWindow/TaskChatView.swift` and confirm the **chat message thread** (lines 190-210) uses `ScrollView + LazyVStack`. The sidebar (line 102) uses `List` which is correct and intentional for task selection. The concern is only about the chat message area.

- [ ] **Step 3: Fix text selection in TaskChatHeaderView and emptyTaskState**

In `Gus/Views/Components/TaskChatHeaderView.swift`, add `.textSelection(.enabled)` to the title Text:

```swift
Text(task.title)
    .font(.headline)
    .lineLimit(1)
    .textSelection(.enabled)
```

In `Gus/Views/MainWindow/TaskChatView.swift`, also add `.textSelection(.enabled)` to the task title in `emptyTaskState` (line 244):

```swift
Text(task.title)
    .font(.title3)
    .foregroundStyle(.secondary)
    .textSelection(.enabled)
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/MainWindow/TaskChatView.swift Gus/Views/Components/TaskChatHeaderView.swift
git commit -m "fix: ensure all chat text is selectable"
```
