import Foundation
import CoreGraphics
import Combine
import os

@Observable
final class IdleDetectionService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "IdleDetection")
    private var timer: AnyCancellable?

    // MARK: - State

    private(set) var idleSeconds: TimeInterval = 0
    private(set) var isIdle: Bool = false
    private(set) var idleLevel: IdleLevel = .active

    // MARK: - Configuration

    var thresholdMinutes: Int = 5 {
        didSet { UserDefaults.standard.set(thresholdMinutes, forKey: "idle.thresholdMinutes") }
    }

    private static let deepIdleSeconds: TimeInterval = 1800 // 30 minutes

    // MARK: - Init

    init() {
        let saved = UserDefaults.standard.integer(forKey: "idle.thresholdMinutes")
        if saved > 0 { thresholdMinutes = saved }
    }

    /// Start polling CGEventSource for idle time every 15 seconds.
    func startMonitoring() {
        guard timer == nil else { return }
        timer = Timer.publish(every: 15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.poll()
            }
        logger.info("Idle detection started (threshold: \(self.thresholdMinutes) min)")
    }

    func stopMonitoring() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - Polling

    private func poll() {
        let anyInputEventType = CGEventType(rawValue: UInt32.max)!
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInputEventType)
        updateIdleState(secondsIdle: seconds)
    }

    /// Update idle state from a given idle duration. Exposed for testing.
    func updateIdleState(secondsIdle: TimeInterval) {
        let previousLevel = idleLevel
        idleSeconds = secondsIdle
        let thresholdSeconds = TimeInterval(thresholdMinutes * 60)

        if secondsIdle >= Self.deepIdleSeconds {
            idleLevel = .deepIdle
            isIdle = true
        } else if secondsIdle >= thresholdSeconds {
            idleLevel = .idle
            isIdle = true
        } else {
            idleLevel = .active
            isIdle = false
        }

        if previousLevel != idleLevel {
            logger.info("Idle level changed: \(previousLevel.rawValue) → \(self.idleLevel.rawValue)")
        }
    }
}
