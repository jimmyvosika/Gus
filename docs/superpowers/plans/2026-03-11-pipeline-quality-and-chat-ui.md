# Pipeline Quality & Chat UI Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix ModelRouter integration, add self-verification with independent Ollama verifier, show original prompt as first message, and redesign chat UI with provider logo avatars.

**Architecture:** Four sequential tasks: (1) fix the missing `assignProviders()` call and Ollama support in the provider chain, (2) add `StepVerifier` service that uses local Ollama to independently check step outputs, (3) post a `.plan` message as the first chat message with full task context, (4) redesign `ChatMessageView` with hybrid layout showing provider logos and model names.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, Ollama REST API (localhost:11434)

---

## Chunk 1: ModelRouter Fix + Verification Loop

### Task 1: Fix ModelRouter `assignProviders()` Call

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift:137-149` (run method — verify router call exists)
- Modify: `Gus/Services/AgentPipeline.swift:571-603` (executeSteps — add Ollama to provider chain)

- [ ] **Step 1: Verify the router call exists in run()**

Read `Gus/Services/AgentPipeline.swift` lines 125-160. Confirm that lines 137-149 already contain the `assignProviders()` call block. If the block is already present and correct, skip to Step 2. Only add the block if it is missing or incomplete. The expected code:
```swift
if let router = modelRouter {
    let tid = taskID
    let stepDescriptor = FetchDescriptor<AgentStep>(
        predicate: #Predicate { $0.taskID == tid },
        sortBy: [SortDescriptor(\AgentStep.stepNumber)]
    )
    if let steps = try? modelContext.fetch(stepDescriptor), !steps.isEmpty {
        let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        let scope = (try? modelContext.fetch(taskDescriptor).first)?.taskSpec?.scope ?? .overnight
        await router.assignProviders(steps: steps, taskScope: scope, modelContext: modelContext)
        postMessage(content: "Model routing complete — steps assigned to optimal providers", type: .status)
    }
}
```

- [ ] **Step 2: Add Ollama to provider resolution in executeSteps()**

In `Gus/Services/AgentPipeline.swift` around line 571, the provider resolution currently only includes cloud providers. After the step-specific provider check and before the hardcoded `providerOrder` loop, add Ollama support:

```swift
// If step's assigned provider is Ollama, handle it specially (no API key needed)
if let stepProvider = step.provider, stepProvider == .ollama, !step.model.isEmpty {
    // Ollama doesn't need API key — use empty string as placeholder
    availableProviders.append((stepProvider, ""))
}
```

This goes right after the existing `if let stepProvider = step.provider, let keychainKey = stepProvider.apiKeychainKey` block (around line 582). The key insight: the existing code only checks providers with `apiKeychainKey`, but Ollama has `nil` for that property, so it's silently skipped.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "fix: wire ModelRouter assignProviders call and add Ollama to provider chain"
```

---

### Task 2: Create StepVerifier Service

**Files:**
- Create: `Gus/Services/StepVerifier.swift`

- [ ] **Step 1: Create StepVerifier.swift**

