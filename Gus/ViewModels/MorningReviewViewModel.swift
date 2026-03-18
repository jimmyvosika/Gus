import Foundation
import SwiftData
import os

@Observable
@MainActor
final class MorningReviewViewModel {
    // MARK: - Dependencies
    private let modelContext: ModelContext
    private var outcomeTracker: OutcomeTracker?

    // MARK: - 6-Section Data
    /// Tasks that need attention: awaiting human input, isWaitingOn, or stale (in_progress with no activity for >48h)
    var needsAttention: [ProjectTask] = []
    /// Tasks completed (progressRaw == "done") within the lastReviewedAt..now window
    var completedOvernight: [ProjectTask] = []
    /// Tasks currently in progress (progressRaw == "in_progress" or "investigating")
    var inProgress: [ProjectTask] = []
    /// Tasks with a non-nil unblockedAt that falls after lastReviewedAt
    var unblockedToday: [ProjectTask] = []
    /// Aggregated cost/step summary since lastReviewedAt
    var costSummary: CostSummary = CostSummary()
    /// Fresh/not-started tasks with an estimatedMinutes > 0, sorted urgent-first, capped at 10
    var upcomingTasks: [ProjectTask] = []

    // MARK: - State
    var lastReviewedAt: Date {
        get {
            let interval = UserDefaults.standard.double(forKey: "morningReview.lastReviewedAt")
            guard interval > 0 else { return Date().addingTimeInterval(-43200) } // 12h default
            return Date(timeIntervalSince1970: interval)
        }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "morningReview.lastReviewedAt") }
    }
    var isLoading: Bool = false

    // MARK: - Init
    init(modelContext: ModelContext, outcomeTracker: OutcomeTracker? = nil) {
        self.modelContext = modelContext
        self.outcomeTracker = outcomeTracker
    }

    // MARK: - Load / Refresh

    func refresh() {
        isLoading = true
        defer { isLoading = false }

        let now = Date()
        let since = lastReviewedAt

        needsAttention = fetchNeedsAttention(now: now)
        completedOvernight = fetchCompletedOvernight(since: since, now: now)
        inProgress = fetchInProgress()
        unblockedToday = fetchUnblockedToday(since: since)
        costSummary = computeCostSummary()
        upcomingTasks = fetchUpcoming(now: now)
    }

    // MARK: - User Actions

    /// Mark the whole morning review as reviewed — update lastReviewedAt.
    func markReviewed() {
        lastReviewedAt = Date()
    }

    /// Record a "Looks Good" explicit acceptance for a task.
    func recordLooksGood(task: ProjectTask) {
        guard let tracker = outcomeTracker else { return }
        guard !task.lastPipelineModelID.isEmpty else { return }
        let taskID = task.id
        let modelID = task.lastPipelineModelID
        let roleSlug = task.staffingPlan?.assignments.first(where: { $0.phase != "recruitment" })?.roleSlug ?? ""
        Task {
            await tracker.recordOutcome(
                taskID: taskID,
                modelID: modelID,
                roleSlug: roleSlug,
                signal: .accepted,
                weight: 1.0
            )
        }
    }

    // MARK: - Private Fetchers

    /// Needs attention = awaiting human input OR isWaitingOn (stale >48h via waitingStateSince)
    /// OR urgent OR reminder due.
    /// Fields checked in ProjectTask: waitingStateSince: Date?, isUrgent: Bool, isReminderDue: Bool (computed).
    private func fetchNeedsAttention(now: Date) -> [ProjectTask] {
        let staleThreshold = now.addingTimeInterval(-172800) // 48h
        let allTasks = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return allTasks.filter { task in
            // Explicitly waiting on someone (waiting state or name set)
            let isWaiting = task.isWaitingOn
            // Awaiting human confirmation/unblock
            let isAwaitingHuman = task.progressRaw == "awaiting_human"
            // Waiting state set >48h ago (truly stale waiting task)
            let isStaleWaiting = task.waitingStateSince != nil
                && task.waitingStateSince! < staleThreshold
                && !task.isCompleted
            // Marked urgent by the user or pipeline
            let isUrgent = task.isUrgent && !task.isCompleted
            // Reminder is past due
            let isReminderDue = task.isReminderDue && !task.isCompleted
            return isWaiting || isAwaitingHuman || isStaleWaiting || isUrgent || isReminderDue
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    private func fetchCompletedOvernight(since: Date, now: Date) -> [ProjectTask] {
        let allTasks = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return allTasks.filter { task in
            guard let completedAt = task.completedAt else { return false }
            return completedAt > since && completedAt <= now
        }
        .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    private func fetchInProgress() -> [ProjectTask] {
        let allTasks = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return allTasks.filter {
            ($0.progressRaw == "in_progress" || $0.progressRaw == "investigating")
            && !$0.isCompleted
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// Tasks that were recently unblocked: unblockedAt is non-nil and falls after `since`.
    private func fetchUnblockedToday(since: Date) -> [ProjectTask] {
        let allTasks = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return allTasks.filter { task in
            guard let unblockedAt = task.unblockedAt else { return false }
            return unblockedAt > since
        }
        .sorted { ($0.unblockedAt ?? .distantPast) > ($1.unblockedAt ?? .distantPast) }
    }

    private func computeCostSummary() -> CostSummary {
        let since = lastReviewedAt
        let events = (try? modelContext.fetch(FetchDescriptor<AuditEvent>())) ?? []
        let recent = events.filter { $0.timestamp > since }
        let stepCount = recent.filter { $0.kindRaw == "stepCompleted" }.count
        let agentRuns = recent.filter { $0.kindRaw == "taskCompleted" }.count
        return CostSummary(
            stepCount: stepCount,
            agentRuns: agentRuns,
            since: since
        )
    }

    /// Tasks with an estimatedMinutes > 0 that haven't started yet (fresh or not started).
    private func fetchUpcoming(now: Date) -> [ProjectTask] {
        let allTasks = (try? modelContext.fetch(FetchDescriptor<ProjectTask>())) ?? []
        return Array(
            allTasks.filter { task in
                task.estimatedMinutes > 0
                && (task.progressRaw == "fresh" || task.progressRaw == "not_started")
                && !task.isCompleted
            }
            .sorted { $0.isUrgent && !$1.isUrgent }
            .prefix(10)
        )
    }
}

// MARK: - CostSummary

struct CostSummary {
    var stepCount: Int = 0
    var agentRuns: Int = 0
    var since: Date = Date()

    var description: String {
        "\(agentRuns) agent runs, \(stepCount) steps since \(since.formatted(.relative(presentation: .named)))"
    }
}
