# BitNet Integration Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Microsoft's BitNet as a fully managed local 1-bit LLM provider in GUS, with one-click installation, model downloads from HuggingFace, and inference via Process().

**Architecture:** New `BitNetService` manages the full lifecycle (clone, build, download, inference) as a peer to `OllamaService`. Integrates into ModelRouter/FallbackChainExecutor as `.local` tier. UI extends the existing Local Models settings pane with a BitNet section.

**Tech Stack:** BitNet (microsoft/BitNet), conda/miniforge, huggingface-cli, Process(), SwiftUI, Swift Concurrency

---

## Context

- **Spec:** `docs/superpowers/specs/2026-03-11-bitnet-integration-design.md`
- **Build command:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build`
- **Key difference from Ollama:** Ollama is a daemon with REST API. BitNet is per-call (spawn process, get output, done). No server to manage.
- **OllamaService uses URLSession** (HTTP to localhost:11434). BitNet will use `Process()` to spawn `conda run -n gus-bitnet python run_inference.py`.

## File Structure

**Create:**
- `Gus/Services/BitNetService.swift` — Installation lifecycle, model downloads, inference via Process()

**Modify:**
- `Gus/Models/LocalModel.swift` — Add BitNetCatalogEntry, InstalledBitNetModel structs
- `Gus/Models/Enums.swift` — Add `.bitnet` case to LLMProvider with all 8 computed properties
- `Gus/Services/APIProviderExecutor.swift` — Add `.bitnet` switch case and `callBitNet()` method
- `Gus/Services/ModelRouter.swift` — Add `bitNetService` property, include BitNet in `availableModels()`
- `Gus/Services/FallbackChainExecutor.swift` — Fix tier ternary to handle `.bitnet` as `.local`
- `Gus/Services/AgentScheduler.swift` — Add `bitNetService` property, inject into ModelRouter at both pipeline creation sites
- `Gus/ViewModels/LocalModelsViewModel.swift` — Add BitNet state, install/download/remove methods
- `Gus/Views/Settings/LocalModelsSettingsPane.swift` — Add BitNet status section, prerequisites check, model catalog section
- `Gus/Views/Settings/SettingsView.swift` — Accept and forward `bitNetService` parameter
- `Gus/GusApp.swift` — Create BitNetService, wire to SettingsView and AgentScheduler

---

## Chunk 1: Data Structures + Provider Enum (Tasks 1–2)

### Task 1: BitNet Data Structures

**Files:**
- Modify: `Gus/Models/LocalModel.swift`
- Reference: `Gus/Models/LocalModel.swift` (ModelCatalogEntry pattern, lines 6-111)

- [ ] **Step 1: Add BitNetCatalogEntry struct**

After the `ModelCatalogEntry` struct (after line 111), add:

```swift
// MARK: - BitNet Catalog

struct BitNetCatalogEntry: Identifiable, Sendable {
    let id: String              // HuggingFace repo ID (e.g., "microsoft/BitNet-b1.58-2B-4T-gguf")
    let name: String            // Human-readable name
    let parameterCount: String  // e.g., "2.4B"
    let sizeGB: Double          // Approximate download size
    let description: String
    let bestFor: String
    let quantization: String    // e.g., "i2_s"
}
```

- [ ] **Step 2: Add InstalledBitNetModel struct**

```swift
struct InstalledBitNetModel: Identifiable, Sendable {
    let id: String              // matches BitNetCatalogEntry.id
    let name: String
    let path: String            // path to .gguf file on disk
    let sizeBytes: Int64

    var sizeGB: Double {
        Double(sizeBytes) / 1_073_741_824
    }