```swift
import Foundation
import SwiftData
import os

struct VerificationResult: Sendable {
    enum Verdict: String, Sendable {
        case pass, warn, fail
    }
    let verdict: Verdict
    let issues: [String]
    let verifierModel: String
}

final class StepVerifier: @unchecked Sendable {
    private let ollamaService: OllamaService
    private let logger = Logger(subsystem: "com.gus.app", category: "StepVerifier")

    init(ollamaService: OllamaService) {
        self.ollamaService = ollamaService
    }

    /// Run structural + content verification on a completed step.
    func verify(
        stepInstruction: String,
        stepOutput: String,
        artifactPaths: [String],
        commandResults: [AgentPipeline.CommandResult]
    ) async -> VerificationResult {
        var issues: [String] = []

        // Phase A: Structural checks (no LLM)
        let structuralIssues = runStructuralChecks(artifactPaths: artifactPaths, commandResults: commandResults)
        issues.append(contentsOf: structuralIssues)

        // If structural checks found hard failures, skip LLM verification
        let hasHardFail = commandResults.contains { !$0.succeeded }
        if hasHardFail {
            return VerificationResult(verdict: .fail, issues: issues, verifierModel: "structural-check")
        }

        // Phase B: Content verification via local Ollama
        let contentResult = await runContentVerification(
            stepInstruction: stepInstruction,
            stepOutput: stepOutput,
            artifactPaths: artifactPaths,
            structuralIssues: structuralIssues
        )

        issues.append(contentsOf: contentResult.issues)

        let verdict: VerificationResult.Verdict
        if issues.contains(where: { $0.lowercased().contains("fail") || $0.lowercased().contains("missing") || $0.lowercased().contains("corrupt") }) {
            verdict = .fail
        } else if !issues.isEmpty {
            verdict = .warn
        } else {
            verdict = contentResult.verdict
        }

        return VerificationResult(
            verdict: verdict,
            issues: issues,
            verifierModel: contentResult.verifierModel
        )
    }

    // MARK: - Phase A: Structural Checks

    private func runStructuralChecks(artifactPaths: [String], commandResults: [AgentPipeline.CommandResult]) -> [String] {
        var issues: [String] = []

        // Check command exit codes
        for cmd in commandResults where !cmd.succeeded {
            issues.append("Command failed (exit \(cmd.exitCode)): \(cmd.command)")
        }

        // Check artifact files
        for path in artifactPaths {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                issues.append("File missing: \(url.lastPathComponent)")
                continue
            }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? UInt64, size > 0 else {
                issues.append("File is empty: \(url.lastPathComponent)")
                continue
            }

            // Magic byte validation for images
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "gif", "webp", "pdf"].contains(ext) {
                if let data = FileManager.default.contents(atPath: path), data.count >= 4 {
                    let bytes = [UInt8](data.prefix(4))
                    let valid: Bool
                    switch ext {
                    case "jpg", "jpeg": valid = bytes[0] == 0xFF && bytes[1] == 0xD8
                    case "png": valid = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
                    case "gif": valid = bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46
                    case "pdf": valid = bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46
                    default: valid = true
                    }
                    if !valid {
                        issues.append("File has invalid magic bytes for .\(ext): \(url.lastPathComponent) (likely corrupt or wrong format)")
                    }
                    // Check if it's actually HTML (common download failure)
                    if data.count < 1000, let text = String(data: data.prefix(200), encoding: .utf8),
                       text.lowercased().contains("<html") || text.lowercased().contains("<!doctype") {
                        issues.append("File appears to be HTML, not .\(ext): \(url.lastPathComponent) (download likely failed)")
                    }
                }
            }
        }

        return issues
    }

    // MARK: - Phase B: Content Verification

    private func runContentVerification(
        stepInstruction: String,
        stepOutput: String,
        artifactPaths: [String],
        structuralIssues: [String]
    ) async -> VerificationResult {
        // Get smallest available model for cheap/fast verification
        try? await ollamaService.refreshInstalledModels()
        guard let verifierModel = ollamaService.installedModels.min(by: { $0.sizeGB < $1.sizeGB }) else {
            logger.info("No Ollama models available for verification — skipping content check")
            if structuralIssues.isEmpty {
                return VerificationResult(verdict: .pass, issues: [], verifierModel: "none")
            } else {
                return VerificationResult(verdict: .warn, issues: structuralIssues, verifierModel: "structural-check")
            }
        }

        // Gather artifact metadata
        var artifactInfo = ""
        for path in artifactPaths {
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let size = attrs[.size] as? UInt64 {
                artifactInfo += "- \(name): \(size) bytes"
                let ext = url.pathExtension.lowercased()
                if ["jpg", "jpeg", "png", "gif", "webp"].contains(ext) {
                    // Get image dimensions via sips
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
                    proc.arguments = ["-g", "pixelWidth", "-g", "pixelHeight", path]
                    let pipe = Pipe()
                    proc.standardOutput = pipe
                    proc.standardError = Pipe()
                    try? proc.run()
                    proc.waitUntilExit()
                    if let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) {
                        let dims = output.components(separatedBy: .newlines)
                            .filter { $0.contains("pixel") }
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .joined(separator: ", ")
                        if !dims.isEmpty { artifactInfo += " (\(dims))" }
                    }
                }
                artifactInfo += "\n"
            }
        }

        let structuralNote = structuralIssues.isEmpty
            ? "No structural issues found."
            : "Structural issues found:\n" + structuralIssues.map { "- \($0)" }.joined(separator: "\n")

        let prompt = """
        You are a quality verification agent. Check whether this task step's output satisfies its requirements.

        TASK INSTRUCTION:
        \(stepInstruction)

        STEP OUTPUT:
        \(stepOutput.prefix(2000))

        ARTIFACTS PRODUCED:
        \(artifactInfo.isEmpty ? "None" : artifactInfo)

        \(structuralNote)

        Respond with ONLY a JSON object (no markdown, no explanation):
        {"verdict": "pass" or "warn" or "fail", "issues": ["issue 1", "issue 2"]}

        Rules:
        - "fail" = output does NOT satisfy the instruction requirements, or files are corrupt/missing
        - "warn" = output mostly satisfies requirements but has minor concerns
        - "pass" = output fully satisfies requirements
        - Empty issues array for "pass"
        """

        guard let generateResult = try? await ollamaService.generate(
            model: verifierModel.name,
            prompt: prompt,
            system: "You are a strict quality checker. Output only valid JSON."
        ) else {
            logger.warning("Ollama generation failed for verification")
            return VerificationResult(verdict: .warn, issues: structuralIssues.isEmpty ? ["Ollama verification unavailable"] : structuralIssues, verifierModel: verifierModel.name)
        }

        // Parse JSON response
        return parseVerificationResponse(generateResult.response, verifierModel: verifierModel.name)
    }

    private func parseVerificationResponse(_ response: String, verifierModel: String) -> VerificationResult {
        // Try to extract JSON from response
        let cleaned = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8) else {
            logger.warning("Could not parse verification response as UTF-8")
            return VerificationResult(verdict: .warn, issues: ["Verification response unparseable"], verifierModel: verifierModel)
        }

        struct VerdictJSON: Decodable {
            let verdict: String
            let issues: [String]
        }

        guard let parsed = try? JSONDecoder().decode(VerdictJSON.self, from: data) else {
            logger.warning("Could not decode verification JSON: \(cleaned.prefix(200))")
            return VerificationResult(verdict: .warn, issues: ["Verification response unparseable"], verifierModel: verifierModel)
        }

        let verdict: VerificationResult.Verdict
        switch parsed.verdict.lowercased() {
        case "pass": verdict = .pass
        case "fail": verdict = .fail
        default: verdict = .warn
        }

        return VerificationResult(verdict: verdict, issues: parsed.issues, verifierModel: verifierModel)
    }
}
```

