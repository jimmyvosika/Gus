import Foundation
import SwiftData
import Combine

@Observable
final class CouncilChannelViewModel {
    private let channelService: ChannelService
    private let personalityRegistry: PersonalityRegistry
    private var timer: AnyCancellable?

    let channelID: UUID
    var messages: [ChannelMessage] = []
    var canLoadMore: Bool = true
    var phase: CouncilPhase = .assembling
    var roundNumber: Int = 0
    var costCents: Int = 0
    var assignedPersonalities: [AgentPersonality] = []
    var humanInput: String = ""

    init(channelID: UUID, channelService: ChannelService, registry: PersonalityRegistry) {
        self.channelID = channelID
        self.channelService = channelService
        self.personalityRegistry = registry
        refresh()
        startPolling()
    }

    func refresh() {
        messages = channelService.recentMessages(channelID: channelID, count: 100)
    }

    func loadOlderMessages() {
        guard let oldest = messages.first else { return }
        let older = channelService.messages(channelID: channelID, before: oldest.timestamp, limit: 50)
        if older.isEmpty {
            canLoadMore = false
        } else {
            messages = older + messages
        }
    }

    func sendHumanDirective() {
        let text = humanInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let msg = ChannelMessage(
            id: UUID(), channelID: channelID,
            senderPersonalityID: nil, senderModelID: nil,
            recipientPersonalityID: nil,
            messageType: .humanDirective,
            content: text, metadata: [:],
            timestamp: Date(), segmentIndex: 0
        )
        channelService.post(message: msg)
        humanInput = ""
        refresh()
    }

    func updateSessionState(session: CouncilSession) {
        phase = session.phase
        roundNumber = session.roundNumber
        costCents = session.costCents
        assignedPersonalities = session.assignedPersonalityIDs.compactMap {
            personalityRegistry.personality(id: $0)
        }
    }

    func colorForPersonality(_ id: String?) -> String {
        guard let id else { return "purple" } // human = purple
        let colors = ["blue", "green", "orange", "red", "teal", "pink", "indigo", "mint"]
        let index = abs(id.hashValue) % colors.count
        return colors[index]
    }

    private func startPolling() {
        timer = Timer.publish(every: 2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    deinit {
        timer?.cancel()
    }
}
