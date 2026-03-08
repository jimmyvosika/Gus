import Foundation
import SwiftData

struct ProjectProgress: Identifiable {
    let id: UUID
    let name: String
    let colorHex: String
    let iconType: String
    let iconEmoji: String
    let logoData: Data?
    let doneMinutes: Int
    let goalMinutes: Int

    var fraction: Double {
        guard goalMinutes > 0 else { return 0 }
        return Double(doneMinutes) / Double(goalMinutes)
    }
}

@Observable
final class WeekViewModel {
    private let modelContext: ModelContext
    private let weekService: WeekService

    var projects: [ProjectProgress] = []
    var totalDone: Int = 0
    var totalGoal: Int = 0

    init(modelContext: ModelContext, weekService: WeekService) {
        self.modelContext = modelContext
        self.weekService = weekService
    }

    func refresh() {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        let allProjects = (try? modelContext.fetch(descriptor)) ?? []
        let week = weekService.getOrCreateCurrentWeek()

        projects = allProjects.map { project in
            let done = weekService.minutesLogged(for: project, in: week)
            let goal = weekService.effectiveGoal(for: project, in: week)
            return ProjectProgress(
                id: project.id,
                name: project.name,
                colorHex: project.colorHex,
                iconType: project.iconType,
                iconEmoji: project.iconEmoji,
                logoData: project.logoData,
                doneMinutes: done,
                goalMinutes: goal
            )
        }

        totalDone = projects.reduce(0) { $0 + $1.doneMinutes }
        totalGoal = projects.reduce(0) { $0 + $1.goalMinutes }
    }
}
