# BitNet Integration Design

## Goal

Add Microsoft's BitNet (1-bit LLM inference framework) as a fully managed local model provider in GUS, parallel to the existing Ollama integration. Users can install BitNet with one click, download the flagship 2B model, and run inference — all from the Local Models settings pane.

## Architecture

BitNet runs as a per-call process (no daemon). A new `BitNetService` manages the full lifecycle: cloning the repo, building via conda/cmake, downloading models from HuggingFace, and running inference via `python run_inference.py`. It integrates into the existing ModelRouter as a `.local` tier provider with automatic fallback chain support.

## Tech Stack

- BitNet (microsoft/BitNet) — custom llama.cpp fork with 1-bit inference kernels
- conda/miniforge — Python environment isolation
- huggingface-cli — model downloads
- Process() — all shell interactions from Swift

---

## Context

GUS has an established local model pipeline via `OllamaService` (daemon on :11434, REST API, `ollama pull` for downloads). BitNet cannot use Ollama — it has its own custom inference engine with specialized 1-bit kernels (i2_s, TL1, TL2 quantization) that standard llama.cpp doesn't support. BitNet's key advantage: runs large models on CPU at human reading speed with 55-82% less energy than standard quantized models.

## Design Decisions

1. **Fully managed installation** — GUS handles git clone, conda env creation, pip install, cmake build. Zero friction for users.
2. **Python script for inference** — Call `run_inference.py` via Process() rather than the C++ binary directly. Matches BitNet's official interface.
3. **Same settings pane** — BitNet models appear in a new section within the existing Local Models settings, not a separate tab.
4. **2B model only for v1** — Ship with just BitNet-b1.58-2B-4T. Expand catalog after the pipeline is proven.
5. **Per-call process, no server** — Unlike Ollama's daemon, BitNet spawns a process per inference call. The 2B model is small enough that cold-start is acceptable.

## Future: Local Model Cross-Validation

With multiple free local models (Ollama + BitNet), GUS can have Model A generate a response and Model B grade it — all at zero API cost. This enables:

- Cross-provider quality gating (grade with a different model than the one that generated)
- Best-of-N generation (run the same prompt on N local models, pick the best)
- Iterative refinement loops between local models

The current architecture naturally supports this. QualityGate.grade() already accepts a provider/model for the grading call — routing it to a different local provider is a config change, not a structural change. FallbackChainExecutor already chains providers. **Nothing in this design blocks multi-model local workflows.** Not in scope for v1, but architecturally enabled.

---

## Components

### 1. BitNetService

**File:** `Gus/Services/BitNetService.swift` (new)

`@Observable final class BitNetService: @unchecked Sendable` with NSLock for thread safety.

**Installation lifecycle:**

```
InstallState enum:
  .notInstalled
  .installing(stage: InstallStage, progress: Double)
  .installed
  .failed(String)

InstallStage enum:
  .clone        — git clone --recursive
  .conda        — conda create -n gus-bitnet python=3.9
  .pip          — pip install -r requirements.txt
  .build        — python setup_env.py -md <model> -q i2_s
```

Install location: `~/Library/Application Support/Gus/bitnet/`

On launch, the service checks disk to determine install state (no SwiftData persistence needed).

**Prerequisites checking:**

Before installation, verify:
- git (`git --version`) — needed for cloning BitNet repo
- CMake 3.22+ (`cmake --version`)
- Clang 18+ (`clang --version`)
- conda (`conda --version`) — supplies its own Python 3.9, so system Python is not required

If any are missing, return specific guidance (e.g., "Install conda: `brew install miniforge`", "Install git: `xcode-select --install`").

**Model management:**

- `pull(model:onProgress:)` — Downloads via `huggingface-cli download <repo> --local-dir <path>`. Streams progress.
- `delete(model:)` — Removes model directory from disk.
- `installedModels: [InstalledBitNetModel]` — Scanned from the models/ directory.

**Inference:**

