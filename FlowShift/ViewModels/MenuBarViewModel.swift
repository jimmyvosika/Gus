import Foundation
import SwiftData
import AppKit
import UserNotifications
import Combine

@Observable
final class MenuBarViewModel {
    let runner: RunnerService
    let planner: PlannerService
    let weekService: WeekService
    private let modelContext: ModelContext

    /// Bumped when task data changes in another window, forcing re-evaluation of task queries
    var taskDataVersion: Int = 0
    private var taskObserver: Any?

    // Task timing (from per-task timers in project windows)
    var taskTimingProjectName: String?
    private(set) var taskTimingProjectColorHex: String?
    private(set) var taskTimingStartedAt: Date?
    var taskTimingElapsed: Int = 0
    private var taskTimingTimer: AnyCancellable?
    private var taskTimerObserver: Any?

    // Task timing icon fields (carried via notification)
    private(set) var taskTimingIconType: String = "circle"
    private(set) var taskTimingIconEmoji: String = ""
    private(set) var taskTimingLogoData: Data?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.weekService = WeekService(modelContext: modelContext)
        self.runner = RunnerService(modelContext: modelContext)
        self.planner = PlannerService(modelContext: modelContext, weekService: weekService)

        // Reset recurring tasks that were completed in previous weeks
        weekService.resetRecurringTasks()

        taskObserver = NotificationCenter.default.addObserver(
            forName: .taskDataDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.taskDataVersion += 1
        }