- [ ] **Step 2: Add StepVerifier to project.yml sources**

Verify `Gus/Services/StepVerifier.swift` is picked up by the `Gus/Services/**` glob in project.yml. If project.yml uses explicit file lists, add the new file.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/StepVerifier.swift
git commit -m "feat: add StepVerifier service with structural + Ollama content verification"
```

---

### Task 3: Integrate Verification into Pipeline

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift:17-18` (add verifier property)
- Modify: `Gus/Services/AgentPipeline.swift:727-803` (success path — add verification call)
- Modify: `Gus/Services/AgentScheduler.swift` (inject verifier)

- [ ] **Step 1: Add verifier property to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, near line 18 where `modelRouter` is declared, add:
```swift
var stepVerifier: StepVerifier?
```

- [ ] **Step 2: Add verification call after step success in executeSteps()**

In `Gus/Services/AgentPipeline.swift`, after `processStepOutput()` returns and before the step is marked `.completed` (around lines 736-760), replace the success logic with verification:

At the top of the per-step iteration (inside the `for step in steps` loop), declare a local var:
```swift
var verificationCorrection: String? = nil
```

Then, when building the enriched prompt for the API call, append the correction if present:
```swift
var enrichedPrompt = /* existing prompt building logic */
if let correction = verificationCorrection {
    enrichedPrompt += "\n\nCORRECTION NEEDED: " + correction
}
```

