import Foundation
import SwiftData

@Observable
final class TodayViewModel {
    let planner: PlannerService
    let runner: RunnerService
    private let modelContext: ModelContext

    init(modelContext: ModelContext, planner: PlannerService, runner: RunnerService) {
        self.modelContext = modelContext
        self.planner = planner
        self.runner = runner
    }

    var queue: [BlockSuggestion] { planner.currentQueue }
    var weekPlan: [DayPlan] { planner.weekPlan }

    func startBlock(_ suggestion: BlockSuggestion) {
        let targetID = suggestion.projectID
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == targetID }
        )
        guard let project = try? modelContext.fetch(descriptor).first else { return }
        runner.start(project: project, durationMinutes: suggestion.durationMinutes)
        let actions = project.launchActions
        let folderPath = project.localFolderPath
        Task { @MainActor in
            LaunchActionRunner.execute(actions: actions, projectFolderPath: folderPath)
        }
        planner.refresh()
    }

    func refresh() {
        planner.refresh()
    }
}
