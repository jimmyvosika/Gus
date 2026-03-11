import Foundation
import os

// MARK: - Data Types

struct SimulatorDevice: Sendable, Identifiable {
    let name: String
    let udid: String
    let state: DeviceState
    let runtime: String
    var id: String { udid }

    enum DeviceState: String, Sendable {
        case booted = "Booted"
        case shutdown = "Shutdown"
        case other

        init(rawValue: String) {
            switch rawValue {
            case "Booted": self = .booted
            case "Shutdown": self = .shutdown
            default: self = .other
            }
        }
    }
}

struct SimulatorRuntime: Sendable, Identifiable {
    let name: String
    let identifier: String
    let version: String
    var id: String { identifier }
}

// MARK: - Error Type

enum SimulatorManagerError: Error, LocalizedError {
    case commandFailed(command: String, output: String, exitCode: Int32)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let command, let output, let exitCode):
            return "simctl \(command) failed (exit \(exitCode)): \(output)"
        }
    }
}

// MARK: - SimulatorManager

final class SimulatorManager: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "SimulatorManager")
    private let lock = NSLock()
    private var _xcodeAvailable: Bool?

    // MARK: - Private Helper

    private func runSimctl(_ arguments: [String]) async -> (output: String, exitCode: Int32) {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["xcrun", "simctl"] + arguments

            let stdout = Pipe()
            proc.standardOutput = stdout
            proc.standardError = Pipe()

            do {
                try proc.run()
                proc.waitUntilExit()
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: (output: output, exitCode: proc.terminationStatus))
            } catch {
                continuation.resume(returning: (output: error.localizedDescription, exitCode: -1))
            }
        }
    }

    // MARK: - Public Methods

    /// Returns all available simulator devices, sorted by runtime then name.
    func listDevices() async -> [SimulatorDevice] {
        let result = await runSimctl(["list", "devices", "--json"])
        guard result.exitCode == 0,
              let data = result.output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devicesMap = json["devices"] as? [String: [[String: Any]]] else {
            logger.warning("listDevices: failed to parse simctl output")
            return []
        }

        var devices: [SimulatorDevice] = []
        for (runtimeKey, deviceList) in devicesMap where !deviceList.isEmpty {
            for entry in deviceList {
                guard let udid = entry["udid"] as? String,
                      let name = entry["name"] as? String,
                      let stateStr = entry["state"] as? String else { continue }
                let device = SimulatorDevice(
                    name: name,
                    udid: udid,
                    state: SimulatorDevice.DeviceState(rawValue: stateStr),
                    runtime: runtimeKey
                )
                devices.append(device)
            }
        }

        return devices.sorted {
            if $0.runtime != $1.runtime { return $0.runtime < $1.runtime }
            return $0.name < $1.name
        }
    }

    /// Boots a simulator device. Exit code 149 (already booted) is treated as a no-op.
    func bootDevice(udid: String) async throws {
        let result = await runSimctl(["boot", udid])
        if result.exitCode == 0 || result.exitCode == 149 { return }
        throw SimulatorManagerError.commandFailed(command: "boot \(udid)", output: result.output, exitCode: result.exitCode)
    }

    /// Shuts down a simulator device.
    func shutdownDevice(udid: String) async throws {
        let result = await runSimctl(["shutdown", udid])
        guard result.exitCode == 0 else {
            throw SimulatorManagerError.commandFailed(command: "shutdown \(udid)", output: result.output, exitCode: result.exitCode)
        }
    }

    /// Takes a screenshot of a simulator device and saves it to savePath. Returns the path.
    @discardableResult
    func takeScreenshot(udid: String, savePath: String) async throws -> String {
        let result = await runSimctl(["io", udid, "screenshot", savePath])
        guard result.exitCode == 0 else {
            throw SimulatorManagerError.commandFailed(command: "io \(udid) screenshot", output: result.output, exitCode: result.exitCode)
        }
        return savePath
    }

    /// Installs an app bundle at appPath onto the specified simulator device.
    func installApp(udid: String, appPath: String) async throws {
        let result = await runSimctl(["install", udid, appPath])
        guard result.exitCode == 0 else {
            throw SimulatorManagerError.commandFailed(command: "install \(udid)", output: result.output, exitCode: result.exitCode)
        }
    }

    /// Returns all available simulator runtimes.
    func availableRuntimes() async -> [SimulatorRuntime] {
        let result = await runSimctl(["list", "runtimes", "--json"])
        guard result.exitCode == 0,
              let data = result.output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runtimeList = json["runtimes"] as? [[String: Any]] else {
            logger.warning("availableRuntimes: failed to parse simctl output")
            return []
        }

        return runtimeList.compactMap { entry -> SimulatorRuntime? in
            guard let name = entry["name"] as? String,
                  let identifier = entry["identifier"] as? String,
                  let version = entry["version"] as? String else { return nil }
            return SimulatorRuntime(name: name, identifier: identifier, version: version)
        }
    }

    /// Returns true if Xcode command-line tools are available. Result is cached.
    func isXcodeAvailable() -> Bool {
        lock.lock()
        let cached = _xcodeAvailable
        lock.unlock()
        if let cached { return cached }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["xcode-select", "-p"]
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
        _xcodeAvailable = available
        lock.unlock()
        return available
    }
}