Find the block that starts after `let stepResult = processStepOutput(...)` and currently does the failed-command check then marks complete. Replace with:

```swift
let stepResult = processStepOutput(from: output, projectFolder: projectFolder)

// Record artifacts
if !stepResult.writtenFiles.isEmpty {
    step.artifactPaths = stepResult.writtenFiles
}

// Check for failed commands first (structural)
let failedCommands = stepResult.commandResults.filter { !$0.succeeded }
if !failedCommands.isEmpty {
    step.status = .failed
    step.completedAt = nil
    let failedNames = failedCommands.map { "`\($0.command)`" }.joined(separator: ", ")
    step.errorMessage = "\(failedCommands.count) command(s) failed: \(failedNames)"
    postMessage(content: "Step \(step.stepNumber) failed: \(failedNames)", type: .error)
    modelRouter?.recordOutcome(stepProvider: entry.provider, stepModel: step.model.isEmpty ? entry.provider.defaultModel : step.model, taskType: step.title, succeeded: false)
    break providerLoop
}

// Run verification if verifier available
if let verifier = stepVerifier {
    let vResult = await verifier.verify(
        stepInstruction: step.instruction,
        stepOutput: output,
        artifactPaths: stepResult.writtenFiles,
        commandResults: stepResult.commandResults
    )

    // Post verification message
    let verdictEmoji = switch vResult.verdict {
        case .pass: "✅"
        case .warn: "⚠️"
        case .fail: "❌"
    }
    let issueText = vResult.issues.isEmpty ? "" : "\n" + vResult.issues.map { "• \($0)" }.joined(separator: "\n")
    // NOTE: .verification type and provider/model params on postMessage are added in Tasks 4-5.
    // For now use .status type; Task 5 will update this call to use .verification with provider tracking.
    postMessage(content: "\(verdictEmoji) Verification (\(vResult.verifierModel)): \(vResult.verdict.rawValue.uppercased())\(issueText)", type: .status)

    switch vResult.verdict {
    case .pass:
        step.status = .completed
        step.completedAt = Date()
        postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status)
        modelRouter?.recordOutcome(stepProvider: entry.provider, stepModel: step.model.isEmpty ? entry.provider.defaultModel : step.model, taskType: step.title, succeeded: true)
        break providerLoop

    case .warn:
        step.status = .completed
        step.completedAt = Date()
        postMessage(content: "Step \(step.stepNumber) completed with warnings: \(step.title)", type: .status)
        modelRouter?.recordOutcome(stepProvider: entry.provider, stepModel: step.model.isEmpty ? entry.provider.defaultModel : step.model, taskType: step.title, succeeded: true)
        break providerLoop

    case .fail:
        if providerAttempts < maxRetries - 1 {
            providerAttempts += 1
            // Build corrective context WITHOUT mutating step.instruction permanently
            let corrective = "Previous attempt failed verification. Issues: \(vResult.issues.joined(separator: "; ")). Fix these issues and try again."
            verificationCorrection = corrective  // local var declared at top of step loop
            postMessage(content: "Step \(step.stepNumber) failed verification — retrying with corrections", type: .status)
            continue // retry same provider with corrective instruction
        } else {
            step.status = .failed
            step.completedAt = nil
            step.errorMessage = "Failed verification after retries: \(vResult.issues.joined(separator: "; "))"
            postMessage(content: "Step \(step.stepNumber) failed verification after retries", type: .error)
            modelRouter?.recordOutcome(stepProvider: entry.provider, stepModel: step.model.isEmpty ? entry.provider.defaultModel : step.model, taskType: step.title, succeeded: false)
            break providerLoop
        }
    }
} else {
    // No verifier — original behavior
    step.status = .completed
    step.completedAt = Date()
    postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status)
    modelRouter?.recordOutcome(stepProvider: entry.provider, stepModel: step.model.isEmpty ? entry.provider.defaultModel : step.model, taskType: step.title, succeeded: true)
    break providerLoop
}
```

