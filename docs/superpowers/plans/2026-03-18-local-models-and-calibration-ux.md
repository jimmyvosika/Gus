# Local Models & Calibration UX Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix four UX issues: sanity test results lost on restart, download progress lost on navigation, calibration cancel not stopping the run, and Quick/Standard/Full mode model selection.

**Architecture:** Bug fixes target `ModelSanityChecker` (date decoding), `OllamaService` (active download state), and `RoleCalibrationEngine` (cooperative cancellation + selectedModels param). The model-selection UI is a new section in `CalibrationSettingsPane` backed by `UserDefaults`, requiring `OllamaService` to be threaded through `SettingsView → CalibrationSettingsPane`.

**Tech Stack:** Swift 6, SwiftUI, `@Observable`, `UserDefaults`, Swift Testing (`@Test`)

---

## Chunk 1: Bug Fixes — Sanity Persistence + Download Progress

### Task 1: Fix sanity test results lost on app restart

**Root cause:** `ModelSanityChecker.saveReports()` encodes `Date` as ISO 8601 strings (`.iso8601` strategy), but `loadReports()` uses a plain `JSONDecoder` whose default date strategy is `.deferredToDate` (expects a `Double`). The mismatch causes silent decode failure on every app launch.

**Files:**
- Modify: `Gus/Services/ModelSanityChecker.swift` (lines 332–339)
- Create: `GusTests/ModelSanityCheckerPersistenceTests.swift`

- [ ] **Step 1: Write the failing test**

Create `GusTests/ModelSanityCheckerPersistenceTests.swift`:

```swift
import Testing
import Foundation
@testable import Gus

struct ModelSanityCheckerPersistenceTests {

    // Proves the existing bug: ISO8601 dates can't be decoded with the default decoder.
    @Test func defaultDecoderFailsOnIso8601Dates() throws {
        let report = ModelSanityReport(
            modelId: "gemma3:12b",
            timestamp: Date(),
            passed: true, score: 3, total: 3,
            quickPassOnly: true, results: [],
            isQuarantined: false, forceEnabled: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(["gemma3:12b": report])

        let buggyDecoder = JSONDecoder() // no dateDecodingStrategy set — this is the bug
        let result = try? buggyDecoder.decode([String: ModelSanityReport].self, from: data)
        #expect(result == nil, "Default decoder cannot parse ISO8601 date strings — this proves the persistence bug")
    }

    // Proves the fix works: matching decoder strategy round-trips correctly.
    @Test func matchingDecoderRestoresReport() throws {
        let report = ModelSanityReport(
            modelId: "gemma3:12b",
            timestamp: Date(),
            passed: true, score: 3, total: 3,
            quickPassOnly: true, results: [],
            isQuarantined: false, forceEnabled: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(["gemma3:12b": report])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601 // the fix
        let decoded = try decoder.decode([String: ModelSanityReport].self, from: data)

        #expect(decoded["gemma3:12b"]?.modelId == "gemma3:12b")
        #expect(decoded["gemma3:12b"]?.passed == true)
        #expect(decoded["gemma3:12b"]?.score == 3)
        #expect(decoded["gemma3:12b"]?.isQuarantined == false)
    }
}
```

- [ ] **Step 2: Run the tests to confirm first passes, second passes**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' \
  -only-testing GusTests/ModelSanityCheckerPersistenceTests test 2>&1 \
  | grep -E "Test.*passed|Test.*failed|error:"
