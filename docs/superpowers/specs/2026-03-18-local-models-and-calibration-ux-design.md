# Local Models & Calibration UX — Design Spec
**Date:** 2026-03-18
**Status:** Approved

---

## Overview

Four issues across the Local Models settings pane and the Calibration settings pane, ranging from a one-line bug fix to a new model-selection UI feature.

---

## Issue 1 — Download progress lost on navigation

### Problem
`SettingsView.body` constructs `LocalModelsViewModel(ollamaService:...)` inline, so every time the user selects the Local Models tab a fresh ViewModel instance is created. The previous ViewModel's download Task (launched by an unstructured `Task {}` from the Install button) keeps running — held alive by the Task's strong capture — but the new ViewModel has empty `downloadProgress`/`downloadStatus` dicts, so the UI reverts to showing the Install button.

### Fix
Move active download state out of `LocalModelsViewModel` and into `OllamaService`, which is a long-lived singleton:

- Add `private(set) var activeDownloads: [String: (progress: Double, status: String)] = [:]` to `OllamaService`.
- `OllamaService.pull(model:onProgress:)` updates `activeDownloads[model]` directly on each progress callback and removes the entry on completion or error.
- `LocalModelsViewModel` removes its own `downloadProgress` and `downloadStatus` dicts. `isDownloading(_:)` becomes `ollamaService.activeDownloads[modelID] != nil`. The view reads `ollamaService.activeDownloads[model.id]` for progress and status display.
- Any new ViewModel instance created on re-entry immediately sees in-progress downloads because `OllamaService` is the shared source of truth.

### Files changed
- `Gus/Services/OllamaService.swift` — add `activeDownloads`, update `pull()`
- `Gus/ViewModels/LocalModelsViewModel.swift` — remove own dicts, delegate to `ollamaService.activeDownloads`
- `Gus/Views/Settings/LocalModelsSettingsPane.swift` — read progress from `viewModel.ollamaService.activeDownloads`

---

## Issue 2 — Sanity test results reset on restart

### Problem
`ModelSanityChecker.saveReports()` encodes dates with `.iso8601`, producing strings like `"2026-03-18T12:00:00Z"`. `loadReports()` uses a plain `JSONDecoder()` whose default date strategy is `.deferredToDate`, which expects a `Double`. The mismatch causes `try? decode()` to silently return `nil` → the `guard` exits early → `reports` stays empty → every model shows "Untested" after every app restart.

### Fix
One line in `loadReports()`:

```swift
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601   // match the encoder
guard let decoded = try? decoder.decode([String: ModelSanityReport].self, from: data) else {
    logger.error("Failed to decode sanity reports — file may be corrupt")
    return
}
```

### Files changed
- `Gus/Services/ModelSanityChecker.swift` — add `dateDecodingStrategy` in `loadReports()`

---

## Issue 3 — Cancel doesn't stop the calibration run

### Problem
Two root causes:

1. `CalibrationSettingsPane` creates an untracked `Task { try await engine.runCalibrationThrowing(...) }` from the Run button — there is no handle to call `.cancel()` on it.
2. `executeRun()`'s nested loops never check `isRunning` or Swift Task cancellation between iterations, so setting `isRunning = false` in `cancelCalibration()` has no effect on the running loop.

### Fix

**CalibrationSettingsPane:**
- Add `@State private var calibrationTask: Task<Void, Never>? = nil`.
- Run button: `calibrationTask = Task { try? await engine.runCalibrationThrowing(mode: selectedMode, selectedModels: selectedModelIDs) }`.
- Cancel button: call `calibrationTask?.cancel(); calibrationTask = nil` followed by `await roleCalibrationEngine?.cancelCalibration()`.

**RoleCalibrationEngine.executeRun():**
- At the top of the innermost `for runNumber` loop body, add:
  ```swift
  guard isRunning else { break }
  try Task.checkCancellation()
  ```
- The existing `try await Task.sleep(for: .seconds(1))` at the bottom of each iteration already throws `CancellationError` when the Task is cancelled — this propagates up through `executeRun()` → `runCalibration()` → `runCalibrationThrowing()`, exiting cleanly. The `defer { isRunning = false; progress = nil }` block in `runCalibration()` fires regardless.

### Files changed
- `Gus/Views/Settings/CalibrationSettingsPane.swift` — store Task, cancel on button tap
- `Gus/Services/RoleCalibrationEngine.swift` — add cooperative cancellation checks in loop

---

## Issue 4 — Calibration model selection

### Problem
Quick mode silently takes the first 3 installed models (`models.prefix(3)`) with no user control. Standard/Full give no preview of which models will be used before a potentially hours-long run.

### Design — Approved option B
All three modes show the same checkbox list of installed models above the Run button:

- **Quick mode:** max 2 selected, enforced with FIFO deselection (checking a 3rd model auto-unchecks the oldest-checked one). Pre-selected: the 2 models from the last Quick run (UserDefaults), falling back to the first 2 installed if no saved selection or if saved models are no longer installed.
- **Standard / Full modes:** all installed models pre-selected, no cap. Last selection persisted per-mode in UserDefaults.
- Each row shows model name and display size. A count badge shows current selection (`"2 selected · max 2"` for Quick, `"3 selected"` for others).

### UserDefaults keys
| Key | Type | Used for |
|-----|------|----------|
| `calibration.quick.selectedModels` | `[String]` | Quick mode remembered selection |
| `calibration.standard.selectedModels` | `[String]` | Standard mode remembered selection |
| `calibration.full.selectedModels` | `[String]` | Full mode remembered selection |

### Engine changes
`runCalibration(mode:projectScope:)` gains a new parameter:

```swift
func runCalibration(mode: CalibrationMode, projectScope: String? = nil, selectedModels: [String]? = nil) async throws -> CalibrationRun
```

`executeRun(_:mode:projectScope:resuming:)` also gains `selectedModels: [String]?`. When non-nil and non-empty, this list replaces the `ollamaService.installedModels.map { $0.name }` read. The quick-mode `models.prefix(3)` cap is removed — the UI enforces the 2-model limit instead.

Public entry points updated to thread the parameter through:
- `runCalibrationIfIdle(mode:selectedModels:)`
- `runCalibrationThrowing(mode:selectedModels:)`

### Files changed
- `Gus/Views/Settings/CalibrationSettingsPane.swift` — checkbox list UI, FIFO logic, UserDefaults persistence
- `Gus/Services/RoleCalibrationEngine.swift` — `selectedModels` parameter, remove hard-coded prefix cap

---

## Testing

| Scenario | Expected |
|----------|----------|
| Install a model, navigate to Dashboard, return to Local Models | Progress bar still visible, correct %; Install button absent |
| Install completes while user is away | Model appears in installed list with sanity badge when user returns |
| Restart app after running sanity tests | All previously tested models show correct pass/fail badge |
| Click Cancel during calibration run | Run stops within ≤ 1 second (one sleep cycle); status resets to idle |
| Quick mode: select 2 models, close Settings, reopen | Same 2 models pre-checked |
| Quick mode: check a 3rd model | Oldest-checked model auto-unchecks |
| Standard mode shows model list | All installed models shown checked before Run button |
