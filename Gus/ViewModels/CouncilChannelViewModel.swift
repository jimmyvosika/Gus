import Foundation

@Observable
final class CouncilChannelViewModel {
    var phase: CouncilPhase = .assembling
    var roundNumber: Int = 0
    var costCents: Int = 0
    var assignedPersonalities: [AgentPersonality] = []
    var messages: [ChannelMessage] = []
    var humanInput: String = ""

    func sendHumanDirective() {
        guard !humanInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // TODO: Wire to council orchestrator
        humanInput = ""
    }
}