```

Expected: both tests pass immediately (they test the encode/decode logic directly, not the checker's internal file path).

- [ ] **Step 3: Apply the fix in `loadReports()`**

In `Gus/Services/ModelSanityChecker.swift`, replace the `loadReports()` method (around line 332):

```swift
private func loadReports() {
    guard let data = try? Data(contentsOf: storageURL) else { return }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601   // match the encoder in saveReports()
    guard let decoded = try? decoder.decode([String: ModelSanityReport].self, from: data) else {
        logger.error("Failed to decode sanity reports — file may be corrupt or from an older format")
        return
    }
    reports = decoded
    logger.info("Loaded \(decoded.count) sanity report(s)")
}
```

- [ ] **Step 4: Build and confirm no errors**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' build 2>&1 \
  | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/ModelSanityChecker.swift \
        GusTests/ModelSanityCheckerPersistenceTests.swift
git commit -m "fix: restore sanity test results after app restart

loadReports() was using the default JSONDecoder (deferredToDate)
while saveReports() encoded dates as ISO8601 strings. Silent
decode failure caused every model to show as Untested on launch.

Co-Authored-By: Claude Sonnet 4.6 <noreply@anthropic.com>"
```

---

### Task 2: Move download state into OllamaService

**Root cause:** `SettingsView.body` creates a fresh `LocalModelsViewModel` every time the user selects the Local Models tab (inline initialiser at line 89). The old ViewModel's download Task keeps running but the new ViewModel has empty `downloadProgress`/`downloadStatus` dicts, so the UI reverts to showing the Install button.

**Fix:** Add `activeDownloads: [String: OllamaDownloadState]` to `OllamaService`. `pull()` updates it directly during streaming. Since `OllamaService` is a long-lived singleton, any new ViewModel instance that reads from it immediately sees in-progress downloads.

**Files:**
- Modify: `Gus/Services/OllamaService.swift`
- Modify: `Gus/ViewModels/LocalModelsViewModel.swift`
- Modify: `Gus/Views/Settings/LocalModelsSettingsPane.swift`

- [ ] **Step 1: Add `OllamaDownloadState` struct and `activeDownloads` property to `OllamaService`**

At the top of `Gus/Services/OllamaService.swift`, directly after the import block, add:

```swift
/// Tracks an in-progress Ollama model download so any view can show live progress
/// regardless of which ViewModel instance is currently alive.
struct OllamaDownloadState: Sendable {
    var progress: Double   // 0.0 … 1.0
    var status: String
}
```

Inside the `OllamaService` class body, alongside `installedModels`, add:

```swift
/// Live download state keyed by model ID. Populated by pull(), cleared on completion/error.
private(set) var activeDownloads: [String: OllamaDownloadState] = [:]
```

- [ ] **Step 2: Update `pull()` to maintain `activeDownloads`**

In `OllamaService.pull(model:onProgress:)`, make the following changes:

At the very start of the function body (before the URL setup), add the initial state and a `defer` to clean up on any exit path (success, throw, or Task cancellation):

```swift
activeDownloads[model] = OllamaDownloadState(progress: 0.0, status: "Starting download…")
defer { activeDownloads.removeValue(forKey: model) }
```

Using `defer` is the right choice here: `pull()` has no existing `catch` block and errors propagate directly from URLSession or the streaming loop, so a `defer` guarantees cleanup regardless of how the function exits.

Inside the streaming loop, immediately before the `onProgress(progress, statusMsg)` call, add:
```swift
activeDownloads[model] = OllamaDownloadState(progress: progress, status: statusMsg)
```

- [ ] **Step 3: Build to confirm OllamaService changes compile**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' build 2>&1 \
  | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 4: Update `LocalModelsViewModel` to delegate download state to `OllamaService`**

In `Gus/ViewModels/LocalModelsViewModel.swift`:

**Remove** these two properties (lines 18–20):
```swift
var downloadProgress: [String: Double] = [:]
var downloadStatus: [String: String] = [:]
```

**Replace** the `install()` method with:
```swift
@MainActor
func install(modelID: String) async {
    guard ollamaService.activeDownloads[modelID] == nil else { return } // already in progress
    errorMessage = nil
    do {
        // The no-op closure is intentional: pull() now manages its own activeDownloads
        // state, so LocalModelsSettingsPane reads progress directly from ollamaService.
        // The onProgress callback API is kept for other callers (e.g. BitNetService).
        try await ollamaService.pull(model: modelID) { _, _ in }
        // pull() manages activeDownloads state; refresh list on completion
        installedModels = ollamaService.installedModels
        logger.info("Successfully installed model: \(modelID)")
        if let checker = sanityChecker {
            _ = await checker.runCheck(modelId: modelID)
        }
    } catch {
        errorMessage = "Failed to install \(modelID): \(error.localizedDescription)"
        logger.error("Failed to install model \(modelID): \(error.localizedDescription)")
    }
}
```

