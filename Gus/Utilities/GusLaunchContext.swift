import Foundation

/// Tells whether this **Gus.app** process was started as the **unit-test application host**
/// (`TEST_HOST` loads `GusTests.xctest` into the app — see `project.yml` / Xcode target settings).
enum GusLaunchContext {
    /// `true` when Xcode’s test runner launched the app for unit tests (XCTest and Swift Testing use the same host).
    ///
    /// **Signals (checked in order):** Apple’s test harness sets these for app-hosted tests; they are unset or empty
    /// for normal user launches (`open`, Finder, archives).
    /// - `XCTestSessionIdentifier` — session UUID (observed set on macOS with Xcode 17 / current harness).
    /// - `XCTestBundlePath` — path to the `.xctest` bundle under test.
    /// - `XCTestConfigurationFilePath` — path to generated `.xctestconfiguration` (may be empty on some macOS/Xcode
    ///   combinations even when the key exists; kept as a fallback when non-empty).
    ///
    /// Use this to skip side effects that collide with dev machines (e.g. fixed localhost API ports) during
    /// `xcodebuild test`. See `docs/TESTING.md`.
    static var isUnitTestHostProcess: Bool {
        let env = ProcessInfo.processInfo.environment
        func nonEmpty(_ key: String) -> Bool {
            (env[key] ?? "").isEmpty == false
        }
        if nonEmpty("XCTestSessionIdentifier") { return true }
        if nonEmpty("XCTestBundlePath") { return true }
        if nonEmpty("XCTestConfigurationFilePath") { return true }
        return false
    }
}