- [ ] **Step 3: Inject StepVerifier in AgentScheduler**

In `Gus/Services/AgentScheduler.swift`, in both `startAgentPipeline()` and `resumeOrStartPipeline()`, after the ModelRouter injection:

```swift
if let ollama = ollamaService {
    pipeline.modelRouter = ModelRouter(ollamaService: ollama)
    pipeline.stepVerifier = StepVerifier(ollamaService: ollama)
}
```

- [ ] **Step 4: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/Services/AgentScheduler.swift
git commit -m "feat: integrate StepVerifier into pipeline execution with retry loop"
```

---

## Chunk 2: Plan Message + Chat UI Redesign

### Task 4: Add New Enum Cases and TaskMessage Fields

**Files:**
- Modify: `Gus/Models/Enums.swift:291-296` (MessageSender — add .system)
- Modify: `Gus/Models/Enums.swift:300-318` (TaskMessageType — add .plan, .verification)
- Modify: `Gus/Models/Enums.swift:537-626` (LLMProvider — add logoImageName, brandColor)
- Modify: `Gus/Models/TaskMessage.swift` (add providerRaw, modelRaw fields)

- [ ] **Step 1: Add .system to MessageSender**

In `Gus/Models/Enums.swift` at line 293, add `system` case:

```swift
enum MessageSender: String, Codable, CaseIterable, Sendable {
    case ai
    case human
    case system
}
```

- [ ] **Step 2: Add .plan and .verification to TaskMessageType**

In `Gus/Models/Enums.swift` at line 306, add cases and labels:

```swift
enum TaskMessageType: String, Codable, CaseIterable, Sendable {
    case summary
    case question
    case status
    case text
    case artifact
    case error
    case plan
    case verification

    var label: String {
        switch self {
        case .summary: "Summary"
        case .question: "Question"
        case .status: "Status"
        case .text: "Message"
        case .artifact: "Artifact"
        case .error: "Error"
        case .plan: "Plan"
        case .verification: "Verification"
        }
    }
}
```

- [ ] **Step 3: Add logoImageName and brandColor to LLMProvider**

In `Gus/Models/Enums.swift`, add two new computed properties to LLMProvider (after the `icon` property around line 558):

```swift
var logoImageName: String {
    switch self {
    case .claude, .claudeCode: "logo-claude"
    case .ollama: "logo-ollama"
    case .openai: "logo-openai"
    case .gemini: "logo-gemini"
    case .grok: "logo-grok"
    }
}

var brandColor: String {
    switch self {
    case .claude, .claudeCode: "#D97757"
    case .ollama: "#FFFFFF"
    case .openai: "#10A37F"
    case .gemini: "#4285F4"
    case .grok: "#999999"
    }
}
```

- [ ] **Step 4: Add providerRaw and modelRaw to TaskMessage**

In `Gus/Models/TaskMessage.swift`, add two new stored properties with defaults (for lightweight migration):

```swift
var providerRaw: String = ""
var modelRaw: String = ""
var stepNumber: Int = 0  // 0 means not associated with a specific step
```

Add computed property:
```swift
var provider: LLMProvider? {
    providerRaw.isEmpty ? nil : LLMProvider(rawValue: providerRaw)
}
```

- [ ] **Step 5: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/Enums.swift Gus/Models/TaskMessage.swift
git commit -m "feat: add plan/verification message types, system sender, provider fields on TaskMessage"
```

---