    var displaySize: String {
        if sizeGB >= 1.0 {
            return String(format: "%.1f GB", sizeGB)
        } else {
            return String(format: "%.0f MB", sizeGB * 1024)
        }
    }
}
```

- [ ] **Step 3: Add static BitNet catalog**

```swift
extension BitNetCatalogEntry {
    static let catalog: [BitNetCatalogEntry] = [
        BitNetCatalogEntry(
            id: "microsoft/BitNet-b1.58-2B-4T-gguf",
            name: "BitNet b1.58 2B",
            parameterCount: "2.4B",
            sizeGB: 0.7,
            description: "Microsoft's 1-bit LLM — runs on CPU at human reading speed with dramatically lower energy use.",
            bestFor: "Fast local inference, simple tasks, classification, routing",
            quantization: "i2_s"
        )
    ]
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/LocalModel.swift
git commit -m "feat: add BitNetCatalogEntry and InstalledBitNetModel data structures"
```

### Task 2: LLMProvider .bitnet Case

**Files:**
- Modify: `Gus/Models/Enums.swift` (LLMProvider enum, lines 544-651)

- [ ] **Step 1: Add .bitnet to the LLMProvider enum cases**

In `Gus/Models/Enums.swift`, find the `LLMProvider` enum (around line 544). Add `.bitnet` as a new case after the existing cases (claude, claudeCode, ollama, openai, gemini, grok):

```swift
case bitnet = "bitnet"
```

- [ ] **Step 2: Add .bitnet to `label` computed property**

Find the `label` switch (around lines 552-561). Add:

```swift
case .bitnet: return "BitNet"
```

- [ ] **Step 3: Add .bitnet to `icon` computed property**

Find the `icon` switch (around lines 563-571). Add:

```swift
case .bitnet: return "cpu"
```

- [ ] **Step 4: Add .bitnet to `logoImageName` computed property**

Find the `logoImageName` switch (around lines 573-581). Add:

```swift
case .bitnet: return nil
```

- [ ] **Step 5: Add .bitnet to `brandColor` computed property**

Find the `brandColor` switch (around lines 583-591). Add:

```swift
case .bitnet: return Color(red: 0.0, green: 0.47, blue: 0.83) // Microsoft blue #0078D4
```

- [ ] **Step 6: Add .bitnet to `requiresAPIKey` computed property**

Find the `requiresAPIKey` switch (around lines 594-599). Add `.bitnet` to the `false` return alongside `.claudeCode, .ollama`:

```swift
case .claudeCode, .ollama, .bitnet: return false
```

- [ ] **Step 7: Add .bitnet to `supportsCLI` computed property**

Find the `supportsCLI` switch (around lines 602-607). Add `.bitnet` to the `false` return:

```swift
case .bitnet: return false
```

- [ ] **Step 8: Add .bitnet to `builtInModel` computed property**

Find the `builtInModel` switch (around lines 611-620). Add:

```swift
case .bitnet: return "bitnet-b1.58-2b-4t"
```

- [ ] **Step 9: Add .bitnet to `apiKeychainKey` computed property**

Find the `apiKeychainKey` switch (around lines 637-645). Add `.bitnet` to the `nil` return alongside `.claudeCode, .ollama`:

```swift
case .claudeCode, .ollama, .bitnet: return nil
```

- [ ] **Step 10: Scan for any other exhaustive switches on LLMProvider**

Search the codebase for `switch.*provider` or `case .ollama` patterns to find any other exhaustive switches that need a `.bitnet` case. Common locations: `TokenCost`, `APIProviderExecutor`, dashboard views. Add a `case .bitnet:` with sensible defaults (typically matching `.ollama` behavior) to each one found.

```bash
grep -rn "case .ollama" Gus/ --include="*.swift" | grep -v "Models/Enums.swift"
```

- [ ] **Step 11: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

Build errors here likely mean a missed exhaustive switch. Fix each one.

- [ ] **Step 12: Commit**

```bash
git add Gus/Models/Enums.swift
# Also add any other files that needed .bitnet cases
git commit -m "feat: add .bitnet case to LLMProvider enum"
```

## Chunk 2: BitNetService (Tasks 3–4)

### Task 3: BitNetService — Prerequisites + Installation

**Files:**
- Create: `Gus/Services/BitNetService.swift`
- Reference: `Gus/Services/OllamaService.swift` (class structure, @Observable pattern)

- [ ] **Step 1: Create BitNetService class skeleton with enums**

Create `Gus/Services/BitNetService.swift`:

```swift
import Foundation
import os

@Observable
final class BitNetService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "BitNetService")
    private let lock = NSLock()

    // MARK: - Types

    enum InstallStage: String, Sendable {
        case clone = "Cloning BitNet repository"
        case conda = "Creating conda environment"
        case pip = "Installing Python dependencies"
        case build = "Building inference engine"
    }

    enum InstallState: Sendable {
        case notInstalled
        case installing(stage: InstallStage, progress: Double)
        case installed
        case failed(String)
    }

    enum BitNetError: LocalizedError {
        case notInstalled
        case prerequisiteMissing(String)
        case installFailed(String)
        case downloadFailed(String)
        case inferenceFailed(String)
        case timeout

        var errorDescription: String? {
            switch self {
            case .notInstalled: return "BitNet is not installed"
            case .prerequisiteMissing(let dep): return "Missing prerequisite: \(dep)"
            case .installFailed(let msg): return "Installation failed: \(msg)"
            case .downloadFailed(let msg): return "Model download failed: \(msg)"
            case .inferenceFailed(let msg): return "Inference failed: \(msg)"
            case .timeout: return "Inference timed out"
            }
        }
    }

    struct GenerateResponse: Sendable {
        let response: String
        let promptEvalCount: Int
        let evalCount: Int
        let totalDuration: Int64 // nanoseconds
    }

    // MARK: - State

    private(set) var installState: InstallState = .notInstalled
    private(set) var installedModels: [InstalledBitNetModel] = []

    // MARK: - Paths

    private var bitnetDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Gus/bitnet")
    }

    private var repoDir: URL {
        bitnetDir.appendingPathComponent("BitNet")
    }

    private var modelsDir: URL {
        repoDir.appendingPathComponent("models")
    }

    private let condaEnvName = "gus-bitnet"
    private let inferenceTimeout: TimeInterval = 300

    // MARK: - Init

    init() {
        checkInstallState()
    }
}
```

- [ ] **Step 2: Implement checkInstallState()**

Add to BitNetService:

```swift
// MARK: - Status

func checkInstallState() {
    let fm = FileManager.default
    let repoExists = fm.fileExists(atPath: repoDir.path)
    let binaryPath = repoDir.appendingPathComponent("build/bin/llama-cli").path
    let binaryExists = fm.fileExists(atPath: binaryPath)

    if repoExists && binaryExists {
        installState = .installed
        scanInstalledModels()
    } else if case .installing = installState {
        // Don't override active installation
    } else {
        installState = .notInstalled
    }
}