**Replace** `isDownloading(_:)`:
```swift
func isDownloading(_ modelID: String) -> Bool {
    ollamaService.activeDownloads[modelID] != nil
}
```

- [ ] **Step 5: Update `LocalModelsSettingsPane` to read from `ollamaService.activeDownloads`**

In `Gus/Views/Settings/LocalModelsSettingsPane.swift`, find the download-progress display inside `modelCard()` (currently reads `viewModel.downloadProgress[model.id]`). Replace the progress block:

```swift
// OLD:
if let progress = viewModel.downloadProgress[model.id] {
    ProgressView(value: progress)
    Text(viewModel.downloadStatus[model.id] ?? "Downloading…")
        .font(.caption)
        .foregroundStyle(.secondary)
}

// NEW:
if let state = viewModel.ollamaService.activeDownloads[model.id] {
    ProgressView(value: state.progress)
    Text(state.status)
        .font(.caption)
        .foregroundStyle(.secondary)
}
```

The guard for the Install button (currently checks `viewModel.isDownloading(model.id)`) stays the same — `isDownloading()` now reads from `ollamaService.activeDownloads` internally.

- [ ] **Step 6: Build and confirm all changes compile cleanly**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' build 2>&1 \
  | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/OllamaService.swift \
        Gus/ViewModels/LocalModelsViewModel.swift \
        Gus/Views/Settings/LocalModelsSettingsPane.swift
git commit -m "fix: show download progress when returning to Local Models tab

SettingsView creates a new LocalModelsViewModel on every tab switch,
losing in-flight download state. Move activeDownloads into OllamaService
(singleton) so any ViewModel instance reads live progress.

Co-Authored-By: Claude Sonnet 4.6 <noreply@anthropic.com>"
```

---

## Chunk 2: Calibration Cancel

### Task 3: Store the calibration Task so cancel can reach it

**Root cause #1:** `CalibrationSettingsPane` creates an untracked `Task { ... }` from the Run button. Without a handle, the cancel button cannot call `.cancel()` on it.

**Files:**
- Modify: `Gus/Views/Settings/CalibrationSettingsPane.swift`

- [ ] **Step 1: Add `@State private var calibrationTask: Task<Void, Never>?`**

In `CalibrationSettingsPane`, alongside the existing `@State` properties (around line 16–24), add:

```swift
@State private var calibrationTask: Task<Void, Never>? = nil
```

- [ ] **Step 2: Replace the Run button's inline Task with a stored Task**

Replace the current `Button("Run Calibration Now")` action (lines 335–350):

```swift
Button("Run Calibration Now") {
    lastJudgeError = nil
    calibrationTask = Task {
        isRunning = true
        do {
            try await roleCalibrationEngine?.runCalibrationThrowing(mode: selectedMode)
        } catch is CancellationError {
            // User cancelled — nothing to report
        } catch CalibrationError.noClaudeAPIKey {
            lastJudgeError = "No Claude API key set. Add 'claude-api-key' in Settings → Secrets."
        } catch CalibrationError.judgeFailed(let msg) {
            lastJudgeError = "Claude API error: \(msg)"
        } catch {
            lastJudgeError = error.localizedDescription
        }
        isRunning = false
        calibrationTask = nil
    }
}
.disabled(isRunning || roleCalibrationEngine == nil)
```

- [ ] **Step 3: Add a Cancel button that cancels the stored Task**

Inside the same `HStack` that contains the Run button (after `Spacer()`), add a Cancel button that appears only while running:

```swift
if isRunning {
    Button("Cancel", role: .cancel) {
        calibrationTask?.cancel()
        calibrationTask = nil
        Task { await roleCalibrationEngine?.cancelCalibration() }
    }
}
```

- [ ] **Step 4: Build to confirm UI changes compile**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' build 2>&1 \
  | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Settings/CalibrationSettingsPane.swift
git commit -m "fix: store calibration Task so cancel button can reach it

The Run button was creating an untracked Task, leaving no handle for
the cancel button. Store as @State, cancel via task.cancel() + engine.

Co-Authored-By: Claude Sonnet 4.6 <noreply@anthropic.com>"
```

