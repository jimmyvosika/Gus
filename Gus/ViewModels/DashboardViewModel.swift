import Foundation
import SwiftData
import os

// MARK: - TriageItem

struct TriageItem: Identifiable {
    enum Kind: Int, Sendable {
        case question = 0
        case failedStep = 1
        case awaitingReview = 2
    }

    let id: UUID
    let kind: Kind
    let title: String
    let projectName: String
    let projectColorHex: String
    let subtitle: String
    let relatedTaskID: UUID
    let relatedStepID: UUID?
    let createdAt: Date

    /// Sort key: kind priority (questions first), then oldest first within same kind.
    var sortKey: (Int, Date) {
        (kind.rawValue, createdAt)
    }
}

extension TriageItem: Equatable {
    static func == (lhs: TriageItem, rhs: TriageItem) -> Bool { lhs.id == rhs.id }
}

// MARK: - DashboardViewModel

@Observable
final class DashboardViewModel {
    private let modelContext: ModelContext
    let calendarService: CalendarService?
    let agentScheduler: AgentScheduler?
    private let logger = Logger(subsystem: "com.gus", category: "DashboardViewModel")

    var triageItems: [TriageItem] = []
    var completedOvernight: [ProjectTask] = []
    var morningReviewCount: Int = 0
    var unblockedToday: [ProjectTask] = []
    @ObservationIgnored var batchCollapsed: Bool {
        get { UserDefaults.standard.bool(forKey: "dashboard.batchCollapsed") }
        set { UserDefaults.standard.set(newValue, forKey: "dashboard.batchCollapsed") }
    }

    init(modelContext: ModelContext, calendarService: CalendarService? = nil, agentScheduler: AgentScheduler? = nil) {
        self.modelContext = modelContext
        self.calendarService = calendarService
        self.agentScheduler = agentScheduler
    }

    // MARK: - Refresh

    func refresh() {
        loadTriageItems()
        loadCompletedOvernight()
        morningReviewCount = triageItems.count
        loadUnblockedToday()
    }

    // MARK: - Triage Queries

    private func loadTriageItems() {
        var items: [TriageItem] = []

        // 1. Agent questions awaiting reply
        let questionDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.awaitingReply == true && $0.senderRaw == "ai" }
        )
        if let messages = try? modelContext.fetch(questionDescriptor) {
            for msg in messages {
                let (projectName, projectColor) = projectInfo(for: msg.taskID)
                items.append(TriageItem(
                    id: msg.id,
                    kind: .question,
                    title: projectName,
                    projectName: projectName,
                    projectColorHex: projectColor,
                    subtitle: String(msg.content.prefix(120)),
                    relatedTaskID: msg.taskID,
                    relatedStepID: nil,
                    createdAt: msg.createdAt
                ))
            }
        }

        // 2. Failed steps on in-progress tasks
        let failedRaw = AgentStepStatus.failed.rawValue
        let failedDescriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.statusRaw == failedRaw }
        )
        if let steps = try? modelContext.fetch(failedDescriptor) {
            for step in steps {
                // Check parent task is still in progress
                guard isTaskInProgress(step.taskID) else { continue }
                let (projectName, projectColor) = projectInfo(for: step.taskID)
                items.append(TriageItem(
                    id: step.id,
                    kind: .failedStep,
                    title: step.title,
                    projectName: projectName,
                    projectColorHex: projectColor,
                    subtitle: String(step.errorMessage.prefix(120)),
                    relatedTaskID: step.taskID,
                    relatedStepID: step.id,
                    createdAt: step.completedAt ?? step.createdAt
                ))
            }
        }

        // 3. Tasks awaiting review
        let awaitingRaw = TaskProgress.awaitingReview.rawValue
        let reviewDescriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.progressRaw == awaitingRaw && $0.isAITask == true }
        )
        if let tasks = try? modelContext.fetch(reviewDescriptor) {
            for task in tasks {
                let projectName = task.project?.name ?? "Unknown"
                let projectColor = task.project?.colorHex ?? "#888888"
                items.append(TriageItem(
                    id: task.id,
                    kind: .awaitingReview,
                    title: task.title,
                    projectName: projectName,
                    projectColorHex: projectColor,
                    subtitle: "Completed -- awaiting your review",
                    relatedTaskID: task.id,
                    relatedStepID: nil,
                    createdAt: task.completedAt ?? task.createdAt
                ))
            }
        }

        triageItems = items.sorted { $0.sortKey < $1.sortKey }
    }

    private func loadUnblockedToday() {
        guard let scheduler = agentScheduler else {
            unblockedToday = []
            return
        }
        let startOfDay = Calendar.current.startOfDay(for: Date())
        unblockedToday = scheduler.recentlyUnblockedTasks(since: startOfDay)
    }

    private func loadCompletedOvernight() {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let doneRaw = TaskProgress.done.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate {
                $0.isAITask == true && $0.isCompleted == true &&
                $0.completedAt != nil && $0.progressRaw == doneRaw
            },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
        )
        let tasks = (try? modelContext.fetch(descriptor)) ?? []
        completedOvernight = tasks.filter { task in
            guard let completed = task.completedAt else { return false }
            return completed >= startOfToday
        }
    }

    // MARK: - Actions

    func markReviewed(task: ProjectTask) {
        task.progress = .done
        do { try modelContext.save() } catch { logger.error("Save failed: \(error)") }
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
        NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": task.id])
        refresh()
    }

    func markAllReviewed() {
        let awaitingRaw = TaskProgress.awaitingReview.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.progressRaw == awaitingRaw && $0.isAITask == true }
        )
        if let tasks = try? modelContext.fetch(descriptor) {
            for task in tasks {
                task.progress = .done
                NotificationCenter.default.post(name: .taskDidComplete, object: nil, userInfo: ["taskID": task.id])
            }
        }
        do { try modelContext.save() } catch { logger.error("Save failed: \(error)") }
        NotificationCenter.default.post(name: .taskDataDidChange, object: nil)
        refresh()
    }

    func retryStep(stepID: UUID) {
        let sid = stepID
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.id == sid })
        guard let step = try? modelContext.fetch(descriptor).first else { return }
        step.statusRaw = AgentStepStatus.pending.rawValue
        step.errorMessage = ""
        do { try modelContext.save() } catch { logger.error("Save failed: \(error)") }
        refresh()
    }

    func skipStep(stepID: UUID) {
        let sid = stepID
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.id == sid })
        guard let step = try? modelContext.fetch(descriptor).first else { return }
        step.statusRaw = AgentStepStatus.skipped.rawValue
        do { try modelContext.save() } catch { logger.error("Save failed: \(error)") }
        refresh()
    }

    // MARK: - Helpers

    private func projectInfo(for taskID: UUID) -> (name: String, colorHex: String) {
        let tid = taskID
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
        guard let task = try? modelContext.fetch(descriptor).first,
              let project = task.project else {
            return ("Unknown", "#888888")
        }
        return (project.name, project.colorHex)
    }

    private func isTaskInProgress(_ taskID: UUID) -> Bool {
        let tid = taskID
        let inProgressRaw = TaskProgress.inProgress.rawValue
        let investigatingRaw = TaskProgress.investigating.rawValue
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate {
            $0.id == tid && !$0.isCompleted &&
            ($0.progressRaw == inProgressRaw || $0.progressRaw == investigatingRaw)
        })
        return ((try? modelContext.fetch(descriptor))?.isEmpty == false)
    }
}
