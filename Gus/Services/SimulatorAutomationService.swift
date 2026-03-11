import Foundation
import AppKit
import os

// MARK: - Error Type

enum SimulatorAutomationError: Error, LocalizedError {
    case nodeNotInstalled
    case appiumNotInstalled
    case xcuitestDriverNotInstalled
    case webdriverioNotInstalled
    case serverStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .nodeNotInstalled:
            return "Node.js is not installed. Install it via: brew install node"
        case .appiumNotInstalled:
            return "Appium is not installed. Install it via: npm install -g appium"
        case .xcuitestDriverNotInstalled:
            return "XCUITest driver is not installed. Install it via: appium driver install xcuitest"
        case .webdriverioNotInstalled:
            return "webdriverio is not installed. Install it via: npm install -g webdriverio"
        case .serverStartFailed(let msg):
            return "Appium server failed to start: \(msg)"
        }
    }
}

// MARK: - Server Startup State (Sendable helper for readabilityHandler)

private final class ServerStartupState: @unchecked Sendable {
    private let _lock = NSLock()
    private var _signaled = false
    private var _ready = false

    /// Attempt to signal. Returns true if this was the first signal.
    func trySignal(ready: Bool) -> Bool {
        _lock.lock()
        defer { _lock.unlock() }
        guard !_signaled else { return false }
        _signaled = true
        _ready = ready
        return true
    }

    var isReady: Bool {
        _lock.lock()
        defer { _lock.unlock() }
        return _ready
    }
}

// MARK: - SimulatorAutomationService