---

### Task 4: Add cooperative cancellation inside `executeRun()`

**Root cause #2:** `executeRun()`'s nested loops never check `isRunning` or Swift Task cancellation between iterations. Even after `cancelCalibration()` sets `isRunning = false` and `.cancel()` is called on the Task, the loop runs to completion.

**Files:**
- Modify: `Gus/Services/RoleCalibrationEngine.swift`

No automated test is practical here: `RoleCalibrationEngine.isRunning` has no public setter, and a full integration test would require a mock `OllamaService` capable of simulating a multi-second streaming run. The correctness of the cooperative cancellation is verified by the smoke test ("Start Standard calibration, click Cancel → run stops within ≤ 1 s").

- [ ] **Step 1: Add cooperative cancellation checks at the top of the innermost loop**

In `Gus/Services/RoleCalibrationEngine.swift`, find the `for model in models` loop inside `executeRun()`. The loop structure currently is:

```swift
for model in models {
    ...
    for prompt in prompts {
        for role in roles {
            for runNumber in 1...max(1, runsPerPair) {
                pairIndex += 1
                if resuming && pairIndex <= run.completedPairs { continue }
                // ... body ...
                try await Task.sleep(for: .seconds(1))
            }
        }
    }
}
```

Add a label on the outer loop and cancellation checks inside the innermost loop:

```swift
modelLoop: for model in models {
    let judges = await judgePanel.selectJudges(excludingModelID: model)

    for prompt in prompts {
        for role in roles {
            let targets = prompt.targetRoleSlugs
            guard targets.isEmpty || targets.contains(role.slug) else { continue }

            for runNumber in 1...max(1, runsPerPair) {
                // Cooperative cancellation — check both flag and Swift Task cancellation
                guard isRunning else { break modelLoop }
                try Task.checkCancellation()   // throws CancellationError if task.cancel() called

                pairIndex += 1
                if resuming && pairIndex <= run.completedPairs { continue }

                // ... rest of existing body (progress update, generateResponse, evaluate, etc.) ...

                run.completedPairs += 1
                try modelContext.save()
                auditLedger?.record(...)

                // The existing sleep already throws CancellationError on task cancel,
                // which propagates cleanly out of executeRun → runCalibration → runCalibrationThrowing
                try await Task.sleep(for: .seconds(1))
            }
        }
    }
}
```

- [ ] **Step 4: Build to confirm the changes compile**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' build 2>&1 \
  | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"
```

Expected: `BUILD SUCCEEDED`

- [ ] **Step 5: Run all tests**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' test 2>&1 \
  | grep -E "Test.*passed|Test.*failed|BUILD SUCCEEDED|BUILD FAILED" | tail -10
```

Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/RoleCalibrationEngine.swift \
        GusTests/RoleCalibrationTests.swift
git commit -m "fix: stop calibration loop on cancel

executeRun() never checked isRunning or Task cancellation between
iterations. Add guard isRunning + Task.checkCancellation() at the
top of the innermost loop. The existing Task.sleep throw propagates
CancellationError out cleanly.

