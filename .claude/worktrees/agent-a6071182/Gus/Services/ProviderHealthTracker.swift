import Foundation
import os

/// Tracks real-time health per LLM provider using a sliding window of recent calls.
/// In-memory only — resets on app restart.
final class ProviderHealthTracker: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ProviderHealth")
    private let lock = NSLock()

    enum HealthState: String, Sendable {
        case healthy
        case degraded   // >30% failures in window
        case dead       // >70% failures or 3 consecutive timeouts
    }

    struct ProviderStats: Sendable {
        var results: [CallResult] = []
        var state: HealthState = .healthy
        var lastProbeAt: Date?
        var consecutiveTimeouts: Int = 0
    }

    struct CallResult: Sendable {
        let succeeded: Bool
        let latencyMs: Int
        let costCents: Double
        let isTimeout: Bool
        let timestamp: Date
    }

    private let windowSize: Int
    private let probeIntervalSeconds: TimeInterval
    private var stats: [LLMProvider: ProviderStats] = [:]

    init(windowSize: Int = 20, probeIntervalSeconds: TimeInterval = 60) {
        self.windowSize = windowSize
        self.probeIntervalSeconds = probeIntervalSeconds
    }
}

// MARK: - Record

extension ProviderHealthTracker {
    /// Record the outcome of an API call and update health state.
    func recordCall(provider: LLMProvider, succeeded: Bool, latencyMs: Int, costCents: Double = 0, isTimeout: Bool = false) {
        lock.lock()
        defer { lock.unlock() }

        var providerStats = stats[provider] ?? ProviderStats()

        // A timeout is always a failure regardless of what the caller passes
        let effectiveSucceeded = isTimeout ? false : succeeded

        let result = CallResult(
            succeeded: effectiveSucceeded,
            latencyMs: latencyMs,
            costCents: costCents,
            isTimeout: isTimeout,
            timestamp: Date()
        )
        providerStats.results.append(result)

        // Trim to window
        if providerStats.results.count > windowSize {
            providerStats.results.removeFirst(providerStats.results.count - windowSize)
        }

        // Track consecutive timeouts
        if isTimeout {
            providerStats.consecutiveTimeouts += 1
        } else {
            providerStats.consecutiveTimeouts = 0
        }

        // Update state
        let failures = providerStats.results.filter { !$0.succeeded }.count
        let failureRate = Double(failures) / Double(providerStats.results.count)

        if providerStats.consecutiveTimeouts >= 3 || failureRate > 0.7 {
            if providerStats.state != .dead {
                logger.warning("\(provider.rawValue) marked DEAD (failureRate=\(String(format: "%.0f", failureRate * 100))%, timeouts=\(providerStats.consecutiveTimeouts))")
            }
            providerStats.state = .dead
        } else if failureRate > 0.3 {
            providerStats.state = .degraded
        } else {
            providerStats.state = .healthy
        }

        stats[provider] = providerStats
    }
}

// MARK: - Query

extension ProviderHealthTracker {
    /// Get the current health state for a provider.
    func healthState(for provider: LLMProvider) -> HealthState {
        lock.lock()
        defer { lock.unlock() }
        return _healthState(for: provider)
    }

    /// Lock-free health state lookup — must be called with lock already held.
    private func _healthState(for provider: LLMProvider) -> HealthState {
        stats[provider]?.state ?? .healthy
    }

    /// Whether a dead provider is eligible for a probe (cooldown elapsed).
    func canProbe(provider: LLMProvider) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let providerStats = stats[provider], providerStats.state == .dead else { return false }
        guard let lastProbe = providerStats.lastProbeAt else { return true }
        return Date().timeIntervalSince(lastProbe) >= probeIntervalSeconds
    }

    /// Mark that a probe was sent to a dead provider.
    func markProbed(provider: LLMProvider) {
        lock.lock()
        defer { lock.unlock() }
        stats[provider]?.lastProbeAt = Date()
    }

    /// Get the recommended timeout for a provider based on health state.
    func timeout(for provider: LLMProvider) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        switch _healthState(for: provider) {
        case .healthy: return 60
        case .degraded: return 15
        case .dead: return 10  // only used for probes
        }
    }

    /// Get average latency in ms for a provider (from recent window).
    func averageLatencyMs(for provider: LLMProvider) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let providerStats = stats[provider], !providerStats.results.isEmpty else { return 0 }
        let successes = providerStats.results.filter(\.succeeded)
        guard !successes.isEmpty else { return 0 }
        return successes.reduce(0) { $0 + $1.latencyMs } / successes.count
    }

    /// Get success rate for a provider (0.0–1.0).
    func successRate(for provider: LLMProvider) -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard let providerStats = stats[provider], !providerStats.results.isEmpty else { return 1.0 }
        let successes = providerStats.results.filter(\.succeeded).count
        return Double(successes) / Double(providerStats.results.count)
    }

    /// Snapshot of all provider health states (for dashboard).
    func allHealthStates() -> [LLMProvider: HealthState] {
        lock.lock()
        defer { lock.unlock() }
        var result: [LLMProvider: HealthState] = [:]
        for (provider, providerStats) in stats {
            result[provider] = providerStats.state
        }
        return result
    }
}