private func scanInstalledModels() {
    let fm = FileManager.default
    var models: [InstalledBitNetModel] = []

    for entry in BitNetCatalogEntry.catalog {
        // Derive directory name from HuggingFace repo ID: "microsoft/BitNet-b1.58-2B-4T-gguf" → "BitNet-b1.58-2B-4T"
        let dirName = entry.id.components(separatedBy: "/").last?
            .replacingOccurrences(of: "-gguf", with: "") ?? entry.id
        let modelDir = modelsDir.appendingPathComponent(dirName)

        // Find .gguf file in directory
        guard fm.fileExists(atPath: modelDir.path),
              let contents = try? fm.contentsOfDirectory(atPath: modelDir.path),
              let ggufFile = contents.first(where: { $0.hasSuffix(".gguf") }) else {
            continue
        }

        let ggufPath = modelDir.appendingPathComponent(ggufFile).path
        let size = (try? fm.attributesOfItem(atPath: ggufPath)[.size] as? Int64) ?? 0

        models.append(InstalledBitNetModel(
            id: entry.id,
            name: entry.name,
            path: ggufPath,
            sizeBytes: size
        ))
    }

    installedModels = models
}
```

- [ ] **Step 3: Implement prerequisite checking**

```swift
// MARK: - Prerequisites

struct PrerequisiteResult: Sendable {
    let name: String
    let installed: Bool
    let version: String?
    let installHint: String
}

func checkPrerequisites() async -> [PrerequisiteResult] {
    async let gitCheck = runCommand("git", arguments: ["--version"])
    async let cmakeCheck = runCommand("cmake", arguments: ["--version"])
    async let clangCheck = runCommand("clang", arguments: ["--version"])
    async let condaCheck = runCommand("conda", arguments: ["--version"])

    let (git, cmake, clang, conda) = await (gitCheck, cmakeCheck, clangCheck, condaCheck)

    return [
        PrerequisiteResult(
            name: "git", installed: git.exitCode == 0,
            version: git.output.components(separatedBy: " ").last?.trimmingCharacters(in: .whitespacesAndNewlines),
            installHint: "xcode-select --install"
        ),
        PrerequisiteResult(
            name: "CMake", installed: cmake.exitCode == 0,
            version: cmake.output.components(separatedBy: "\n").first?.components(separatedBy: " ").last,
            installHint: "brew install cmake"
        ),
        PrerequisiteResult(
            name: "Clang", installed: clang.exitCode == 0,
            version: nil, // clang version output is complex
            installHint: "xcode-select --install"
        ),
        PrerequisiteResult(
            name: "conda", installed: conda.exitCode == 0,
            version: conda.output.trimmingCharacters(in: .whitespacesAndNewlines),
            installHint: "brew install miniforge"
        ),
    ]
}

private func runCommand(_ command: String, arguments: [String] = [], workingDirectory: URL? = nil, environment: [String: String]? = nil) async -> (output: String, exitCode: Int32) {
    await withCheckedContinuation { continuation in
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = [command] + arguments
        if let wd = workingDirectory {
            proc.currentDirectoryURL = wd
        }
        if let env = environment {
            var combined = ProcessInfo.processInfo.environment
            for (k, v) in env { combined[k] = v }
            proc.environment = combined
        }
        let pipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = errPipe
        proc.terminationHandler = { _ in
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outData, encoding: .utf8) ?? ""
            let errOutput = String(data: errData, encoding: .utf8) ?? ""
            continuation.resume(returning: (output: output + errOutput, exitCode: proc.terminationStatus))
        }
        do {
            try proc.run()
        } catch {
            continuation.resume(returning: (output: error.localizedDescription, exitCode: -1))
        }
    }
}
```

- [ ] **Step 4: Implement install()**

```swift
// MARK: - Installation

func install() async throws {
    let prereqs = await checkPrerequisites()
    let missing = prereqs.filter { !$0.installed }
    if let first = missing.first {
        throw BitNetError.prerequisiteMissing("\(first.name). Install via: \(first.installHint)")
    }

    let fm = FileManager.default
    try? fm.createDirectory(at: bitnetDir, withIntermediateDirectories: true)

    // Stage 1: Clone
    installState = .installing(stage: .clone, progress: 0.0)
    logger.info("Cloning BitNet repository...")
    let cloneResult = await runCommand("git", arguments: [
        "clone", "--recursive", "https://github.com/microsoft/BitNet.git"
    ], workingDirectory: bitnetDir)
    guard cloneResult.exitCode == 0 else {
        let msg = "Git clone failed: \(cloneResult.output)"
        installState = .failed(msg)
        throw BitNetError.installFailed(msg)
    }
    installState = .installing(stage: .clone, progress: 1.0)

    // Stage 2: Create conda environment
    installState = .installing(stage: .conda, progress: 0.0)
    logger.info("Creating conda environment...")
    let condaResult = await runCommand("conda", arguments: [
        "create", "-n", condaEnvName, "python=3.9", "-y"
    ])
    guard condaResult.exitCode == 0 else {
        let msg = "Conda env creation failed: \(condaResult.output)"
        installState = .failed(msg)
        throw BitNetError.installFailed(msg)
    }
    installState = .installing(stage: .conda, progress: 1.0)

    // Stage 3: Install Python dependencies
    installState = .installing(stage: .pip, progress: 0.0)
    logger.info("Installing Python dependencies...")
    let pipResult = await runCommand("conda", arguments: [
        "run", "-n", condaEnvName, "pip", "install", "-r", "requirements.txt"
    ], workingDirectory: repoDir)
    guard pipResult.exitCode == 0 else {
        let msg = "pip install failed: \(pipResult.output)"
        installState = .failed(msg)
        throw BitNetError.installFailed(msg)
    }
    installState = .installing(stage: .pip, progress: 1.0)

    // Stage 4: Build (download default model + compile)
    installState = .installing(stage: .build, progress: 0.0)
    logger.info("Building BitNet inference engine...")
    let buildResult = await runCommand("conda", arguments: [
        "run", "-n", condaEnvName, "python", "setup_env.py",
        "-md", "models/BitNet-b1.58-2B-4T", "-q", "i2_s"
    ], workingDirectory: repoDir)
    guard buildResult.exitCode == 0 else {
        let msg = "Build failed: \(String(buildResult.output.suffix(500)))"
        installState = .failed(msg)
        throw BitNetError.installFailed(msg)
    }
    installState = .installing(stage: .build, progress: 1.0)

    installState = .installed
    scanInstalledModels()
    logger.info("BitNet installation complete")
}