### Task 5: Update postMessage to Accept Provider/Model

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift:1337-1342` (postMessage signature)
- Modify: all `postMessage(...)` call sites that should include provider info

- [ ] **Step 1: Update postMessage signature**

In `Gus/Services/AgentPipeline.swift` line 1337, update:

```swift
func postMessage(content: String, type: TaskMessageType = .text, provider: LLMProvider? = nil, model: String? = nil, stepNumber: Int = 0) {
    let sender: MessageSender = (type == .plan || type == .verification) ? .system : .ai
    let msg = TaskMessage(taskID: taskID, content: content, sender: sender, messageType: type)
    if let provider { msg.providerRaw = provider.rawValue }
    if let model { msg.modelRaw = model }
    msg.stepNumber = stepNumber
    modelContext.insert(msg)
    try? modelContext.save()
    observer?.pipelineDidPostMessage(content, type: type.rawValue, taskID: taskID)
}
```

- [ ] **Step 2: Update step execution messages to include provider**

In `executeSteps()`, wherever a step's output message is posted after successful execution, pass the provider/model:

```swift
postMessage(content: "Step \(step.stepNumber) completed: \(step.title)", type: .status, provider: entry.provider, model: step.model.isEmpty ? entry.provider.defaultModel : step.model, stepNumber: step.stepNumber)
```

Do the same for error messages during step execution, passing `stepNumber: step.stepNumber`. The variable `entry` comes from the provider loop iteration (`for (providerIndex, entry) in availableProviders.enumerated()`).

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: track provider/model on chat messages"
```

---

### Task 6: Post Plan as First Message

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (run method — post .plan message after decompose)

- [ ] **Step 1: Add plan message posting in run()**

In `Gus/Services/AgentPipeline.swift`, in the `run()` method, after the model router assignment block and before `executeSteps()`, add:

```swift
// Post the full plan as the first chat message
do {
    let tid = taskID
    let taskDescriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
    if let task = try? modelContext.fetch(taskDescriptor).first {
        var planContent = "## Original Prompt\n\(task.title)\n"

        // User preferences from intake Q&A
        if let spec = task.taskSpec, !spec.userPreferences.isEmpty {
            planContent += "\n## Preferences\n"
            for (key, value) in spec.userPreferences {
                planContent += "**\(key):** \(value)\n"
            }
        }

        // Success criteria
        if let spec = task.taskSpec, !spec.successCriteria.isEmpty {
            planContent += "## Success Criteria\n"
            for criterion in spec.successCriteria {
                planContent += "- \(criterion)\n"
            }
        }

        // Decomposed steps
        let stepDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == tid },
            sortBy: [SortDescriptor(\AgentStep.stepNumber)]
        )
        if let steps = try? modelContext.fetch(stepDescriptor), !steps.isEmpty {
            planContent += "\n## Execution Plan\n"
            for step in steps {
                let providerLabel = step.provider?.label ?? "Auto"
                let modelLabel = step.model.isEmpty ? "default" : step.model
                planContent += "**Step \(step.stepNumber): \(step.title)**\n"
                planContent += "Provider: \(providerLabel) (\(modelLabel))\n"
                planContent += "\(step.instruction.prefix(300))\n\n"
            }
        }

        postMessage(content: planContent, type: .plan)
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: post full plan as first chat message before execution"
```

---

### Task 7: Add Provider Logo Assets

**Files:**
- Create: `Gus/Assets.xcassets/logo-claude.imageset/` (+ Contents.json + image files)
- Create: `Gus/Assets.xcassets/logo-gemini.imageset/`
- Create: `Gus/Assets.xcassets/logo-openai.imageset/`
- Create: `Gus/Assets.xcassets/logo-grok.imageset/`
- Create: `Gus/Assets.xcassets/logo-ollama.imageset/`

- [ ] **Step 1: Create placeholder logo assets**

For each provider, create an imageset directory with a Contents.json. The actual logo PNG files will need to be added manually by the user (copyrighted logos). Create placeholder SF Symbol fallbacks in ChatMessageView so the app works without the logo assets.

