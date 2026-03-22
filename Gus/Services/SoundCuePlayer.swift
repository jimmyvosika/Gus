import AppKit
import Foundation

/// User-facing tier for task-intake / pipeline audio cues (stored in `UserDefaults`).
enum SoundCueTier: String, CaseIterable, Sendable {
    /// Every mapped pipeline signal, including agent phase handoff.
    case allActivity = "allActivity"
    /// Human-needed, completion, and errors only (no routine handoff ticks).
    case milestonesOnly = "milestonesOnly"

    static let storageKey = "gus.soundCue.tier"

    var label: String {
        switch self {
        case .allActivity: return "All activity sounds"
        case .milestonesOnly: return "Milestones only"
        }
    }
}

/// Concrete Gus events mapped from `TaskIntakeViewModel` / `PipelineObserver` callbacks.
enum SoundCueEvent: Sendable {
    /// Agent pipeline entered the handoff phase (played only in `allActivity` tier).
    case agentHandoff
    /// Human input required (question or awaiting-human phase).
    case humanNeeded
    case taskComplete
    case pipelineError
}

enum SoundCuePlayer {
    /// Short macOS system sounds (by name). Falls back to `beep()` if missing.
    private static let handoffSound = "Tink"
    private static let humanSound = "Ping"
    private static let completeSound = "Glass"
    private static let errorSound = "Basso"

    static func currentTier() -> SoundCueTier {
        let raw = UserDefaults.standard.string(forKey: SoundCueTier.storageKey) ?? SoundCueTier.milestonesOnly.rawValue
        return SoundCueTier(rawValue: raw) ?? .milestonesOnly
    }

    @MainActor
    static func play(_ event: SoundCueEvent) {
        let tier = currentTier()
        switch event {
        case .agentHandoff:
            guard tier == .allActivity else { return }
            playNamed(handoffSound)
        case .humanNeeded:
            playNamed(humanSound)
        case .taskComplete:
            playNamed(completeSound)
        case .pipelineError:
            playNamed(errorSound)
        }
    }

    @MainActor
    private static func playNamed(_ name: String) {
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }
}