func uninstall() throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: repoDir.path) {
        try fm.removeItem(at: repoDir)
    }
    // Remove conda environment
    Task {
        _ = await runCommand("conda", arguments: ["env", "remove", "-n", condaEnvName, "-y"])
    }
    installState = .notInstalled
    installedModels = []
}
```

- [ ] **Step 5: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/BitNetService.swift
git commit -m "feat: add BitNetService with prerequisites checking and installation"
```

### Task 4: BitNetService — Model Download + Inference

**Files:**
- Modify: `Gus/Services/BitNetService.swift`

- [ ] **Step 1: Implement pull() for model downloads**

Add to BitNetService:

```swift
// MARK: - Model Management

func pull(modelID: String, onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
    guard case .installed = installState else {
        throw BitNetError.notInstalled
    }

    guard let catalogEntry = BitNetCatalogEntry.catalog.first(where: { $0.id == modelID }) else {
        throw BitNetError.downloadFailed("Unknown model: \(modelID)")
    }

    let dirName = modelID.components(separatedBy: "/").last?
        .replacingOccurrences(of: "-gguf", with: "") ?? modelID

    onProgress(0.0, "Starting download...")
    logger.info("Downloading BitNet model: \(modelID)")

    // huggingface-cli download writes progress to stderr
    let result = await runCommand("conda", arguments: [
        "run", "-n", condaEnvName,
        "huggingface-cli", "download", modelID,
        "--local-dir", modelsDir.appendingPathComponent(dirName).path
    ])

    if result.exitCode != 0 {
        let msg = "Download failed: \(String(result.output.suffix(300)))"
        throw BitNetError.downloadFailed(msg)
    }

    onProgress(1.0, "Complete")
    logger.info("Downloaded model: \(modelID)")
    scanInstalledModels()
}

func delete(modelID: String) throws {
    let dirName = modelID.components(separatedBy: "/").last?
        .replacingOccurrences(of: "-gguf", with: "") ?? modelID
    let modelDir = modelsDir.appendingPathComponent(dirName)

    let fm = FileManager.default
    if fm.fileExists(atPath: modelDir.path) {
        try fm.removeItem(at: modelDir)
    }

    logger.info("Deleted model: \(modelID)")
    scanInstalledModels()
}

func isModelInstalled(_ modelID: String) -> Bool {
    installedModels.contains { $0.id == modelID }
}
```

- [ ] **Step 2: Implement generate() for inference**

Add to BitNetService:

```swift
// MARK: - Inference

func generate(model: String, prompt: String, system: String? = nil) async throws -> GenerateResponse {
    guard case .installed = installState else {
        throw BitNetError.notInstalled
    }

    guard let installedModel = installedModels.first(where: {
        $0.id == model || $0.path.contains(model)
    }) else {
        throw BitNetError.inferenceFailed("Model not found: \(model)")
    }

    // Write prompt to temp file to avoid shell injection
    let tempDir = FileManager.default.temporaryDirectory
    let promptFile = tempDir.appendingPathComponent("gus-bitnet-prompt-\(UUID().uuidString).txt")
    let fullPrompt: String
    if let system {
        fullPrompt = "System: \(system)\n\nUser: \(prompt)"
    } else {
        fullPrompt = prompt
    }
    try fullPrompt.write(to: promptFile, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: promptFile) }

    let startTime = Date()

    // Run inference with timeout
    let result = await runCommandWithTimeout(
        "conda", arguments: [
            "run", "-n", condaEnvName,
            "python", "run_inference.py",
            "-m", installedModel.path,
            "-p", fullPrompt,
            "-t", "0.7"
        ],
        workingDirectory: repoDir,
        timeout: inferenceTimeout
    )

    let duration = Date().timeIntervalSince(startTime)

    guard result.exitCode == 0 else {
        if result.timedOut {
            throw BitNetError.timeout
        }
        throw BitNetError.inferenceFailed(String(result.output.suffix(300)))
    }

    // Parse output — BitNet prints the generated text to stdout
    // Strip any prompt echo and metadata lines
    let responseText = parseInferenceOutput(result.output)

    return GenerateResponse(
        response: responseText,
        promptEvalCount: 0, // BitNet doesn't report these in the same format
        evalCount: estimateTokenCount(responseText),
        totalDuration: Int64(duration * 1_000_000_000)
    )
}

private func parseInferenceOutput(_ output: String) -> String {
    // BitNet's run_inference.py outputs the generated text
    // Filter out metadata/logging lines
    let lines = output.components(separatedBy: "\n")
    let filtered = lines.filter { line in
        !line.hasPrefix("llama_") &&
        !line.hasPrefix("main:") &&
        !line.hasPrefix("system_info:") &&
        !line.hasPrefix("sampling:") &&
        !line.hasPrefix("generate:") &&
        !line.isEmpty
    }
    return filtered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
}

private func estimateTokenCount(_ text: String) -> Int {
    // Rough estimate: ~4 chars per token for English
    max(1, text.count / 4)
}
```

