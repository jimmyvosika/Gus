import Foundation
import AppKit
import os

// MARK: - Power Command Executor Protocol

protocol PowerCommandExecutor: Sendable {
    func scheduleWake(at date: Date) async -> Result<Void, Error>
    func cancelScheduledWake(at date: Date) async -> Result<Void, Error>
}

// MARK: - Default Executor (pmset)

struct DefaultPowerExecutor: PowerCommandExecutor {
    private let logger = Logger(subsystem: "com.shyftblox", category: "DefaultPowerExecutor")

    func scheduleWake(at date: Date) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let formatter = DateFormatter()
                formatter.dateFormat = "MM/dd/yyyy HH:mm:ss"
                let formattedDate = formatter.string(from: date)

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                process.arguments = ["schedule", "wake", formattedDate]
                let errPipe = Pipe()
                process.standardError = errPipe
                process.standardOutput = FileHandle.nullDevice

                do {
                    try process.run()
                    process.waitUntilExit()

                    if process.terminationStatus == 0 {
                        continuation.resume(returning: .success(()))
                    } else {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errMsg = String(data: errData, encoding: .utf8) ?? "Unknown pmset error (exit \(process.terminationStatus))"
                        continuation.resume(returning: .failure(PowerSchedulerError.pmsetFailed(errMsg)))
                    }
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }
    }

    func cancelScheduledWake(at date: Date) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let formatter = DateFormatter()
                formatter.dateFormat = "MM/dd/yyyy HH:mm:ss"
                let formattedDate = formatter.string(from: date)

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                process.arguments = ["schedule", "cancel", "wake", formattedDate]
                let errPipe = Pipe()
                process.standardError = errPipe
                process.standardOutput = FileHandle.nullDevice

                do {
                    try process.run()
                    process.waitUntilExit()

                    if process.terminationStatus == 0 {
                        continuation.resume(returning: .success(()))
                    } else {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errMsg = String(data: errData, encoding: .utf8) ?? "Unknown pmset error (exit \(process.terminationStatus))"
                        continuation.resume(returning: .failure(PowerSchedulerError.pmsetFailed(errMsg)))
                    }
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }
    }
}

// MARK: - Error Type

enum PowerSchedulerError: LocalizedError {
    case pmsetFailed(String)

    var errorDescription: String? {
        switch self {
        case .pmsetFailed(let message):
            return "pmset failed: \(message)"
        }
    }
}

// MARK: - PowerScheduler

/// Manages macOS wake-from-sleep scheduling for overnight batch execution.
/// Schedules hardware wakes via `pmset` and observes natural wake events.
@Observable
final class PowerScheduler: @unchecked Sendable {
    // Persisted via UserDefaults
    var wakeEnabled: Bool = true {
        didSet { UserDefaults.standard.set(wakeEnabled, forKey: "overnight.wakeEnabled") }
    }

    private(set) var lastScheduleError: String? = nil
    private(set) var nextScheduledWake: Date? = nil

    private var wakeObserver: Any?
    private let executor: PowerCommandExecutor
    private let logger = Logger(subsystem: "com.shyftblox", category: "PowerScheduler")

    // MARK: - Init

    init(executor: PowerCommandExecutor = DefaultPowerExecutor()) {
        self.executor = executor
        wakeEnabled = UserDefaults.standard.object(forKey: "overnight.wakeEnabled") != nil
            ? UserDefaults.standard.bool(forKey: "overnight.wakeEnabled")
            : true
    }

    deinit {
        stopObserving()
    }

    // MARK: - Wake Scheduling

    /// Schedule a hardware wake at the next occurrence of `startHour:00:00`.
    func scheduleNextWake(startHour: Int) {
        guard wakeEnabled else { return }

        let wakeDate = PowerScheduler.computeNextWake(startHour: startHour)
        nextScheduledWake = wakeDate
        lastScheduleError = nil

        logger.info("Scheduling wake for \(wakeDate)")

        Task { @MainActor in
            let result = await executor.scheduleWake(at: wakeDate)
            switch result {
            case .success:
                self.lastScheduleError = nil
                self.logger.info("Successfully scheduled wake for \(wakeDate)")
            case .failure(let error):
                self.lastScheduleError = error.localizedDescription
                self.logger.error("Failed to schedule wake: \(error.localizedDescription)")
            }
        }
    }

    /// Cancel the previously scheduled wake and clear state.
    func cancelWake() {
        guard let scheduledDate = nextScheduledWake else { return }
        nextScheduledWake = nil
        lastScheduleError = nil

        Task { @MainActor in
            let result = await executor.cancelScheduledWake(at: scheduledDate)
            switch result {
            case .success:
                self.logger.info("Cancelled scheduled wake")
            case .failure(let error):
                self.lastScheduleError = error.localizedDescription
                self.logger.error("Failed to cancel scheduled wake: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Wake Observation

    /// Register for system wake notifications. Calls `onWake` on the main queue when the Mac wakes.
    func startObservingWake(onWake: @escaping () -> Void) {
        stopObserving()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.logger.info("System woke from sleep")
            onWake()
        }
    }

    /// Remove the wake observer.
    func stopObserving() {
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
    }

    // MARK: - Date Computation

    /// Compute the next occurrence of `startHour:00:00`. If that time has already
    /// passed today, returns tomorrow at `startHour`.
    static func computeNextWake(startHour: Int, from now: Date = Date()) -> Date {
        let cal = Calendar.current
        var components = cal.dateComponents([.year, .month, .day], from: now)
        components.hour = startHour
        components.minute = 0
        components.second = 0
        guard var candidate = cal.date(from: components) else { return now }
        if candidate <= now {
            candidate = cal.date(byAdding: .day, value: 1, to: candidate) ?? candidate
        }
        return candidate
    }
}