- `generate(model:prompt:system:) async throws -> GenerateResponse` — Writes prompt to a temp file, then spawns `conda run -n gus-bitnet python run_inference.py -m <model.gguf> -f <prompt-file>`. This avoids shell injection risks from embedding prompts in command arguments (prompts routinely contain quotes, newlines, special characters). Parses stdout. 300s timeout. Returns generated text + token counts. Temp file cleaned up via defer. If BitNet's `run_inference.py` does not support `-f` (file input), use `Process.standardInput` pipe to write the prompt to stdin instead.

**Observable state:**
- `installState: InstallState`
- `installedModels: [InstalledBitNetModel]`

### 2. Data Structures

**File:** `Gus/Models/LocalModel.swift` (modify — add alongside ModelCatalogEntry)

```swift
struct BitNetCatalogEntry: Identifiable, Sendable {
    let id: String              // HuggingFace repo ID
    let name: String            // "BitNet b1.58 2B"
    let parameterCount: String  // "2.4B"
    let sizeGB: Double          // ~0.7
    let description: String
    let bestFor: String
    let quantization: String    // "i2_s"
}

struct InstalledBitNetModel: Identifiable, Sendable {
    let id: String              // matches BitNetCatalogEntry.id (HuggingFace repo ID)
    let name: String
    let path: String            // path to .gguf on disk
    let sizeBytes: Int64
}
```

`InstalledBitNetModel.id` is derived from the catalog entry's HuggingFace repo ID (e.g., `"microsoft/BitNet-b1.58-2B-4T-gguf"`). When scanning the `models/` directory, each subdirectory name maps back to a catalog entry to determine the canonical ID. Models not in the catalog are ignored.

V1 catalog: single entry for `microsoft/BitNet-b1.58-2B-4T-gguf`.

### 3. LLMProvider + APIProviderExecutor

**Files:** LLMProvider enum in `Gus/Models/Enums.swift` (modify), `Gus/Services/APIProviderExecutor.swift` (modify)

**LLMProvider `.bitnet` case — all exhaustive switch properties:**

| Property | Value |
|----------|-------|
| `label` | `"BitNet"` |
| `icon` | `"cpu"` (SF Symbol) |
| `logoImageName` | `nil` (use SF Symbol fallback, no custom asset needed) |
| `brandColor` | `#0078D4` (Microsoft blue) |
| `defaultModel` / `builtInModel` | `"bitnet-b1.58-2b-4t"` |
| `requiresAPIKey` | `false` |
| `supportsCLI` | `false` |
| `apiKeychainKey` | `nil` |

**APIProviderExecutor changes:**

- Add `callBitNet(model:prompt:)` as a new case inside the existing `switch provider` block in `APIProviderExecutor.execute()`. This ensures `FallbackChainExecutor.execute()` dispatches to it naturally via the same `APIProviderExecutor.execute()` call path — no special branching needed in FallbackChainExecutor.
- `callBitNet()` spawns Process() with conda-activated Python script, writes prompt to temp file to avoid shell injection
- Returns `(content: String, usage: TokenUsage)` with token counts parsed from output
- No API key needed (apiKey parameter ignored)

### 4. ModelRouter + FallbackChainExecutor

**Files:** `Gus/Services/ModelRouter.swift`, `Gus/Services/FallbackChainExecutor.swift` (modify both)

**ModelRouter changes:**

- Add `var bitNetService: BitNetService?` optional property (same injection pattern as `healthTracker`, `qualityGate`, `learningService`). Set via property injection in `AgentScheduler` after construction, not via init parameter — avoids breaking existing call sites.
- In `availableModels()`: if `bitNetService` is set and has installed models, add them as `.local` tier with base capability score ~0.3 (small 2B model). Score adjusts via existing ModelLearningService feedback.

**FallbackChainExecutor.buildChain() changes:**

- Update the hardcoded tier ternary on line 76 to handle `.bitnet`:
  ```swift
  // Before: pref.provider == .ollama ? .local : (pref.provider == .gemini ? .cloudCheap : .cloudPremium)
  // After:  use a helper or switch that maps .ollama/.bitnet → .local, .gemini → .cloudCheap, else → .cloudPremium
  ```