- [ ] **Step 3: Implement runCommandWithTimeout()**

Add to BitNetService:

```swift
private struct CommandResult: Sendable {
    let output: String
    let exitCode: Int32
    let timedOut: Bool
}

private func runCommandWithTimeout(
    _ command: String,
    arguments: [String] = [],
    workingDirectory: URL? = nil,
    timeout: TimeInterval
) async -> CommandResult {
    await withCheckedContinuation { continuation in
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = [command] + arguments
        if let wd = workingDirectory {
            proc.currentDirectoryURL = wd
        }
        let pipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = errPipe

        var didResume = false
        let resumeLock = NSLock()

        // Timeout watchdog
        let timeoutWork = DispatchWorkItem {
            resumeLock.lock()
            guard !didResume else { resumeLock.unlock(); return }
            didResume = true
            resumeLock.unlock()
            proc.terminate()
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outData, encoding: .utf8) ?? ""
            continuation.resume(returning: CommandResult(output: output, exitCode: -1, timedOut: true))
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

        proc.terminationHandler = { _ in
            timeoutWork.cancel()
            resumeLock.lock()
            guard !didResume else { resumeLock.unlock(); return }
            didResume = true
            resumeLock.unlock()
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outData, encoding: .utf8) ?? ""
            let errOutput = String(data: errData, encoding: .utf8) ?? ""
            continuation.resume(returning: CommandResult(
                output: output + errOutput, exitCode: proc.terminationStatus, timedOut: false
            ))
        }
        do {
            try proc.run()
        } catch {
            timeoutWork.cancel()
            resumeLock.lock()
            guard !didResume else { resumeLock.unlock(); return }
            didResume = true
            resumeLock.unlock()
            continuation.resume(returning: CommandResult(
                output: error.localizedDescription, exitCode: -1, timedOut: false
            ))
        }
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/BitNetService.swift
git commit -m "feat: add model download and inference to BitNetService"
```

## Chunk 3: Router Integration (Tasks 5–6)

### Task 5: APIProviderExecutor — callBitNet()

**Files:**
- Modify: `Gus/Services/APIProviderExecutor.swift` (switch at lines 49-68, callOllama pattern at lines 145-187)

- [ ] **Step 1: Add .bitnet case to the switch in execute()**

Find the switch on provider (around line 49). Before the `default:` case, add:

```swift
case .bitnet:
    let (content, usage) = try await callBitNet(model: effectiveModel, prompt: prompt)
    rawOutput = content
    tokenUsage = usage
```

- [ ] **Step 2: Implement callBitNet() static method**

Add after `callOllama()` (after around line 187):

```swift
private static func callBitNet(model: String, prompt: String) async throws -> (content: String, usage: TokenUsage) {
    // BitNet inference goes through BitNetService which must be accessed differently
    // since APIProviderExecutor is static. Use the shared instance pattern.
    // For now, call the conda process directly (same as BitNetService.generate but static).

    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    let repoDir = appSupport.appendingPathComponent("Gus/bitnet/BitNet")

    // Find the model gguf file
    let modelsDir = repoDir.appendingPathComponent("models")
    let fm = FileManager.default

    // Search for the gguf file matching the model name
    var ggufPath: String?
    if let dirs = try? fm.contentsOfDirectory(atPath: modelsDir.path) {
        for dir in dirs {
            let dirPath = modelsDir.appendingPathComponent(dir)
            if let files = try? fm.contentsOfDirectory(atPath: dirPath.path) {
                if let gguf = files.first(where: { $0.hasSuffix(".gguf") }) {
                    ggufPath = dirPath.appendingPathComponent(gguf).path
                    break
                }
            }
        }
    }

    guard let modelPath = ggufPath else {
        return (content: "Error: BitNet model not found", usage: TokenUsage(inputTokens: 0, outputTokens: 0))
    }

    // Write prompt to temp file
    let promptFile = fm.temporaryDirectory.appendingPathComponent("gus-bitnet-\(UUID().uuidString).txt")
    try prompt.write(to: promptFile, atomically: true, encoding: .utf8)
    defer { try? fm.removeItem(at: promptFile) }

    let result: (output: String, exitCode: Int32) = await withCheckedContinuation { continuation in
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["conda", "run", "-n", "gus-bitnet",
                         "python", "run_inference.py", "-m", modelPath, "-p", prompt, "-t", "0.7"]
        proc.currentDirectoryURL = repoDir
        let pipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = errPipe
        proc.terminationHandler = { _ in
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outData, encoding: .utf8) ?? ""
            let errOutput = String(data: errData, encoding: .utf8) ?? ""
            continuation.resume(returning: (output: output + errOutput, exitCode: proc.terminationStatus))
        }
        do {
            try proc.run()
        } catch {
            continuation.resume(returning: (output: error.localizedDescription, exitCode: -1))
        }
    }

    guard result.exitCode == 0 else {
        return (content: "Error: \(String(result.output.suffix(300)))",
                usage: TokenUsage(inputTokens: 0, outputTokens: 0))
    }

    // Filter metadata lines from output
    let lines = result.output.components(separatedBy: "\n")
    let filtered = lines.filter { line in
        !line.hasPrefix("llama_") && !line.hasPrefix("main:") &&
        !line.hasPrefix("system_info:") && !line.hasPrefix("sampling:") &&
        !line.hasPrefix("generate:") && !line.isEmpty
    }
    let content = filtered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

    let estimatedTokens = max(1, content.count / 4)
    let estimatedPromptTokens = max(1, prompt.count / 4)

    return (content: content, usage: TokenUsage(
        inputTokens: estimatedPromptTokens, outputTokens: estimatedTokens
    ))
}
```

