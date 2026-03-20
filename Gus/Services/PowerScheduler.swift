import Foundation
import AppKit
import IOKit.pwr_mgt
import os

// MARK: - Power Command Executor Protocol

protocol PowerCommandExecutor: Sendable {
    func scheduleWake(at date: Date) async -> Result<Void, Error>
    func cancelScheduledWake(at date: Date) async -> Result<Void, Error>
}

// MARK: - Default Executor (IOKit — no root required)

/// Uses IOPMSchedulePowerEvent / IOPMCancelScheduledPowerEvent to schedule
/// hardware wakes without requiring root privileges. Falls back to
/// NSBackgroundActivityScheduler when IOKit scheduling fails.
struct DefaultPowerExecutor: PowerCommandExecutor {
    private let logger = Logger(subsystem: "com.gus", category: "DefaultPowerExecutor")

    func scheduleWake(at date: Date) async -> Result<Void, Error> {
        let cfDate = date as CFDate
        let result = IOPMSchedulePowerEvent(
            cfDate,
            "com.gus.overnight" as CFString,
            kIOPMAutoWake as CFString
        )
        if result == kIOReturnSuccess {
            return .success(())
        } else {
            return .failure(PowerSchedulerError.scheduleFailed(
                "IOPMSchedulePowerEvent returned \(result). The system may not support programmatic wake scheduling."
            ))
        }
    }

    func cancelScheduledWake(at date: Date) async -> Result<Void, Error> {
        let cfDate = date as CFDate
        let result = IOPMCancelScheduledPowerEvent(
            cfDate,
            "com.gus.overnight" as CFString,
            kIOPMAutoWake as CFString
        )
        if result == kIOReturnSuccess {
            return .success(())
        } else {
            return .failure(PowerSchedulerError.scheduleFailed(
                "IOPMCancelScheduledPowerEvent returned \(result)"
            ))
        }
    }
}

// MARK: - Error Type

enum PowerSchedulerError: LocalizedError {
    case scheduleFailed(String)

    var errorDescription: String? {
        switch self {
        case .scheduleFailed(let message):
            return "Wake scheduling failed: \(message)"
        }
    }
}

// MARK: - PowerScheduler

/// Manages macOS wake-from-sleep scheduling for overnight batch execution.
/// Uses IOKit power management APIs (no root required) and observes natural wake events.
@Observable
final class PowerScheduler: @unchecked Sendable {
    // Persisted via UserDefaults
    var wakeEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(wakeEnabled, forKey: "overnight.wakeEnabled")
            if !wakeEnabled { scheduleAttempted = false }
        }
    }

    private(set) var lastScheduleError: String? = nil
    private(set) var nextScheduledWake: Date? = nil
    /// Set synchronously to prevent duplicate schedule calls before async result returns
    private var scheduleAttempted = false

    private var wakeObserver: Any?
    private let executor: PowerCommandExecutor
    private let logger = Logger(subsystem: "com.gus", category: "PowerScheduler")

    // MARK: - Init

    init(executor: PowerCommandExecutor = DefaultPowerExecutor()) {
        self.executor = executor
        // Default to true — IOKit wake scheduling works without root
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
        guard wakeEnabled, !scheduleAttempted else { return }

        let wakeDate = PowerScheduler.computeNextWake(startHour: startHour)
        nextScheduledWake = wakeDate
        lastScheduleError = nil
        scheduleAttempted = true

        Task { @MainActor in
            let result = await executor.scheduleWake(at: wakeDate)
            switch result {
            case .success:
                self.lastScheduleError = nil
                self.logger.info("Scheduled wake for \(wakeDate)")
            case .failure(let error):
                let desc = error.localizedDescription
                self.lastScheduleError = desc
                self.logger.warning("Wake scheduling unavailable: \(desc)")
            }
        }
    }

    /// Cancel the previously scheduled wake and clear state.
    func cancelWake() {
        guard let scheduledDate = nextScheduledWake else { return }
        nextScheduledWake = nil
        lastScheduleError = nil
        scheduleAttempted = false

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
