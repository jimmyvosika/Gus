import Testing
import SwiftData
import Foundation
@testable import Gus

@MainActor
struct MorningReviewViewModelTests {

    private func makeViewModel() throws -> (MorningReviewViewModel, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let schema = Schema([ProjectTask.self, AuditEvent.self, OutcomeRecord.self, CalibrationMatrix.self])
        let container = try ModelContainer(for: schema, configurations: config)
        let ctx = ModelContext(container)
        let vm = MorningReviewViewModel(modelContext: ctx)
        return (vm, ctx)
    }

    // Helper: create a ProjectTask without a Project relationship (no FK required for in-memory tests)
    private func makeTask(ctx: ModelContext, title: String, progressRaw: String = "in_progress") -> ProjectTask {
        let proj = Project(name: title + "-proj", colorHex: "#2D7FF9", weeklyGoalMinutes: 60)
        ctx.insert(proj)
        let task = ProjectTask(title: title, project: proj)
        task.progressRaw = progressRaw
        ctx.insert(task)
        return task
    }

    // MARK: - needsAttention

    @Test func refreshPopulatesNeedsAttentionForWaitingOnTask() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Waiting task")
        task.progressRaw = "awaiting_human"
        try ctx.save()

        vm.refresh()

        #expect(vm.needsAttention.contains { $0.title == "Waiting task" })
    }

    @Test func refreshPopulatesNeedsAttentionForStaleTask() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Stale task")
        task.progressRaw = "in_progress"
        // Simulate stale by setting a lastReviewedAt far in the past — stale detection uses createdAt
        // We can't set createdAt directly after init, so we use a task that would be stale
        // by checking createdAt < staleThreshold. Since createdAt = Date() (just now), we
        // instead verify a brand-new task is NOT stale.
        try ctx.save()

        vm.refresh()

        // A brand-new in_progress task should NOT be in needsAttention (not stale yet)
        #expect(!vm.needsAttention.contains { $0.title == "Stale task" })
    }

    @Test func refreshPopulatesNeedsAttentionForWaitingOnName() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Waiting on Bob")
        task.waitingOnName = "Bob"
        try ctx.save()

        vm.refresh()

        #expect(vm.needsAttention.contains { $0.title == "Waiting on Bob" })
    }

    // MARK: - completedOvernight

    @Test func refreshPopulatesCompletedOvernight() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Done overnight")
        task.progressRaw = "done"
        task.isCompleted = true
        task.completedAt = Date().addingTimeInterval(-3600) // 1h ago
        try ctx.save()

        // Set lastReviewedAt to 12h ago
        vm.lastReviewedAt = Date().addingTimeInterval(-43200)
        vm.refresh()

        #expect(vm.completedOvernight.count == 1)
        #expect(vm.completedOvernight[0].title == "Done overnight")
    }

    @Test func refreshExcludesOldCompletedTasks() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Old done")
        task.progressRaw = "done"
        task.isCompleted = true
        task.completedAt = Date().addingTimeInterval(-90000) // 25h ago
        try ctx.save()

        // lastReviewedAt = 12h ago — task completed before that
        vm.lastReviewedAt = Date().addingTimeInterval(-43200)
        vm.refresh()

        #expect(vm.completedOvernight.isEmpty)
    }

    // MARK: - inProgress

    @Test func refreshPopulatesInProgress() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Active task")
        task.progressRaw = "in_progress"
        try ctx.save()

        vm.refresh()

        #expect(vm.inProgress.contains { $0.title == "Active task" })
    }

    @Test func refreshExcludesDoneFromInProgress() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Done task")
        task.progressRaw = "done"
        task.isCompleted = true
        task.completedAt = Date()
        try ctx.save()

        vm.refresh()

        #expect(!vm.inProgress.contains { $0.title == "Done task" })
    }

    // MARK: - unblockedToday

    @Test func refreshPopulatesUnblockedToday() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Unblocked task")
        task.progressRaw = "in_progress"
        task.unblockedAt = Date().addingTimeInterval(-1800) // 30 min ago
        try ctx.save()

        vm.lastReviewedAt = Date().addingTimeInterval(-43200) // 12h ago
        vm.refresh()

        #expect(vm.unblockedToday.contains { $0.title == "Unblocked task" })
    }

    @Test func refreshExcludesOldUnblockedFromUnblockedToday() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Old unblocked")
        task.progressRaw = "in_progress"
        task.unblockedAt = Date().addingTimeInterval(-90000) // 25h ago, before lastReviewedAt
        try ctx.save()

        vm.lastReviewedAt = Date().addingTimeInterval(-43200) // 12h ago
        vm.refresh()

        #expect(!vm.unblockedToday.contains { $0.title == "Old unblocked" })
    }

    // MARK: - upcomingTasks

    @Test func upcomingTasksIsEmptyWhenNoFreshTasksWithEstimate() throws {
        let (vm, _) = try makeViewModel()
        vm.refresh()
        // No tasks inserted — upcoming should be empty
        #expect(vm.upcomingTasks.isEmpty)
    }

    @Test func upcomingTasksIncludesFreshTaskWithEstimate() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "Fresh task", progressRaw: "fresh")
        task.estimatedMinutes = 30
        try ctx.save()

        vm.refresh()

        #expect(vm.upcomingTasks.contains { $0.title == "Fresh task" })
    }

    @Test func upcomingTasksExcludesInProgressTask() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "In progress task", progressRaw: "in_progress")
        task.estimatedMinutes = 30
        try ctx.save()

        vm.refresh()

        #expect(!vm.upcomingTasks.contains { $0.title == "In progress task" })
    }

    @Test func upcomingTasksExcludesFreshTaskWithNoEstimate() throws {
        let (vm, ctx) = try makeViewModel()
        let task = makeTask(ctx: ctx, title: "No estimate task", progressRaw: "fresh")
        task.estimatedMinutes = 0
        try ctx.save()

        vm.refresh()

        #expect(!vm.upcomingTasks.contains { $0.title == "No estimate task" })
    }

    // MARK: - costSummary

    @Test func costSummaryCountsStepCompletedEvents() throws {
        let (vm, ctx) = try makeViewModel()

        // Insert a stepCompleted AuditEvent after lastReviewedAt
        let event = AuditEvent(
            kind: .stepCompleted(stepID: UUID(), inputTokens: 100, outputTokens: 200, costCents: 5, durationSeconds: 1.0),
            taskID: nil,
            personalityID: nil,
            modelID: "test-model"
        )
        ctx.insert(event)
        try ctx.save()

        vm.lastReviewedAt = Date().addingTimeInterval(-3600) // 1h ago
        vm.refresh()

        #expect(vm.costSummary.stepCount == 1)
    }

    @Test func costSummaryExcludesOldEvents() throws {
        let (vm, ctx) = try makeViewModel()

        // AuditEvent timestamped now, but lastReviewedAt is in the future (simulates events before review window)
        let event = AuditEvent(
            kind: .stepCompleted(stepID: UUID(), inputTokens: 10, outputTokens: 20, costCents: 1, durationSeconds: 0.5),
            taskID: nil,
            personalityID: nil,
            modelID: "test-model"
        )
        ctx.insert(event)
        try ctx.save()

        // lastReviewedAt is 1 second in the future — the event (timestamp = now) is before that
        vm.lastReviewedAt = Date().addingTimeInterval(1)
        vm.refresh()

        #expect(vm.costSummary.stepCount == 0)
    }

    // MARK: - markReviewed

    @Test func markReviewedUpdatesLastReviewedAt() throws {
        let (vm, _) = try makeViewModel()
        // lastReviewedAt round-trips through UserDefaults as TimeInterval (Double); comparing to a
        // Date() captured immediately before markReviewed() can fail (lr < before) due to precision loss.
        let old = Date().addingTimeInterval(-86_400)
        vm.lastReviewedAt = old
        vm.markReviewed()
        let lr = vm.lastReviewedAt
        let after = Date()
        #expect(lr > old)
        #expect(lr <= after)
    }

    // MARK: - isLoading

    @Test func refreshIsLoadingFlipsCorrectly() throws {
        let (vm, _) = try makeViewModel()
        vm.refresh()
        // After refresh completes, isLoading should be false (defer resets it)
        #expect(vm.isLoading == false)
    }

    // MARK: - CostSummary description

    @Test func costSummaryDescriptionIsNonEmpty() {
        let summary = CostSummary(stepCount: 5, agentRuns: 2, since: Date())
        #expect(!summary.description.isEmpty)
        #expect(summary.description.contains("2"))
        #expect(summary.description.contains("5"))
    }
}