- [ ] **Step 3: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/APIProviderExecutor.swift
git commit -m "feat: add .bitnet case and callBitNet() to APIProviderExecutor"
```

### Task 6: ModelRouter + FallbackChainExecutor Integration

**Files:**
- Modify: `Gus/Services/ModelRouter.swift` (lines 12-19 for properties, lines 105-169 for availableModels)
- Modify: `Gus/Services/FallbackChainExecutor.swift` (line 76 for tier ternary)

- [ ] **Step 1: Add bitNetService property to ModelRouter**

In `ModelRouter.swift`, after the existing optional properties (around line 19), add:

```swift
var bitNetService: BitNetService?
```

- [ ] **Step 2: Add BitNet models to availableModels()**

In `ModelRouter.availableModels()` (around line 105), after the Ollama models block (after line 130) and before the cloud providers block (line 133), add:

```swift
// 1b. BitNet local models
if let bitnet = bitNetService, case .installed = bitnet.installState {
    for installed in bitnet.installedModels {
        models.append(ModelOption(
            provider: .bitnet, model: installed.id, apiKey: "", tier: .local,
            capabilityScore: 0.3
        ))
    }
}
```

- [ ] **Step 3: Fix FallbackChainExecutor tier ternary**

In `FallbackChainExecutor.swift`, find the tier assignment in `buildChain()` (around line 76). Replace the ternary:

```swift
// Before:
tier: pref.provider == .ollama ? .local : (pref.provider == .gemini ? .cloudCheap : .cloudPremium)
// After:
tier: Self.tierFor(pref.provider)
```

Add a static helper method to FallbackChainExecutor:

```swift
private static func tierFor(_ provider: LLMProvider) -> ModelRouter.ModelTier {
    switch provider {
    case .ollama, .bitnet: return .local
    case .gemini: return .cloudCheap
    default: return .cloudPremium
    }
}
```

- [ ] **Step 4: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/ModelRouter.swift Gus/Services/FallbackChainExecutor.swift
git commit -m "feat: integrate BitNet into ModelRouter and FallbackChainExecutor"
```

## Chunk 4: UI + Wiring (Tasks 7–9)

### Task 7: LocalModelsViewModel — BitNet State + Methods

**Files:**
- Modify: `Gus/ViewModels/LocalModelsViewModel.swift` (108 lines total)

- [ ] **Step 1: Add BitNetService dependency and state**

After the existing `ollamaService` property (line 26), add:

```swift
var bitNetService: BitNetService?
```

After the existing state properties (around line 22), add:

```swift
var bitnetDownloadProgress: [String: Double] = [:]
var bitnetDownloadStatus: [String: String] = [:]
```

- [ ] **Step 2: Add checkBitNetStatus() method**

After `checkOllamaStatus()` (after line 43):

```swift
@MainActor
func checkBitNetStatus() async {
    bitNetService?.checkInstallState()
}
```

- [ ] **Step 3: Add installBitNet() method**

```swift
@MainActor
func installBitNet() async {
    guard let service = bitNetService else { return }
    errorMessage = nil
    do {
        try await service.install()
    } catch {
        errorMessage = error.localizedDescription
    }
}
```

- [ ] **Step 4: Add installBitNetModel() and removeBitNetModel() methods**