```bash
mkdir -p Gus/Assets.xcassets/logo-claude.imageset
mkdir -p Gus/Assets.xcassets/logo-gemini.imageset
mkdir -p Gus/Assets.xcassets/logo-openai.imageset
mkdir -p Gus/Assets.xcassets/logo-grok.imageset
mkdir -p Gus/Assets.xcassets/logo-ollama.imageset
```

For each, create a `Contents.json`:
```json
{
  "images": [
    { "idiom": "universal", "scale": "1x" },
    { "idiom": "universal", "scale": "2x" },
    { "idiom": "universal", "scale": "3x" }
  ],
  "info": { "version": 1, "author": "xcode" }
}
```

- [ ] **Step 2: Commit**

```bash
git add Gus/Assets.xcassets/logo-*.imageset/
git commit -m "feat: add placeholder imageset directories for provider logos"
```

---

### Task 8: Redesign ChatMessageView with Hybrid Layout

**Files:**
- Rewrite: `Gus/Views/Components/ChatMessageView.swift`

- [ ] **Step 1: Rewrite ChatMessageView.swift**

Complete rewrite of `Gus/Views/Components/ChatMessageView.swift` with the hybrid layout (option C). Key changes:
- All messages full-width (no left/right iMessage alignment)
- Provider logo (28x28, 6pt corner radius) from asset catalog with SF Symbol fallback
- Provider name + model label on the left, step number + timestamp on the right
- Message content in rounded card
- Color coding: AI = dark card, User = blue tint, System = gray, Verification = bordered by verdict color
- New rendering for `.plan` type (structured sections)
- New rendering for `.verification` type (verdict badge + issues)

