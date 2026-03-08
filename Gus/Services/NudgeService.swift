import Foundation
import SwiftData
import Combine

/// Monitors idle state during work hours and suggests starting the next project.
/// Shows a floating "Next Up" panel after configurable idle time.
@Observable
final class NudgeService {
    private let runner: RunnerService
    private let planner: PlannerService
    private let modelContext: ModelContext

    // Public state for the nudge panel
    var shouldShowNudge: Bool = false
    var suggestedProject: Project?
    var suggestedDuration: Int = 0
    var topTasks: [ProjectTask] = []

    // Private state
    private var idleStartedAt: Date?
    private var snoozeUntil: Date?
    private var isDismissedForCurrentIdlePeriod: Bool = false
    private var timer: AnyCancellable?
    private var taskTimerActive: Bool = false
    private var taskTimerObserver: Any?

    /// How long (seconds) the user must be idle before showing the nudge
    private let idleThresholdSeconds: TimeInterval = 5 * 60 // 5 minutes

    init(runner: RunnerService, planner: PlannerService, modelContext: ModelContext) {
        self.runner = runner
        self.planner = planner
        self.modelContext = modelContext

        // Poll every 30 seconds
        timer = Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.evaluate()
            }

        // Observe task timer changes to know when a per-task timer is running
        taskTimerObserver = NotificationCenter.default.addObserver(
            forName: .taskTimerDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let isRunning = (notification.userInfo?["isRunning"] as? Bool) ?? false
            self?.taskTimerActive = isRunning
            if isRunning {
                self?.evaluate()
            }
        }
    }

    deinit {
        timer?.cancel()
        if let observer = taskTimerObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Evaluation

    func evaluate() {
        let isIdle = runner.state.isIdle && !isTaskTimerRunning()

        // Not idle → reset everything
        guard isIdle else {
            resetIdleState()
            return
        }

        // Track when idle started
        if idleStartedAt == nil {
            idleStartedAt = Date()
        }

        // Dismissed for this idle period?
        if isDismissedForCurrentIdlePeriod {
            return
        }

        // Snoozed and not expired?
        if let snoozeEnd = snoozeUntil, Date() < snoozeEnd {
            return
        }
        snoozeUntil = nil // Expired snooze

        // Haven't been idle long enough?
        guard let idleStart = idleStartedAt,
              Date().timeIntervalSince(idleStart) >= idleThresholdSeconds else {
            return
        }

        // Is there a next suggestion?
        guard let suggestion = planner.nextBlock else {
            shouldShowNudge = false
            return
        }

        // Is the suggested project actually scheduled right now?
        guard let project = fetchProject(id: suggestion.projectID),
              isProjectScheduledNow(project) else {
            shouldShowNudge = false
            return
        }

        // All checks pass — show the nudge
        suggestedProject = project
        suggestedDuration = suggestion.durationMinutes
        topTasks = ProjectTasksViewModel.topIncompleteTasks(
            for: project,
            limit: 3,
            modelContext: modelContext
        )
        shouldShowNudge = true
    }

    // MARK: - Actions

    func snooze(minutes: Int) {
        snoozeUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        shouldShowNudge = false
    }

    func dismiss() {
        isDismissedForCurrentIdlePeriod = true
        shouldShowNudge = false
    }

    /// Called externally when the user clicks "Start" on the nudge
    func startSuggested() {
        shouldShowNudge = false
        resetIdleState()
    }

    // MARK: - Helpers

    private func resetIdleState() {
        if !runner.state.isIdle || isTaskTimerRunning() {
            // Fully reset when actually working
            idleStartedAt = nil
            isDismissedForCurrentIdlePeriod = false
            snoozeUntil = nil
        }
        shouldShowNudge = false
    }

    private func isTaskTimerRunning() -> Bool {
        return taskTimerActive
    }

    private func isProjectScheduledNow(_ project: Project) -> Bool {
        guard let rules = project.rules else { return false }
        if !rules.allowedSlots.isEmpty {
            return ScheduleService.isEligible(allowedSlots: rules.allowedSlots)
        } else {
            return BucketService.isEligible(
                dayMask: rules.dayMask,
                bucketMask: rules.bucketMask
            )
        }
    }

    private func fetchProject(id: UUID) -> Project? {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }
}