```swift
@MainActor
func installBitNetModel(modelID: String) async {
    guard let service = bitNetService else { return }
    guard bitnetDownloadProgress[modelID] == nil else { return }
    bitnetDownloadProgress[modelID] = 0.0
    bitnetDownloadStatus[modelID] = "Starting download..."
    errorMessage = nil

    do {
        try await service.pull(modelID: modelID) { [weak self] progress, status in
            Task { @MainActor [weak self] in
                self?.bitnetDownloadProgress[modelID] = progress
                self?.bitnetDownloadStatus[modelID] = status
            }
        }
        bitnetDownloadProgress.removeValue(forKey: modelID)
        bitnetDownloadStatus.removeValue(forKey: modelID)
    } catch {
        bitnetDownloadProgress.removeValue(forKey: modelID)
        bitnetDownloadStatus.removeValue(forKey: modelID)
        errorMessage = error.localizedDescription
    }
}

@MainActor
func removeBitNetModel(modelID: String) async {
    guard let service = bitNetService else { return }
    errorMessage = nil
    do {
        try service.delete(modelID: modelID)
    } catch {
        errorMessage = "Failed to remove \(modelID): \(error.localizedDescription)"
    }
}
```

- [ ] **Step 5: Add BitNet helper methods**

```swift
func isBitNetModelInstalled(_ modelID: String) -> Bool {
    bitNetService?.isModelInstalled(modelID) ?? false
}

func isBitNetModelDownloading(_ modelID: String) -> Bool {
    bitnetDownloadProgress[modelID] != nil
}
```

- [ ] **Step 6: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 7: Commit**

```bash
git add Gus/ViewModels/LocalModelsViewModel.swift
git commit -m "feat: add BitNet state and methods to LocalModelsViewModel"
```

### Task 8: LocalModelsSettingsPane — BitNet UI

**Files:**
- Modify: `Gus/Views/Settings/LocalModelsSettingsPane.swift` (237 lines total)

- [ ] **Step 1: Add BitNet sections to the body**

In the body (around line 14), after the Ollama sections and before the error display, add the BitNet sections. Find the closing brace of the `if viewModel.ollamaRunning { ... } else { ... }` block and add after it:

```swift
Divider()
    .padding(.vertical, 8)

// MARK: - BitNet
bitnetStatusSection

if let service = viewModel.bitNetService,
   case .installed = service.installState {
    if !service.installedModels.isEmpty {
        bitnetInstalledSection
    }
    bitnetCatalogSection
}
```

- [ ] **Step 2: Implement bitnetStatusSection**

Add as a computed property to the view:

```swift
@ViewBuilder
private var bitnetStatusSection: some View {
    VStack(alignment: .leading, spacing: 12) {
        HStack {
            Text("BitNet (1-bit LLMs)")
                .font(.headline)
            Spacer()

            if let service = viewModel.bitNetService {
                switch service.installState {
                case .notInstalled:
                    Label("Not Installed", systemImage: "circle")
                        .foregroundStyle(.secondary)
                case .installing(let stage, let progress):
                    HStack(spacing: 8) {
                        ProgressView(value: progress)
                            .frame(width: 80)
                        Text(stage.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .installed:
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .failed(let message):
                    Label("Failed", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .help(message)
                }
            }
        }

        if let service = viewModel.bitNetService {
            switch service.installState {
            case .notInstalled:
                bitnetInstallGuide
            case .failed:
                HStack {
                    Button("Retry Installation") {
                        Task { await viewModel.installBitNet() }
                    }
                    Button("Clean & Retry") {
                        Task {
                            try? service.uninstall()
                            await viewModel.installBitNet()
                        }
                    }
                    .foregroundStyle(.red)
                }
            default:
                EmptyView()
            }
        }
    }
}
```

- [ ] **Step 3: Implement bitnetInstallGuide**

```swift
@ViewBuilder
private var bitnetInstallGuide: some View {
    VStack(alignment: .leading, spacing: 8) {
        Text("BitNet runs large AI models efficiently on your CPU using 1-bit quantization.")
            .font(.subheadline)
            .foregroundStyle(.secondary)

        Text("Prerequisites:")
            .font(.subheadline)
            .fontWeight(.medium)

        VStack(alignment: .leading, spacing: 4) {
            Label("git (xcode-select --install)", systemImage: "terminal")
            Label("CMake (brew install cmake)", systemImage: "terminal")
            Label("Clang (xcode-select --install)", systemImage: "terminal")
            Label("conda (brew install miniforge)", systemImage: "terminal")
        }
        .font(.caption)
        .foregroundStyle(.secondary)

        Button("Install BitNet") {
            Task { await viewModel.installBitNet() }
        }
        .buttonStyle(.borderedProminent)
    }
    .padding()
    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
}
```

- [ ] **Step 4: Implement bitnetInstalledSection and bitnetCatalogSection**

```swift
@ViewBuilder
private var bitnetInstalledSection: some View {
    VStack(alignment: .leading, spacing: 8) {
        Text("BitNet Models Installed (\(viewModel.bitNetService?.installedModels.count ?? 0))")
            .font(.subheadline)
            .fontWeight(.medium)

        if let models = viewModel.bitNetService?.installedModels {
            ForEach(models) { model in
                HStack {
                    VStack(alignment: .leading) {
                        Text(model.name)
                            .fontWeight(.medium)
                        Text(model.displaySize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove", role: .destructive) {
                        Task { await viewModel.removeBitNetModel(modelID: model.id) }
                    }
                    .font(.caption)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

@ViewBuilder
private var bitnetCatalogSection: some View {
    VStack(alignment: .leading, spacing: 8) {
        Text("BitNet Model Catalog")
            .font(.subheadline)
            .fontWeight(.medium)

        ForEach(BitNetCatalogEntry.catalog) { entry in
            bitnetModelCard(entry)
        }
    }
}

@ViewBuilder
private func bitnetModelCard(_ entry: BitNetCatalogEntry) -> some View {
    HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.name)
                    .fontWeight(.medium)
                Text("\(entry.parameterCount) · \(String(format: "%.1f GB", entry.sizeGB))")
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
                Text(entry.quantization)
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.blue.opacity(0.15), in: Capsule())
            }
            Text(entry.description)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Best for: \(entry.bestFor)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Spacer()

        if viewModel.isBitNetModelDownloading(entry.id) {
            VStack {
                ProgressView(value: viewModel.bitnetDownloadProgress[entry.id] ?? 0)
                    .frame(width: 80)
                Text(viewModel.bitnetDownloadStatus[entry.id] ?? "")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else if viewModel.isBitNetModelInstalled(entry.id) {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        } else {
            Button("Install") {
                Task { await viewModel.installBitNetModel(modelID: entry.id) }
            }
            .font(.caption)
        }
    }
    .padding(8)
    .background(Color.secondary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
}
```

