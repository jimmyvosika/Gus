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
