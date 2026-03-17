import Foundation
import SwiftData
import os

@Observable
final class DeadManSwitch: @unchecked Sendable {
    var isArmed: Bool = true
    var inactivityThresholdHours: Int = 48
    var hasTripped: Bool = false
    var ownerName: String = "the owner"

    private let interactionTracker: InteractionTracker
    private weak var agentScheduler: AgentScheduler?
    private var whatsAppService: WhatsAppService?
    private var modelContext: ModelContext?
    private let logger = Logger(subsystem: "com.gus", category: "DeadManSwitch")

    var lastInteractionAt: Date { interactionTracker.lastInteractionAt }

    init(interactionTracker: InteractionTracker, agentScheduler: AgentScheduler? = nil) {
        self.interactionTracker = interactionTracker
        self.agentScheduler = agentScheduler
    }

    func configure(whatsAppService: WhatsAppService?, modelContext: ModelContext?) {
        self.whatsAppService = whatsAppService
        self.modelContext = modelContext
    }

    func checkAndTrip() {
        guard isArmed, !hasTripped else { return }

        let elapsed = Date().timeIntervalSince(lastInteractionAt)
        let thresholdSeconds = Double(inactivityThresholdHours) * 3600

        guard elapsed >= thresholdSeconds else { return }

        hasTripped = true
        let hours = Int(elapsed / 3600)
        logger.warning("Dead man's switch tripped — no interaction in \(hours) hours")

        agentScheduler?.pauseAll()

        if let wa = whatsAppService {
            Task {
                await wa.sendMessage("GUS dead man's switch tripped — all agents paused. No interaction in \(hours) hours.")
            }
        }

        notifyEmergencyContacts(hours: hours)
    }

    func recordInteraction() {
        interactionTracker.recordInteraction()
    }

    func reset() {
        hasTripped = false
        isArmed = true
        interactionTracker.recordInteraction()
        logger.info("Dead man's switch reset — agents may be resumed")
    }

    private func notifyEmergencyContacts(hours: Int) {
        guard let context = modelContext else { return }
        let desc = FetchDescriptor<EmergencyContact>(
            predicate: #Predicate<EmergencyContact> { $0.isEnabled == true }
        )
        guard let contacts = try? context.fetch(desc), !contacts.isEmpty else { return }

        for contact in contacts {
            logger.info("Notifying emergency contact: \(contact.name) at \(contact.phone)")
            if let wa = whatsAppService {
                Task {
                    await wa.sendMessage("GUS has paused all agents for \(self.ownerName). No interaction in \(hours) hours. This is an automated safety message.")
                }
            }
        }
    }
}