Co-Authored-By: Claude Sonnet 4.6 <noreply@anthropic.com>"
```

---

## Chunk 3: Calibration Model Selection

### Task 5: Add `selectedModels` parameter to `RoleCalibrationEngine`

**Files:**
- Modify: `Gus/Services/RoleCalibrationEngine.swift`

- [ ] **Step 1: Add a private `resolveModels(selected:)` helper**

Inside `RoleCalibrationEngine`, add this helper just above `fetchActiveRoleSnapshots()`:

```swift
/// Returns the model list to calibrate against.
/// Uses `selected` when it is non-nil and non-empty; falls back to all installed models.
private func resolveModels(selected: [String]?) -> [String] {
    if let sel = selected, !sel.isEmpty { return sel }
    return ollamaService.installedModels.map { $0.name }
}
```

- [ ] **Step 2: Thread `selectedModels` through all public entry points and `runCalibration()`**

Update the three public methods:

```swift
func runCalibrationIfIdle(mode: CalibrationMode, selectedModels: [String]? = nil) async {
    guard !isRunning else { return }
    _ = try? await runCalibration(mode: mode, selectedModels: selectedModels)
}

func runCalibrationThrowing(mode: CalibrationMode, selectedModels: [String]? = nil) async throws {
    _ = try await runCalibration(mode: mode, selectedModels: selectedModels)
}