        taskTimerObserver = NotificationCenter.default.addObserver(
            forName: .taskTimerDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleTaskTimerChange(notification)
        }
    }

    deinit {
        if let observer = taskObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = taskTimerObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        taskTimingTimer?.cancel()
    }

    // MARK: - Computed properties

    var menuBarTitle: String {
        let urgent = hasAnyUrgentTasks ? " 🚨" : ""
        switch runner.state {
        case .idle:
            // Show task timing if a per-task timer is running
            if let projectName = taskTimingProjectName {
                return "\(projectName) | \(TimeFormatting.countdown(seconds: taskTimingElapsed))\(urgent)"
            }
            return "FlowShift\(urgent)"
        case .running(_, _, let remaining):
            let name = currentProjectName ?? "Working"
            return "\(name) | \(TimeFormatting.countdown(seconds: remaining))\(urgent)"
        case .paused(_, let remaining):
            let name = currentProjectName ?? "Paused"
            return "\(name) | \(TimeFormatting.countdown(seconds: remaining))\(urgent)"
        }
    }

    var menuBarIcon: String {
        switch runner.state {
        case .idle:
            return taskTimingProjectName != nil ? "circle.fill" : "circle"
        case .running:
            return "circle.fill"
        case .paused:
            return "pause.circle.fill"
        }
    }

    /// Active project color for tinting the menu bar icon
    var activeProjectColorHex: String? {
        if !runner.state.isIdle {
            return currentProjectColor
        }
        // Show project color when task timer is running
        return taskTimingProjectColorHex
    }

    /// Create a project icon NSImage for the menu bar (non-template so macOS shows color/emoji/logo)
    var menuBarIconNSImage: NSImage? {
        // Determine which icon info to use: active focus block or task timer
        let iconType: String
        let colorHex: String
        let emoji: String
        let logoData: Data?

        if let id = runner.state.currentProjectID, let project = fetchProject(id: id) {
            iconType = project.iconType
            colorHex = project.colorHex
            emoji = project.iconEmoji
            logoData = project.logoData
        } else if taskTimingProjectName != nil {
            iconType = taskTimingIconType
            colorHex = taskTimingProjectColorHex ?? "#888"
            emoji = taskTimingIconEmoji
            logoData = taskTimingLogoData
        } else {
            return nil
        }

        let size: CGFloat = 16

        switch iconType {
        case "emoji" where !emoji.isEmpty:
            return renderEmojiIcon(emoji, size: size)
        case "logo":
            if let data = logoData, let nsImage = NSImage(data: data) {
                return renderLogoIcon(nsImage, size: size)
            }
            return renderCircleIcon(hex: colorHex, size: size)
        default:
            return renderCircleIcon(hex: colorHex, size: size)
        }
    }

    // MARK: - Icon Rendering Helpers

    private func renderCircleIcon(hex: String, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()

        var hexStr = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexStr.hasPrefix("#") { hexStr.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: hexStr).scanHexInt64(&rgb)
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0

        NSColor(red: r, green: g, blue: b, alpha: 1.0).setFill()
        NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: size - 4, height: size - 4)).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func renderEmojiIcon(_ emoji: String, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        let str = emoji as NSString
        let fontSize = size * 0.85
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize)
        ]
        let strSize = str.size(withAttributes: attributes)
        let point = NSPoint(
            x: (size - strSize.width) / 2,
            y: (size - strSize.height) / 2
        )
        str.draw(at: point, withAttributes: attributes)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func renderLogoIcon(_ source: NSImage, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        source.draw(
            in: NSRect(x: 0, y: 0, width: size, height: size),
            from: NSRect(origin: .zero, size: source.size),
            operation: .sourceOver,
            fraction: 1.0
        )
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    /// Project summaries for today (from planner)
    var todaySummaries: [ProjectDaySummary] {
        planner.projectSummaries
    }

    /// Look up today's summary for a specific project
    func todaySummary(for projectID: UUID) -> ProjectDaySummary? {
        planner.projectSummaries.first { $0.projectID == projectID }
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

    func cancelBlock() {
        runner.cancel()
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

    /// Tooltip showing top 3 incomplete tasks for a project
    func taskTooltip(for project: Project) -> String {
        _ = taskDataVersion
        let tasks = ProjectTasksViewModel.topIncompleteTasks(
            for: project,
            limit: 3,
            modelContext: modelContext
        )
        if tasks.isEmpty {
            return project.name
        }
        let lines = tasks.map { ($0.isUrgent ? "🚨 " : "☐ ") + $0.title }
        return lines.joined(separator: "\n")
    }

    /// Count of incomplete tasks for a project
    func incompleteTaskCount(for project: Project) -> Int {
        _ = taskDataVersion  // Observe changes from task windows
        return ProjectTasksViewModel.incompleteTaskCount(for: project, modelContext: modelContext)
    }

    /// Whether a project has urgent incomplete tasks
    func hasUrgentTasks(for project: Project) -> Bool {
        _ = taskDataVersion
        return ProjectTasksViewModel.hasUrgentTasks(for: project, modelContext: modelContext)
    }

    /// Whether any project has urgent tasks (for menu bar title indicator)
    var hasAnyUrgentTasks: Bool {
        _ = taskDataVersion
        return ProjectTasksViewModel.hasAnyUrgentTasks(modelContext: modelContext)
    }

    /// Whether a per-task timer is currently running (for menu bar dropdown)
    var isTaskTimerRunning: Bool {
        taskTimingProjectName != nil
    }

    private func handleTaskTimerChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let isRunning = userInfo["isRunning"] as? Bool else { return }

        if isRunning {
            taskTimingProjectName = userInfo["projectName"] as? String
            taskTimingProjectColorHex = userInfo["projectColorHex"] as? String
            taskTimingStartedAt = userInfo["startedAt"] as? Date
            taskTimingIconType = (userInfo["iconType"] as? String) ?? "circle"
            taskTimingIconEmoji = (userInfo["iconEmoji"] as? String) ?? ""
            taskTimingLogoData = userInfo["logoData"] as? Data
            taskTimingElapsed = 0

            // Start elapsed-time ticker
            taskTimingTimer?.cancel()
            taskTimingTimer = Timer.publish(every: 1.0, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in
                    guard let self, let startedAt = self.taskTimingStartedAt else { return }
                    self.taskTimingElapsed = Int(Date().timeIntervalSince(startedAt))
                }
        } else {
            taskTimingProjectName = nil
            taskTimingProjectColorHex = nil
            taskTimingStartedAt = nil
            taskTimingIconType = "circle"
            taskTimingIconEmoji = ""
            taskTimingLogoData = nil
            taskTimingElapsed = 0
            taskTimingTimer?.cancel()
            taskTimingTimer = nil
        }
    }

    func fetchProject(id: UUID) -> Project? {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }
}