```swift
import SwiftUI
import SwiftData

struct ChatMessageView: View {
    let message: TaskMessage
    var onArtifactTap: ((String) -> Void)?

    var body: some View {
        switch message.messageType {
        case .status:
            statusView
        case .error:
            messageRow(borderColor: .red)
        case .summary:
            messageRow()
        case .question:
            questionRow
        case .artifact:
            artifactView
        case .text:
            messageRow()
        case .plan:
            planView
        case .verification:
            verificationRow
        }
    }

    // MARK: - Provider Header

    @ViewBuilder
    private func providerHeader(overrideLabel: String? = nil) -> some View {
        HStack(spacing: 8) {
            // Provider logo
            providerIcon
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            // Provider name + model
            Text(overrideLabel ?? providerLabel)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(providerColor)

            Spacer()

            // Step number + timestamp
            HStack(spacing: 4) {
                if message.stepNumber > 0 {
                    Text("Step \(message.stepNumber)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(message.createdAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var providerIcon: some View {
        if let provider = message.provider, let img = NSImage(named: provider.logoImageName) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else if message.sender == .human {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.blue)
        } else if message.sender == .system {
            Image(systemName: "gearshape.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
        } else {
            // Fallback: use SF Symbol from LLMProvider.icon
            let iconName = message.provider?.icon ?? "sparkle"
            Image(systemName: iconName)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(providerColor)
        }
    }

    private var providerLabel: String {
        if message.sender == .human { return "You" }
        if message.sender == .system { return "System" }
        let providerName = message.provider?.label ?? "Gus"
        let modelName = message.modelRaw.isEmpty ? "" : " · \(message.modelRaw)"
        return "\(providerName)\(modelName)"
    }

    private var providerColor: Color {
        if message.sender == .human { return .blue }
        if message.sender == .system { return .secondary }
        guard let provider = message.provider else { return .purple }
        return Color(hex: provider.brandColor)  // Uses existing Color(hex:) from Gus/Utilities/ColorExtensions.swift
    }

    // MARK: - Expandable Text State
    @State private var isExpanded: Bool = false
    private var isLongMessage: Bool { message.content.count > 400 }

    // MARK: - Message Row (generic)

    private func messageRow(borderColor: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader()

            VStack(alignment: .leading, spacing: 4) {
                Text(isExpanded || !isLongMessage ? message.content : String(message.content.prefix(400)) + "…")
                    .font(.body)
                    .textSelection(.enabled)
                if isLongMessage {
                    Button(isExpanded ? "Show less" : "Show more") {
                        withAnimation { isExpanded.toggle() }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(borderColor ?? .clear, lineWidth: borderColor != nil ? 1.5 : 0)
                )

            if !message.artifactPaths.isEmpty {
                artifactChips
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: - Card Background

    private var cardBackground: Color {
        switch message.sender {
        case .human: Color.blue.opacity(0.12)
        case .system: Color.secondary.opacity(0.08)
        case .ai: Color.primary.opacity(0.06)
        }
    }

    // MARK: - Status View

    private var statusView: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(message.content)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 16)
    }

    // MARK: - Question Row

    private var questionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader()

            VStack(alignment: .leading, spacing: 8) {
                if message.awaitingReply {
                    Label("Reply needed", systemImage: "exclamationmark.bubble")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.orange)
                }
                Text(message.content)
                    .font(.body)
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.orange.opacity(0.3), lineWidth: 1)
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: - Plan View

    private var planView: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader(overrideLabel: "Task Plan")

            Text(message.content)
                .font(.body)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.purple.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.purple.opacity(0.2), lineWidth: 1)
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: - Verification Row

    private var verificationRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader(overrideLabel: "Verification · \(message.modelRaw.isEmpty ? "check" : message.modelRaw)")

            Text(message.content)
                .font(.body)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(verificationBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(verificationBorderColor, lineWidth: 1.5)
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var verificationBackground: Color {
        if message.content.contains("✅") { return Color.green.opacity(0.06) }
        if message.content.contains("❌") { return Color.red.opacity(0.06) }
        return Color.orange.opacity(0.06)
    }

    private var verificationBorderColor: Color {
        if message.content.contains("✅") { return .green.opacity(0.3) }
        if message.content.contains("❌") { return .red.opacity(0.3) }
        return .orange.opacity(0.3)
    }

    // MARK: - Artifact View

    private var artifactView: some View {
        VStack(alignment: .leading, spacing: 6) {
            providerHeader()
            artifactChips
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var artifactChips: some View {
        FlowLayout(spacing: 6) {
            ForEach(message.artifactPaths, id: \.self) { path in
                Button {
                    onArtifactTap?(path)
                } label: {
                    Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc.fill")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// NOTE: Color(hex:) extension already exists in Gus/Utilities/ColorExtensions.swift — do NOT duplicate here.

// MARK: - FlowLayout (for artifact chips)

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: ProposedViewSize(width: bounds.width, height: bounds.height), subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            guard index < result.positions.count else { continue }
            let pos = result.positions[index]
            subview.place(at: CGPoint(x: bounds.minX + pos.x, y: bounds.minY + pos.y), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: y + rowHeight), positions)
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/ChatMessageView.swift
git commit -m "feat: redesign ChatMessageView with hybrid layout and provider avatars"
```

---

### Task 9: Remove Old Empty-State Plan Cards from TaskChatView

**Files:**
- Modify: `Gus/Views/MainWindow/TaskChatView.swift` (lines 238-307 — empty state section)

- [ ] **Step 1: Simplify empty state**

The old colored cards (context/deliverables/success criteria) in the empty state are now redundant since we post the plan as the first message. Replace the `emptyTaskState` function body (lines 238-307) with:

```swift
@ViewBuilder
private var emptyTaskState: some View {
    VStack(spacing: 16) {
        Spacer()
        Image(systemName: "text.bubble")
            .font(.system(size: 40))
            .foregroundStyle(.tertiary)
        Text(viewModel.selectedTaskTitle ?? "Select a task")
            .font(.title3)
            .foregroundStyle(.secondary)
        Text("The execution plan will appear here when the task starts.")
            .font(.caption)
            .foregroundStyle(.tertiary)
        Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/MainWindow/TaskChatView.swift
git commit -m "refactor: simplify chat empty state, plan now shown as first message"
```
