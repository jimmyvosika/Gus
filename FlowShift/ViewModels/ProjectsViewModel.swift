import Foundation
import SwiftData

@Observable
final class ProjectsViewModel {
    private let modelContext: ModelContext

    var projects: [Project] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func refresh() {
        let descriptor = FetchDescriptor<Project>(sortBy: [SortDescriptor(\.name)])
        projects = (try? modelContext.fetch(descriptor)) ?? []
    }

    func addProject(
        name: String,
        colorHex: String,
        weeklyGoalMinutes: Int,
        dayMask: Int,
        bucketMask: Int,
        preferBucketMask: Int = 0,
        enforcementMode: EnforcementMode = .hard,
        minBlock: Int = 30,
        preferredBlock: Int = 60,
        maxBlock: Int = 120,
        logoData: Data? = nil
    ) {
        let project = Project(
            name: name,
            colorHex: colorHex,
            weeklyGoalMinutes: weeklyGoalMinutes,
            minBlockMinutes: minBlock,
            preferredBlockMinutes: preferredBlock,
            maxBlockMinutes: maxBlock
        )
        project.logoData = logoData
        modelContext.insert(project)

        let rules = ProjectRules(
            dayMask: dayMask,
            bucketMask: bucketMask,
            project: project,
            preferBucketMask: preferBucketMask,
            enforcementMode: enforcementMode
        )
        modelContext.insert(rules)
        try? modelContext.save()
        refresh()
    }

    func deleteProject(_ project: Project) {
        modelContext.delete(project)
        try? modelContext.save()
        refresh()
    }

    func saveChanges() {
        try? modelContext.save()
    }
}