final class SimulatorAutomationService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "SimulatorAutomation")
    let credentialVault: CredentialVault
    let simulatorManager: SimulatorManager
    private let processTimeout: TimeInterval = 300
    private let serverPort: Int = 4723

    private let lock = NSLock()
    private var serverState: ServerState = .stopped
    private var appiumProcess: Process?

    // Availability caches
    private var _nodeAvailable: Bool?
    private var _appiumAvailable: Bool?
    private var _xcuitestDriverInstalled: Bool?
    private var _webdriverioAvailable: Bool?

    private enum ServerState: Equatable {
        case stopped
        case starting
        case running
        case failed(String)

        static func == (lhs: ServerState, rhs: ServerState) -> Bool {
            switch (lhs, rhs) {
            case (.stopped, .stopped), (.starting, .starting), (.running, .running): return true
            case (.failed(let a), .failed(let b)): return a == b
            default: return false
            }
        }
    }

    // MARK: - Init

    init(credentialVault: CredentialVault, simulatorManager: SimulatorManager) {
        self.credentialVault = credentialVault
        self.simulatorManager = simulatorManager

        // Register for app termination to clean up Appium server
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopServer()
        }
    }

    // MARK: - Availability Checks

    /// Check if Node.js is available on the system. Result is cached.
    func isNodeAvailable() -> Bool {
        lock.lock()
        let cached = _nodeAvailable
        lock.unlock()
        if let cached { return cached }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["node", "--version"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let available: Bool
        do {
            try proc.run()
            proc.waitUntilExit()
            available = proc.terminationStatus == 0
        } catch {
            available = false
        }
        lock.lock()
        _nodeAvailable = available
        lock.unlock()
        return available
    }

    /// Check if Appium is available on the system. Result is cached.
    func isAppiumAvailable() -> Bool {
        lock.lock()
        let cached = _appiumAvailable
        lock.unlock()
        if let cached { return cached }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["npx", "appium", "--version"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let available: Bool
        do {
            try proc.run()
            proc.waitUntilExit()
            available = proc.terminationStatus == 0
        } catch {
            available = false
        }
        lock.lock()
        _appiumAvailable = available
        lock.unlock()
        return available
    }

    /// Check if the XCUITest driver is installed. Result is cached.
    func isXCUITestDriverInstalled() -> Bool {
        lock.lock()
        let cached = _xcuitestDriverInstalled
        lock.unlock()
        if let cached { return cached }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["npx", "appium", "driver", "list", "--installed"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        let installed: Bool
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""
            installed = proc.terminationStatus == 0 && output.contains("xcuitest")
        } catch {
            installed = false
        }
        lock.lock()
        _xcuitestDriverInstalled = installed
        lock.unlock()
        return installed
    }

    /// Check if webdriverio is available. Result is cached.
    func isWebDriverIOAvailable() -> Bool {
        lock.lock()
        let cached = _webdriverioAvailable
        lock.unlock()
        if let cached { return cached }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["node", "-e", "require('webdriverio')"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let available: Bool
        do {
            try proc.run()
            proc.waitUntilExit()
            available = proc.terminationStatus == 0
        } catch {
            available = false
        }
        lock.lock()
        _webdriverioAvailable = available
        lock.unlock()
        return available
    }

    // MARK: - Server Lifecycle

    /// Start the Appium server. No-op if already running or starting.
    func startServer() throws {
        lock.lock()
        if case .running = serverState {
            lock.unlock()
            return
        }
        if case .starting = serverState {
            lock.unlock()
            return
        }
        serverState = .starting
        lock.unlock()

        // Check if port is already in use and kill orphan processes
        let lsofProc = Process()
        lsofProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        lsofProc.arguments = ["lsof", "-ti", ":\(serverPort)"]
        let lsofPipe = Pipe()
        lsofProc.standardOutput = lsofPipe
        lsofProc.standardError = FileHandle.nullDevice
        try? lsofProc.run()
        lsofProc.waitUntilExit()
        let lsofData = lsofPipe.fileHandleForReading.readDataToEndOfFile()
        let lsofOutput = String(data: lsofData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !lsofOutput.isEmpty {
            for pidStr in lsofOutput.components(separatedBy: .newlines) {
                if let pid = Int32(pidStr.trimmingCharacters(in: .whitespaces)) {
                    kill(pid, SIGTERM)
                }
            }
            Thread.sleep(forTimeInterval: 1.0)
        }

        // Spawn Appium server
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["npx", "appium", "--port", "\(serverPort)", "--base-path", "/"]

        let stdout = Pipe()
        let stderr = Pipe()
        proc.standardOutput = stdout
        proc.standardError = stderr

        // Use readabilityHandler — server is long-lived, cannot use readDataToEndOfFile
        let semaphore = DispatchSemaphore(value: 0)
        let startupState = ServerStartupState()

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let str = String(data: data, encoding: .utf8) ?? ""
            if str.contains("listener started") || str.contains("could not start") {
                let didSignal = startupState.trySignal(ready: str.contains("listener started"))
                if didSignal {
                    semaphore.signal()
                }
            }
            self?.logger.debug("Appium: \(str)")
        }

        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let str = String(data: data, encoding: .utf8) ?? ""
            self?.logger.warning("Appium stderr: \(str)")
        }

        // Set termination handler for crash detection
        proc.terminationHandler = { [weak self] process in
            self?.lock.lock()
            self?.serverState = .stopped
            self?.appiumProcess = nil
            self?.lock.unlock()
            self?.logger.info("Appium server terminated with status \(process.terminationStatus)")
        }

        try proc.run()

        lock.lock()
        appiumProcess = proc
        lock.unlock()

        // Wait up to 30 seconds for server to become ready
        let timeoutResult = semaphore.wait(timeout: .now() + 30)

        // Clean up readability handlers
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil

        let ready = startupState.isReady

        lock.lock()
        if timeoutResult == .timedOut || !ready {
            serverState = .failed("Appium server failed to start within 30 seconds")
            lock.unlock()
            proc.terminate()
            logger.error("Appium server startup timed out")
        } else {
            serverState = .running
            lock.unlock()
            logger.info("Appium server started on port \(self.serverPort)")
        }
    }

    /// Stop the Appium server gracefully. SIGTERM first, then SIGINT as fallback.
    func stopServer() {
        lock.lock()
        guard let proc = appiumProcess else {
            serverState = .stopped
            lock.unlock()
            return
        }
        lock.unlock()

        if proc.isRunning {
            proc.terminate() // SIGTERM
            // Wait up to 3 seconds for graceful shutdown
            let deadline = Date().addingTimeInterval(3.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if proc.isRunning {
                proc.interrupt() // SIGINT
            }
        }

        lock.lock()
        serverState = .stopped
        appiumProcess = nil
        lock.unlock()

        logger.info("Appium server stopped")
    }

    // MARK: - Script Generation & Execution

    private func escapeJS(_ str: String) -> String {
        str.replacingOccurrences(of: "\\", with: "\\\\")   // backslash first
           .replacingOccurrences(of: "'", with: "\\'")
           .replacingOccurrences(of: "\n", with: "\\n")
           .replacingOccurrences(of: "\r", with: "\\r")
           .replacingOccurrences(of: "\0", with: "")        // strip null bytes
    }

    private func formatSelector(_ step: SimulatorTaskStep) -> String {
        switch step.selectorType {
        case .accessibilityId: return "~\(escapeJS(step.selector))"
        case .xpath: return escapeJS(step.selector)
        case .classChain: return "-ios class chain:\(escapeJS(step.selector))"
        case .predicate: return "-ios predicate string:\(escapeJS(step.selector))"
        }
    }

    private struct ScriptOutput {
        var success: Bool
        var screenshotPaths: [String] = []
        var assertions: [AssertionResult] = []
        var errorMessage: String?
    }

    private func buildWebDriverScript(
        steps: [SimulatorTaskStep],
        bundleId: String,
        deviceName: String,
        udid: String,
        hasCredentials: Bool,
        screenshotOnFailure: Bool
    ) -> String {
        var lines: [String] = []
        lines.append("const { remote } = require('webdriverio');")
        lines.append("")
        lines.append("(async () => {")

        if hasCredentials {
            lines.append("  const GUS_USER = process.env.GUS_CRED_USER || '';")
            lines.append("  const GUS_PASS = process.env.GUS_CRED_PASS || '';")
        }

        lines.append("  const driver = await remote({")
        lines.append("    port: \(serverPort),")
        lines.append("    path: '/',")
        lines.append("    capabilities: {")
        lines.append("      platformName: 'iOS',")
        lines.append("      'appium:automationName': 'XCUITest',")
        lines.append("      'appium:deviceName': '\(escapeJS(deviceName))',")
        lines.append("      'appium:udid': '\(escapeJS(udid))',")
        lines.append("      'appium:bundleId': '\(escapeJS(bundleId))',")
        lines.append("      'appium:noReset': true,")
        lines.append("    }")
        lines.append("  });")
        lines.append("")
        lines.append("  const results = { screenshots: [], assertions: [] };")
        lines.append("")
        lines.append("  try {")

        for (index, step) in steps.enumerated() {
            let selector = formatSelector(step)
            switch step.type {
            case .launchApp:
                lines.append("    await driver.execute('mobile: launchApp', { bundleId: '\(escapeJS(bundleId))' });")
            case .tapElement:
                lines.append("    const tap_\(index) = await driver.$('\(selector)');")
                lines.append("    await tap_\(index).waitForExist({ timeout: \(step.timeoutSeconds * 1000) });")
                lines.append("    await tap_\(index).click();")
            case .fillField:
                let value = step.value == "{{GUS_USER}}" ? "' + GUS_USER + '" :
                            step.value == "{{GUS_PASS}}" ? "' + GUS_PASS + '" :
                            escapeJS(step.value)
                lines.append("    const fill_\(index) = await driver.$('\(selector)');")
                lines.append("    await fill_\(index).waitForExist({ timeout: \(step.timeoutSeconds * 1000) });")
                lines.append("    await fill_\(index).clearValue();")
                lines.append("    await fill_\(index).setValue('\(value)');")
            case .typeText:
                let value = step.value == "{{GUS_USER}}" ? "' + GUS_USER + '" :
                            step.value == "{{GUS_PASS}}" ? "' + GUS_PASS + '" :
                            escapeJS(step.value)
                lines.append("    await driver.keys('\(value)'.split(''));")
            case .swipe:
                lines.append("    await driver.execute('mobile: swipe', { direction: '\(escapeJS(step.value))' });")
            case .waitForElement:
                lines.append("    await driver.$('\(selector)').waitForExist({ timeout: \(step.timeoutSeconds * 1000) });")
            case .assertText:
                lines.append("    const assert_\(index) = await driver.$('\(selector)');")
                lines.append("    await assert_\(index).waitForExist({ timeout: \(step.timeoutSeconds * 1000) });")
                lines.append("    const assertText_\(index) = await assert_\(index).getText();")
                lines.append("    results.assertions.push({ selector: '\(escapeJS(step.selector))', expected: '\(escapeJS(step.value))', actual: assertText_\(index) });")
            case .screenshot:
                let screenshotPath = "/tmp/gus-sim-\(UUID().uuidString).png"
                lines.append("    await driver.saveScreenshot('\(escapeJS(screenshotPath))');")
                lines.append("    results.screenshots.push('\(escapeJS(screenshotPath))');")
            case .pressButton:
                lines.append("    await driver.execute('mobile: pressButton', { name: '\(escapeJS(step.value))' });")
            case .navigateBack:
                lines.append("    await driver.back();")
            case .scrollTo:
                let strategyStr: String
                switch step.selectorType {
                case .accessibilityId: strategyStr = "accessibility id"
                case .xpath: strategyStr = "xpath"
                case .classChain: strategyStr = "class chain"
                case .predicate: strategyStr = "predicate string"
                }
                lines.append("    await driver.execute('mobile: scroll', { strategy: '\(strategyStr)', selector: '\(escapeJS(step.selector))' });")
            case .waitSeconds:
                lines.append("    await driver.pause(\(step.timeoutSeconds * 1000));")
            }
        }

        lines.append("    console.log('GUS_RESULT:' + JSON.stringify(results));")
        lines.append("  } catch (error) {")
        if screenshotOnFailure {
            let failurePath = "/tmp/gus-sim-failure-\(UUID().uuidString).png"
            lines.append("    try { await driver.saveScreenshot('\(escapeJS(failurePath))'); results.screenshots.push('\(escapeJS(failurePath))'); } catch (e) {}")
        }
        lines.append("    console.error('GUS_ERROR:' + error.message);")
        lines.append("  } finally {")
        lines.append("    await driver.deleteSession();")
        lines.append("  }")
        lines.append("})();")

        return lines.joined(separator: "\n")
    }

    private func executeScript(_ script: String, environment: [String: String] = [:]) async -> ScriptOutput {
        let tempScript = FileManager.default.temporaryDirectory.appendingPathComponent("gus-simtask-\(UUID().uuidString).js")
        try? script.write(to: tempScript, atomically: true, encoding: .utf8)

        defer { try? FileManager.default.removeItem(at: tempScript) }

        return await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["node", tempScript.path]

            var env = ProcessInfo.processInfo.environment
            for (key, value) in environment {
                env[key] = value
            }
            proc.environment = env

            let stdout = Pipe()
            let stderr = Pipe()
            proc.standardOutput = stdout
            proc.standardError = stderr

            do {
                try proc.run()

                let timeoutItem = DispatchWorkItem {
                    if proc.isRunning {
                        proc.terminate()
                    }
                }
                DispatchQueue.global().asyncAfter(
                    deadline: .now() + self.processTimeout,
                    execute: timeoutItem
                )

                proc.waitUntilExit()
                timeoutItem.cancel()

                let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""

                var output = ScriptOutput(success: false)

                // Check for timeout (SIGTERM = 15)
                if proc.terminationStatus == 15 || proc.terminationReason == .uncaughtSignal {
                    output.errorMessage = "Task timed out after \(Int(self.processTimeout))s"
                    continuation.resume(returning: output)
                    return
                }

                if let resultLine = outStr.components(separatedBy: .newlines).first(where: { $0.hasPrefix("GUS_RESULT:") }) {
                    let jsonStr = String(resultLine.dropFirst("GUS_RESULT:".count))
                    if let data = jsonStr.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        output.success = true
                        output.screenshotPaths = (json["screenshots"] as? [String]) ?? []
                        if let assertionsArray = json["assertions"] as? [[String: Any]] {
                            output.assertions = assertionsArray.compactMap { dict in
                                guard let selector = dict["selector"] as? String,
                                      let expected = dict["expected"] as? String,
                                      let actual = dict["actual"] as? String else { return nil }
                                return AssertionResult(selector: selector, expected: expected, actual: actual)
                            }
                        }
                    }
                }

                if let errorLine = errStr.components(separatedBy: .newlines).first(where: { $0.hasPrefix("GUS_ERROR:") }) {
                    var msg = String(errorLine.dropFirst("GUS_ERROR:".count))
                    for value in environment.values where !value.isEmpty {
                        msg = msg.replacingOccurrences(of: value, with: "***")
                    }
                    output.errorMessage = msg
                    output.success = false
                } else if proc.terminationStatus != 0 {
                    var msg = errStr.isEmpty ? "Process exited with code \(proc.terminationStatus)" : errStr
                    for value in environment.values where !value.isEmpty {
                        msg = msg.replacingOccurrences(of: value, with: "***")
                    }
                    output.errorMessage = msg
                    output.success = false
                }

                continuation.resume(returning: output)
            } catch {
                continuation.resume(returning: ScriptOutput(success: false, errorMessage: error.localizedDescription))
            }
        }
    }

    /// Execute a simulator automation task end-to-end.
    func execute(task: SimulatorTask) async -> SimulatorTaskResult {
        let startTime = Date()
        logger.info("Starting simulator task: \(task.name)")

        var result = SimulatorTaskResult(success: false)

        // Check all dependencies
        guard isNodeAvailable() else {
            result.errorMessage = SimulatorAutomationError.nodeNotInstalled.errorDescription
            return result
        }
        guard isAppiumAvailable() else {
            result.errorMessage = SimulatorAutomationError.appiumNotInstalled.errorDescription
            return result
        }
        guard isXCUITestDriverInstalled() else {
            result.errorMessage = SimulatorAutomationError.xcuitestDriverNotInstalled.errorDescription
            return result
        }
        guard isWebDriverIOAvailable() else {
            result.errorMessage = SimulatorAutomationError.webdriverioNotInstalled.errorDescription
            return result
        }

        // Boot the simulator
        do {
            try await simulatorManager.bootDevice(udid: task.simulatorUDID)
        } catch {
            result.errorMessage = "Failed to boot simulator: \(error.localizedDescription)"
            return result
        }

        // Start Appium server
        do {
            try ensureServerRunning()
        } catch {
            result.errorMessage = "Failed to start Appium: \(error.localizedDescription)"
            return result
        }

        // Retrieve credentials if needed
        var username: String?
        var password: String?
        if !task.credentialService.isEmpty {
            do {
                if let cred = try credentialVault.retrieve(service: task.credentialService) {
                    username = cred.account
                    password = cred.password
                } else {
                    result.errorMessage = "No credentials found for service: \(task.credentialService)"
                    return result
                }
            } catch {
                result.errorMessage = "Failed to retrieve credentials: \(error.localizedDescription)"
                return result
            }
        }

        // Build script
        let script = buildWebDriverScript(
            steps: task.steps,
            bundleId: task.bundleId,
            deviceName: task.simulatorDeviceName,
            udid: task.simulatorUDID,
            hasCredentials: username != nil,
            screenshotOnFailure: task.screenshotOnFailure
        )

        // Build environment for credential passing
        var env: [String: String] = [:]
        if let username { env["GUS_CRED_USER"] = username }
        if let password { env["GUS_CRED_PASS"] = password }

        // Execute with retry loop
        var retries = 0
        while retries <= task.maxRetries {
            let output = await executeScript(script, environment: env)

            if output.success {
                result.success = true
                result.screenshotPaths = output.screenshotPaths
                result.assertions = output.assertions
                break
            } else {
                retries += 1
                if retries > task.maxRetries {
                    result.errorMessage = output.errorMessage ?? "Task failed after \(task.maxRetries + 1) attempts"
                    if let err = output.errorMessage, err.contains("login") || err.contains("auth") || err.contains("password") {
                        result.errorMessage = "Authentication failed — credential may be expired"
                    }
                }
            }
        }

        result.duration = Date().timeIntervalSince(startTime)
        logger.info("Simulator task '\(task.name)' completed: \(result.success ? "success" : "failed") in \(String(format: "%.1f", result.duration))s")

        return result
    }

    // MARK: - Server Lifecycle

    /// Ensure the Appium server is running, starting it if needed.
    func ensureServerRunning() throws {
        lock.lock()
        let state = serverState
        lock.unlock()

        switch state {
        case .running:
            return
        case .starting:
            // Another caller is starting — wait briefly
            Thread.sleep(forTimeInterval: 2.0)
            lock.lock()
            let newState = serverState
            lock.unlock()
            if case .running = newState { return }
            throw SimulatorAutomationError.serverStartFailed("Server is still starting")
        case .stopped, .failed:
            try startServer()
            lock.lock()
            let finalState = serverState
            lock.unlock()
            guard case .running = finalState else {
                throw SimulatorAutomationError.serverStartFailed("Failed to start Appium server")
            }
        }
    }
}