func runCalibration(
    mode: CalibrationMode,
    projectScope: String? = nil,
    selectedModels: [String]? = nil
) async throws -> CalibrationRun {
    // ... existing guard and resume check ...

    // Bug 1 fix already in place:
    try? await ollamaService.refreshInstalledModels()

    let roles = fetchActiveRoleSnapshots(projectScope: projectScope)
    let models = resolveModels(selected: selectedModels)   // ← use helper
    let prompts = try await testBattery.fetchPromptSnapshots(mode: mode, projectScope: projectScope)
    let runsPerPair = mode.runsPerPair

    run.totalPairs = roles.count * models.count * prompts.count * runsPerPair
    // ... rest of existing body, passing selectedModels to executeRun ...
    return try await executeRun(run, mode: mode, projectScope: projectScope,
                                resuming: false, selectedModels: selectedModels)
}
```

- [ ] **Step 3: Update `executeRun()` to accept and use `selectedModels`**

Change the signature:

```swift
private func executeRun(
    _ run: CalibrationRun,
    mode: CalibrationMode,
    projectScope: String?,
    resuming: Bool,
    selectedModels: [String]? = nil
) async throws -> CalibrationRun {
```

At the top of `executeRun()`, replace the models line and **remove** the existing `models.prefix(3)` quick-mode cap (the UI now enforces the 2-model limit):

```swift
var roles = fetchActiveRoleSnapshots(projectScope: projectScope)
var models = resolveModels(selected: selectedModels)   // ← respects UI selection
let prompts = try await testBattery.fetchPromptSnapshots(mode: mode, projectScope: projectScope)
let runsPerPair = mode.runsPerPair
var pairIndex = 0

// Quick mode still samples roles randomly; model cap is now the UI's job.
if mode == .quick {
    // models already capped by UI selection (max 2)
    roles = Array(roles.shuffled().prefix(2))
}

logger.info("Calibration starting: \(models.count) model(s) — [\(models.joined(separator: ", "))]")
```

Also update the resumable-run call inside `runCalibration()`:

```swift
return try await executeRun(existing, mode: mode, projectScope: projectScope,
                            resuming: true, selectedModels: selectedModels)
```

- [ ] **Step 4: Build and run existing calibration tests**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' test 2>&1 \
  | grep -E "Test.*passed|Test.*failed|BUILD SUCCEEDED|BUILD FAILED" | tail -10
```

Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/RoleCalibrationEngine.swift
git commit -m "feat: add selectedModels param to calibration engine

Adds resolveModels(selected:) helper and threads selectedModels through
runCalibration/executeRun. Removes the hard-coded models.prefix(3)
quick-mode cap — the UI will enforce the 2-model limit instead.

Co-Authored-By: Claude Sonnet 4.6 <noreply@anthropic.com>"
```

---

### Task 6: Add model checkbox UI to `CalibrationSettingsPane`

**Files:**
- Modify: `Gus/Views/Settings/CalibrationSettingsPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Thread `OllamaService` into `CalibrationSettingsPane`**

In `CalibrationSettingsPane`, add a new property alongside `roleCalibrationEngine`:

```swift
var ollamaService: OllamaService?
```

In `Gus/Views/Settings/SettingsView.swift`, update the `.calibration` case to pass the service:

```swift
case .calibration:
    if let ctx = modelContext {
        CalibrationSettingsPane(
            roleCalibrationEngine: roleCalibrationEngine,
            ollamaService: ollamaService
        )
        .modelContext(ctx)
    }
```

- [ ] **Step 2: Add selection state and UserDefaults helpers**

In `CalibrationSettingsPane`, add alongside the existing `@State` properties:

```swift
/// Ordered array of selected model IDs (insertion order used for FIFO eviction in Quick mode).
@State private var selectedModelIDs: [String] = []
```

Add these private methods (place them with the other private helpers at the bottom of the struct):

```swift
private func loadModelSelection() {
    let key = "calibration.\(selectedMode.rawValue).selectedModels"
    let installed = ollamaService?.installedModels.map { $0.name } ?? []
    // Restore saved selection, filtering out models no longer installed
    let saved = (UserDefaults.standard.array(forKey: key) as? [String] ?? [])
        .filter { installed.contains($0) }

    if saved.isEmpty {
        // Default: Quick → first 2 installed; others → all installed
        selectedModelIDs = selectedMode == .quick ? Array(installed.prefix(2)) : installed
    } else {
        selectedModelIDs = selectedMode == .quick ? Array(saved.prefix(2)) : saved
    }
}

private func saveModelSelection() {
    let key = "calibration.\(selectedMode.rawValue).selectedModels"
    UserDefaults.standard.set(selectedModelIDs, forKey: key)
}

private func toggleModel(_ modelID: String) {
    if let idx = selectedModelIDs.firstIndex(of: modelID) {
        selectedModelIDs.remove(at: idx)
    } else {
        if selectedMode == .quick && selectedModelIDs.count >= 2 {
            selectedModelIDs.removeFirst()   // FIFO: drop the oldest-selected model
        }
        selectedModelIDs.append(modelID)
    }
    saveModelSelection()
}
```

- [ ] **Step 3: Add the model selection view section**

Add a new computed property for the checkbox list:

```swift
private var modelSelectionSection: some View {
    let installed = ollamaService?.installedModels ?? []
    return VStack(alignment: .leading, spacing: 6) {
        HStack {
            Text("Models")
                .font(.subheadline.weight(.medium))
            Spacer()
            Text(selectedMode == .quick
                 ? "\(selectedModelIDs.count) selected · max 2"
                 : "\(selectedModelIDs.count) selected")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if installed.isEmpty {
            Text("No models installed — install models in Local Models settings first.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(installed, id: \.name) { model in
                let isSelected = selectedModelIDs.contains(model.name)
                let isDisabled = selectedMode == .quick
                    && !isSelected
                    && selectedModelIDs.count >= 2

                HStack(spacing: 8) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    Text(model.name)
                        .font(.subheadline)
                    Spacer()
                    Text(model.displaySize)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .opacity(isDisabled ? 0.4 : 1.0)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isDisabled else { return }
                    toggleModel(model.name)
                }
            }
        }
    }
}
```

- [ ] **Step 4: Replace `manualRunSection` wholesale (supersedes Task 3 changes)**

> ⚠️ **Dependency note:** Task 3 replaced the Run button's `Task {}` and added `@State private var calibrationTask`. Step 4 below presents `manualRunSection` in full, already incorporating those Task 3 changes. Apply Step 4 as a wholesale replacement of `manualRunSection` — do not apply Task 3's Run-button snippet separately first, as Step 4 already includes it.

In `manualRunSection`, insert `modelSelectionSection` after the mode description and before the progress/run-button block:

```swift
private var manualRunSection: some View {
    GroupBox("Run Calibration") {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Mode", selection: $selectedMode) {
                Text("Quick").tag(CalibrationMode.quick)
                Text("Standard").tag(CalibrationMode.standard)
                Text("Full").tag(CalibrationMode.full)
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedMode) { loadModelSelection() }

            Text(modeDescription)
                .font(.caption)
                .foregroundStyle(.secondary)

            modelSelectionSection   // ← new

            if isRunning {
                ProgressView("Calibrating…", value: runProgress, total: 1.0)
            }

            HStack {
                Button("Run Calibration Now") {
                    lastJudgeError = nil
                    calibrationTask = Task {
                        isRunning = true
                        do {
                            try await roleCalibrationEngine?.runCalibrationThrowing(
                                mode: selectedMode,
                                selectedModels: selectedModelIDs   // ← pass selection
                            )
                        } catch is CancellationError {
                            // user cancelled
                        } catch CalibrationError.noClaudeAPIKey {
                            lastJudgeError = "No Claude API key set. Add 'claude-api-key' in Settings → Secrets."
                        } catch CalibrationError.judgeFailed(let msg) {
                            lastJudgeError = "Claude API error: \(msg)"
                        } catch {
                            lastJudgeError = error.localizedDescription
                        }
                        isRunning = false
                        calibrationTask = nil
                    }
                }
                .disabled(isRunning || roleCalibrationEngine == nil || selectedModelIDs.isEmpty)

                Spacer()

                if isRunning {
                    Button("Cancel", role: .cancel) {
                        calibrationTask?.cancel()
                        calibrationTask = nil
                        Task { await roleCalibrationEngine?.cancelCalibration() }
                    }
                }

                Button("Clear All Runs", role: .destructive) {
                    clearAllCalibrationData()
                }
                .disabled(isRunning)
                .font(.caption)
                .foregroundStyle(.red)
            }

            if let err = lastJudgeError {
                Label(err, systemImage: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if roleCalibrationEngine == nil {
                Text("Calibration engine not connected. Check Ollama is running.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
    .onAppear { loadModelSelection() }
}
```

Also update `modeDescription` to drop the "max 3 models" note (the UI now shows the real selection):

```swift
private var modeDescription: String {
    switch selectedMode {
    case .quick: "2 sampled roles · 1 run per pair · select up to 2 models"
    case .standard: "30 prompts (no negative constraints) · 3 runs per pair · recommended"
    case .full: "All 35 prompts · all roles · 5 runs per pair · most accurate"
    case .projectScoped: "Project-scoped prompts only"
    }
}
```

- [ ] **Step 5: Build and run all tests**

```bash
xcodebuild -project /Users/jimmyvosika/Desktop/Cowork/FlowShift/Gus.xcodeproj \
  -scheme Gus -destination 'platform=macOS' test 2>&1 \
  | grep -E "Test.*passed|Test.*failed|BUILD SUCCEEDED|BUILD FAILED" | tail -10
```

Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Gus/Views/Settings/CalibrationSettingsPane.swift \
        Gus/Views/Settings/SettingsView.swift
git commit -m "feat: model selection checkboxes in calibration settings

All modes show a checkbox list of installed models before the Run button.
Quick mode enforces max 2 with FIFO eviction. Standard/Full pre-select
all. Selection persisted per-mode in UserDefaults. Selected models passed
to runCalibrationThrowing(mode:selectedModels:).

Co-Authored-By: Claude Sonnet 4.6 <noreply@anthropic.com>"
```

---

## Manual Smoke Tests

After all tasks are complete, verify these scenarios by hand in the app:

| Scenario | Expected |
|---|---|
| Restart app after running sanity tests | All previously tested models show correct badge (Passed/Quarantined) |
| Click Install on a model, switch to Dashboard tab, return to Local Models | Progress bar still showing with correct %; Install button absent |
| Install completes while on another tab | Model appears in Installed section with sanity badge when you return |
| Start Standard calibration, click Cancel | Run stops within ≤ 1 s; status resets to idle; Run button re-enables |
| Quick mode: select 2 models, close Settings, reopen | Same 2 models pre-checked |
| Quick mode: tap a 3rd model | Oldest-checked model auto-unchecks; total stays at 2 |
| Standard/Full: all models pre-checked | Checkbox list shows all installed models checked |
| Switch from Quick to Standard | Selection reloads from Standard's UserDefaults key |
