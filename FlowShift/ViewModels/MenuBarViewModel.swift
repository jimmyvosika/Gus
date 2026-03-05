import Foundation
import SwiftData
import UserNotifications

@Observable
final class MenuBarViewModel {
    let runner: RunnerService
    let planner: PlannerService
    let weekService: WeekService
    private let modelContext: ModelContext

    var showingNoteField = false

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.weekService = WeekService(modelContext: modelContext)
        self.runner = RunnerService(modelContext: modelContext)
        self.planner = PlannerService(modelContext: modelContext, weekService: weekService)
    }

    // MARK: - Computed properties

    var menuBarTitle: String {
        switch runner.state {
        case .idle:
            return "FlowShift"
        case .running(_, _, let remaining):
            let name = currentProjectName ?? "Working"
            return "\(name) | \(TimeFormatting.countdown(seconds: remaining))"
        case .paused(_, let remaining):
            let name = currentProjectName ?? "Paused"
            return "\(name) | \(TimeFormatting.countdown(seconds: remaining))"
        }
    }

    var menuBarIcon: String {
        switch runner.state {
        case .idle: "circle"
        case .running: "circle.fill"
        case .paused: "pause.circle.fill"
        }
    }

    var currentProjectName: String? {
        guard let id = runner.state.currentProjectID else { return nil }
        return fetchProject(id: id)?.name
    }

    var currentProjectColor: String? {
        guard let id = runner.state.currentProjectID else { return nil }
        return fetchProject(id: id)?.colorHex
    }

    var allProjects: [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Actions

    func startBlock(project: Project, durationMinutes: Int? = nil) {
        let duration = durationMinutes ?? project.preferredBlockMinutes
        runner.start(project: project, durationMinutes: duration)
        planner.refresh()
    }

    func startNextSuggestion() {
        guard let suggestion = planner.nextBlock,
              let project = fetchProject(id: suggestion.projectID) else { return }
        runner.start(project: project, durationMinutes: suggestion.durationMinutes)
        planner.refresh()
    }

    func pauseResume() {
        if runner.state.isRunning {
            runner.pause()
        } else if runner.state.isPaused {
            runner.resume()
        }
    }

    func extend(minutes: Int) {
        runner.extend(minutes: minutes)
    }

    func finishBlock() {
        runner.finish()
        planner.refresh()
    }

    func switchProject(_ project: Project) {
        let duration = project.preferredBlockMinutes
        runner.switchTo(project: project, durationMinutes: duration)
        planner.refresh()
    }

    func refreshSuggestions() {
        planner.refresh()
    }

    // MARK: - Notifications

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func sendFiveMinuteWarning() {
        let content = UNMutableNotificationContent()
        content.title = "FlowShift"
        content.body = "5 minutes remaining on \(currentProjectName ?? "current block")"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "fiveMinWarning",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Helpers

    func fetchProject(id: UUID) -> Project? {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }
}
