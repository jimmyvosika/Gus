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
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        projects = (try? modelContext.fetch(descriptor)) ?? []
    }

    func addProject(
        name: String,
        colorHex: String,
        iconType: String = "circle",
        iconEmoji: String = "",
        logoData: Data? = nil,
        weeklyGoalMinutes: Int,
        preferredBlock: Int = 60,
        scheduledSlots: Data? = nil,
        enforcementMode: EnforcementMode = .hard,
        localFolderPath: String = ""
    ) {
        let project = Project(
            name: name,
            colorHex: colorHex,
            weeklyGoalMinutes: weeklyGoalMinutes,
            minBlockMinutes: max(15, preferredBlock - 15),
            preferredBlockMinutes: preferredBlock,
            maxBlockMinutes: preferredBlock * 2
        )
        project.iconType = iconType
        project.iconEmoji = iconEmoji
        project.logoData = logoData
        project.localFolderPath = localFolderPath
        modelContext.insert(project)

        let rules = ProjectRules(
            dayMask: Weekday.allDays,
            bucketMask: TimeBucket.allMask,
            project: project,
            enforcementMode: enforcementMode
        )
        if let slots = scheduledSlots {
            rules.allowedSlots = slots
            rules.preferredSlots = slots
        }
        modelContext.insert(rules)
        try? modelContext.save()
        refresh()

        // Notify menu bar to refresh
        NotificationCenter.default.post(name: .projectListChanged, object: nil)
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

// MARK: - Notifications

extension Notification.Name {
    static let projectListChanged = Notification.Name("projectListChanged")
    static let projectDidDelete = Notification.Name("projectDidDelete")
}