- `.bitnet` is NOT added to the Keychain-based cloud provider loop (it has no API key). Instead, BitNet models only enter the chain via the `preferred` parameter when ModelRouter assigns them to a step. If BitNet is not installed, healthTracker marks `.bitnet` as dead and it gets skipped.

### 5. UI Changes

**Files:** `Gus/ViewModels/LocalModelsViewModel.swift`, `Gus/Views/Settings/LocalModelsSettingsPane.swift` (modify both)

**LocalModelsViewModel additions:**
- `bitnetService: BitNetService` reference
- `bitnetInstallState: BitNetService.InstallState`
- `bitnetModels: [InstalledBitNetModel]`
- `bitnetDownloadProgress: [String: Double]`
- Methods: `installBitNet()`, `installBitNetModel(id:)`, `removeBitNetModel(id:)`, `checkBitNetStatus()`

**LocalModelsSettingsPane additions:**
- BitNet status section (install state indicator, install/retry button)
- Prerequisites check display (missing deps shown inline)
- BitNet model catalog section (same card layout as Ollama models)
- Multi-stage install progress view (stage label + progress bar)

### 6. Wiring

**Files:** `Gus/GusApp.swift`, `Gus/Views/Settings/SettingsView.swift`, `Gus/Services/AgentScheduler.swift` (modify all three)

- Create `BitNetService()` in GusApp.init() as a stored property
- Pass through to SettingsView → LocalModelsSettingsPane (for UI)
- In `AgentScheduler`: store `bitNetService` property, inject into each `ModelRouter` at pipeline creation time via `modelRouter.bitNetService = bitNetService` (same pattern as `modelRouter.healthTracker = healthTracker`)
- In `GusApp.init()`: set `vm.agentScheduler.bitNetService = bitNetService` alongside the existing healthTracker/qualityGate/learningService wiring

---

## File Map

**Create:**
- `Gus/Services/BitNetService.swift`

**Modify:**
- `Gus/Models/LocalModel.swift` — BitNetCatalogEntry, InstalledBitNetModel
- `Gus/Services/APIProviderExecutor.swift` — callBitNet() method
- `Gus/Services/ModelRouter.swift` — BitNet in availableModels()
- `Gus/Services/FallbackChainExecutor.swift` — .bitnet in chain
- `Gus/ViewModels/LocalModelsViewModel.swift` — BitNet state + methods
- `Gus/Views/Settings/LocalModelsSettingsPane.swift` — BitNet UI sections
- `Gus/GusApp.swift` — create + wire BitNetService
- `Gus/Views/Settings/SettingsView.swift` — accept + forward BitNetService
- `Gus/Models/Enums.swift` — add .bitnet case to LLMProvider with all switch properties
- `Gus/Services/AgentScheduler.swift` — store + inject BitNetService into ModelRouter

---

## Error Handling

| Scenario | Behavior |
|----------|----------|
| Missing prerequisites | Show specific install guidance per missing dep (git, cmake, clang, conda) |
| Git not installed | Show "Install git: `xcode-select --install`" |
| Git clone fails | Show error, offer retry |
| Conda create fails | Show error with conda version info |
| CMake build fails | Show build log snippet, suggest Xcode CLI tools update |
| Model download fails | Show HuggingFace error, offer retry |
| Inference timeout (>300s) | SIGTERM process, return timeout error |
| BitNet not installed | healthTracker marks .bitnet as dead, skipped in fallback chain |
| Corrupt installation | "Reinstall" button that wipes and starts fresh |

## Not In Scope

- Cross-validation between local models (future — architecturally enabled)
- Multi-model parallel generation + best-of-N selection (future)
- Additional BitNet models beyond the 2B flagship (future — add catalog entries)
- GPU inference (BitNet supports it but CPU is the selling point)
- BitNet model fine-tuning
