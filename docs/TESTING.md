# Gus — developer testing

Gus’s unit tests use **`TEST_HOST`**: Xcode launches **`Gus.app`**, then loads **`GusTests.xctest`** into that process. Tests run in the real app context (SwiftData, services, etc.), not a minimal logic-test process.

## Canonical commands

From the repo root, using the **Gus** scheme (the app target; it builds and runs the `GusTests` bundle):

```bash
# Build only
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

```bash
# Full unit test run (slow; launches the app as test host once)
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test
```

```bash
# Targeted test: one XCTest class
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/EmailActionLedgerTests test
```

```bash
# Targeted test: one Swift Testing suite (same -only-testing syntax)
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' \
  -only-testing:GusTests/DecisionRecordInspectorViewModelTests test
```

If you use XcodeGen:

```bash
xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build
```

## Scheme name

Use **`-scheme Gus`**. The test target is named `GusTests`, but the **runnable scheme** that executes tests is the **application scheme** `Gus`. Some older internal docs incorrectly say `-scheme GusTests`; that is not a valid scheme in the standard `project.yml` setup.

## App-hosted tests and APIServer

In normal launches, Gus starts a local **`APIServer`** on loopback ports **19820–19829** ([`APIServer.swift`](../Gus/Services/APIServer.swift)). That can conflict with another Gus instance or leave noisy logs during `xcodebuild test`.

When the process is detected as the **unit-test host**, Gus skips starting **`APIServer`** (and skips scheduling the 30‑minute dead-man’s-switch **Timer**) via [`GusLaunchContext`](../Gus/Utilities/GusLaunchContext.swift). Detection uses Xcode’s test environment (e.g. non-empty `XCTestSessionIdentifier` / `XCTestBundlePath` / `XCTestConfigurationFilePath`).

**Normal GUI launches are unchanged.**

## Caveats

- Running tests while **Gus is already running** can still stress shared resources (SwiftData store path, network, Keychain). Prefer quitting the app before a full test run when diagnosing flakes.
- Full `test` can surface failures unrelated to your change; use `-only-testing` for slice verification.
- There is **no** checked-in GitHub Actions workflow in this repo; CI is local/Xcode-driven unless you add it separately.