- [ ] **Step 5: Add .task modifier for BitNet status check**

In the existing `.task` modifier (around line 45), add BitNet status check:

```swift
.task {
    await viewModel.checkOllamaStatus()
    await viewModel.checkBitNetStatus()
}
```

- [ ] **Step 6: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 7: Commit**

```bash
git add Gus/Views/Settings/LocalModelsSettingsPane.swift
git commit -m "feat: add BitNet status, catalog, and install UI to LocalModelsSettingsPane"
```

### Task 9: Wiring — GusApp, SettingsView, AgentScheduler

**Files:**
- Modify: `Gus/GusApp.swift` (lines 13-17 for properties, lines 114-118 for wiring, lines 218-228 for SettingsView)
- Modify: `Gus/Views/Settings/SettingsView.swift` (lines 27-34 for parameters, lines 51-79 for routing)
- Modify: `Gus/Services/AgentScheduler.swift` (lines 9-20 for properties, lines 1290-1298 and 1320-1327 for ModelRouter injection)

- [ ] **Step 1: Add BitNetService to GusApp**

In `GusApp.swift`, after `private let healthTracker = ProviderHealthTracker()` (line 17), add:

```swift
private let bitNetService = BitNetService()
```

- [ ] **Step 2: Wire BitNetService to AgentScheduler**

In `GusApp.init()`, after the existing routing services wiring (after line 118 where `learningService` is set), add:

```swift
vm.agentScheduler.bitNetService = bitNetService
```

- [ ] **Step 3: Pass BitNetService to SettingsView**

In the `Settings` scene (around line 218), add `bitNetService` parameter:

```swift
Settings {
    SettingsView(
        agentScheduler: menuBarViewModel?.agentScheduler,
        whatsAppService: menuBarViewModel?.whatsAppService,
        oauthService: menuBarViewModel?.oauthService,
        idleDetectionService: menuBarViewModel?.idleDetectionService,
        calendarService: menuBarViewModel?.calendarService,
        ollamaService: menuBarViewModel?.ollamaService,
        bitNetService: bitNetService
    )
    .modelContainer(container)
}
```

- [ ] **Step 4: Add bitNetService to SettingsView**

In `SettingsView.swift`, after the `ollamaService` property (around line 34), add:

```swift
var bitNetService: BitNetService?
```

In the `.localModels` case of the settings routing switch, update to pass bitNetService. Find where `LocalModelsSettingsPane` is created and update the `LocalModelsViewModel` to include `bitNetService`:

```swift
case .localModels:
    if let ollama = ollamaService {
        let vm = LocalModelsViewModel(ollamaService: ollama)
        vm.bitNetService = bitNetService
        LocalModelsSettingsPane(viewModel: vm)
    }
```

- [ ] **Step 5: Add bitNetService to AgentScheduler**

In `AgentScheduler.swift`, after `var learningService: ModelLearningService?` (around line 20), add:

```swift
var bitNetService: BitNetService?
```

- [ ] **Step 6: Inject BitNetService into ModelRouter at both pipeline creation sites**

In `AgentScheduler.swift`, find the first ModelRouter injection site (around line 1293-1296). After `pipeline.modelRouter?.learningService = learningService`, add:

```swift
pipeline.modelRouter?.bitNetService = bitNetService
```

Find the second ModelRouter injection site (around line 1323-1326). Add the same line after `learningService`:

```swift
pipeline.modelRouter?.bitNetService = bitNetService
```

- [ ] **Step 7: Build and verify**

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 8: Commit**

```bash
git add Gus/GusApp.swift Gus/Views/Settings/SettingsView.swift Gus/Services/AgentScheduler.swift
git commit -m "feat: wire BitNetService into GusApp, SettingsView, and AgentScheduler"
```

---

## Verification

1. `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build`
2. Open app → Settings → Local Models → verify BitNet section appears below Ollama
3. Verify prerequisites check: if conda is missing, see install guidance
4. Click "Install BitNet" → verify multi-stage progress (clone → conda → pip → build)
5. After install, verify model catalog shows BitNet b1.58 2B with Install button
6. Install the model → verify download progress, then "Installed" badge
7. Verify ModelRouter logs show BitNet in available models (Console.app, filter "ModelRouter")
8. Run a simple agent task → verify BitNet can be assigned to low-complexity steps
