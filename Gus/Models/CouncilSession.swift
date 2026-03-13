import Foundation
import SwiftData

@Model
final class CouncilSession {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var channelID: UUID = UUID()
    var phaseRaw: String = CouncilPhase.assembling.rawValue
    var assignedPersonalityIDsData: Data = Data()
    var roundNumber: Int = 0
    var maxRounds: Int = 3
    var costCents: Int = 0
    var budgetCents: Int = 500
    var createdAt: Date = Date()
    var completedAt: Date?

    var phase: CouncilPhase {
        get { CouncilPhase(rawValue: phaseRaw) ?? .assembling }
        set { phaseRaw = newValue.rawValue }
    }

    var assignedPersonalityIDs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: assignedPersonalityIDsData)) ?? [] }
        set { assignedPersonalityIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    init(taskID: UUID, channelID: UUID) {
        self.id = UUID()
        self.taskID = taskID
        self.channelID = channelID
        self.phaseRaw = CouncilPhase.assembling.rawValue
        self.assignedPersonalityIDsData = Data()
        self.roundNumber = 0
        self.maxRounds = 3
        self.costCents = 0
        self.createdAt = Date()
    }
}
