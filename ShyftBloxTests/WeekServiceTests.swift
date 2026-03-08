import XCTest
import SwiftData
@testable import ShyftBlox

final class WeekServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
                 ProjectTask.self,
            configurations: config
        )
        context = ModelContext(container)
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    func testGetOrCreateWeekCreatesNew() {
        let service = WeekService(modelContext: context)
        let week = service.getOrCreateCurrentWeek()
        XCTAssertNotNil(week)
        XCTAssertFalse(week.isCleared)
    }

    func testGetOrCreateWeekReturnsSameWeek() {
        let service = WeekService(modelContext: context)
        let week1 = service.getOrCreateCurrentWeek()
        let week2 = service.getOrCreateCurrentWeek()
        XCTAssertEqual(week1.startDate, week2.startDate)
    }

    func testComputeShortfall() {
        let service = WeekService(modelContext: context)

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)

        let week = service.getOrCreateCurrentWeek()

        // Log 300 minutes of work (5 hours)
        let session = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(18000),
            activeSeconds: 18000 // 300 min
        )
        context.insert(session)
        try! context.save()

        let shortfall = service.computeShortfall(for: project, in: week)
        XCTAssertEqual(shortfall, 120) // 420 - 300 = 120 minutes
    }

    func testComputeMinutesLogged() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        let s1 = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(3600),
            activeSeconds: 3600
        )
        let s2 = Session(
            project: project,
            startTimestamp: week.startDate.addingTimeInterval(7200),
            endTimestamp: week.startDate.addingTimeInterval(10800),
            activeSeconds: 3600
        )
        context.insert(s1)
        context.insert(s2)
        try! context.save()

        let logged = service.minutesLogged(for: project, in: week)
        XCTAssertEqual(logged, 120) // 7200 seconds = 120 minutes
    }

    func testClearWeek() {
        let service = WeekService(modelContext: context)
        let week = service.getOrCreateCurrentWeek()

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)

        let override = WeeklyOverride(week: week, project: project, carryoverMinutes: 60)
        context.insert(override)
        try! context.save()

        service.clearWeek(week)

        XCTAssertTrue(week.isCleared)
        XCTAssertNotNil(week.clearedAt)
        XCTAssertEqual(override.carryoverMinutes, 0)
    }

    func testEffectiveGoalWithCarryover() {
        let service = WeekService(modelContext: context)
        let week = service.getOrCreateCurrentWeek()

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)

        let override = WeeklyOverride(week: week, project: project, carryoverMinutes: 60)
        context.insert(override)
        try! context.save()

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 480) // 420 + 60
    }

    func testRemainingMinutes() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Log 180 minutes
        let session = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(10800),
            activeSeconds: 10800
        )
        context.insert(session)
        try! context.save()

        let remaining = service.remainingMinutes(for: project, in: week)
        XCTAssertEqual(remaining, 240) // 420 - 180
    }

    // MARK: - Task Estimated Minutes Tests

    func testEffectiveGoalIncludesRecurringTaskEstimates() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Home", colorHex: "#000", weeklyGoalMinutes: 0)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add a recurring task with 1hr estimate
        let task = ProjectTask(title: "Clean house", project: project)
        task.isRecurring = true
        task.estimatedMinutes = 60
        context.insert(task)
        try! context.save()

        let taskMinutes = service.taskEstimatedMinutes(for: project, in: week)
        XCTAssertEqual(taskMinutes, 60)

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 60) // 0 base + 60 from recurring task
    }

    func testEffectiveGoalIncludesSnoozedTaskEstimates() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 0)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add a snoozed task that unsnoozed within this week
        let task = ProjectTask(title: "Snoozed task", project: project)
        task.estimatedMinutes = 45
        // Snooze until mid-week (between start and end)
        task.snoozedUntil = week.startDate.addingTimeInterval(3 * 86400) // 3 days into the week
        context.insert(task)
        try! context.save()

        let taskMinutes = service.taskEstimatedMinutes(for: project, in: week)
        XCTAssertEqual(taskMinutes, 45)

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 45) // 0 base + 45 from snoozed task
    }

    func testEffectiveGoalExcludesSnoozedTaskOutsideWeek() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 100)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add a snoozed task that unsnoozed AFTER this week
        let task = ProjectTask(title: "Future task", project: project)
        task.estimatedMinutes = 60
        task.snoozedUntil = week.endDate.addingTimeInterval(7 * 86400) // A week after this week ends
        context.insert(task)
        try! context.save()

        let taskMinutes = service.taskEstimatedMinutes(for: project, in: week)
        XCTAssertEqual(taskMinutes, 0) // Outside this week, should not contribute

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 100) // Only base goal, no task estimate
    }

    func testEffectiveGoalExcludesCompletedRecurringTasks() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 0)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add a completed recurring task
        let task = ProjectTask(title: "Done task", project: project, isCompleted: true)
        task.isRecurring = true
        task.estimatedMinutes = 60
        task.completedAt = Date()
        context.insert(task)
        try! context.save()

        let taskMinutes = service.taskEstimatedMinutes(for: project, in: week)
        XCTAssertEqual(taskMinutes, 0) // Completed tasks excluded

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 0) // No contribution from completed recurring task
    }

    func testEffectiveGoalCombinesBaseAndTaskEstimates() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Work", colorHex: "#000", weeklyGoalMinutes: 420)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add a recurring task with 30min estimate
        let task = ProjectTask(title: "Standup", project: project)
        task.isRecurring = true
        task.estimatedMinutes = 30
        context.insert(task)
        try! context.save()

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 450) // 420 base + 30 from recurring task
    }

    func testMultipleSnoozedTasksStackInSameWeek() {
        let service = WeekService(modelContext: context)
        let project = Project(name: "Chores", colorHex: "#000", weeklyGoalMinutes: 0)
        context.insert(project)
        let week = service.getOrCreateCurrentWeek()

        // Add 10 snoozed tasks, each with 60min estimate, all unsnoozed within this week
        for i in 0..<10 {
            let task = ProjectTask(title: "Task \(i)", project: project)
            task.estimatedMinutes = 60
            task.snoozedUntil = week.startDate.addingTimeInterval(Double(i) * 3600 + 86400) // Staggered within week
            context.insert(task)
        }
        try! context.save()

        let taskMinutes = service.taskEstimatedMinutes(for: project, in: week)
        XCTAssertEqual(taskMinutes, 600) // 10 × 60 = 600 minutes

        let goal = service.effectiveGoal(for: project, in: week)
        XCTAssertEqual(goal, 600) // 0 base + 600 from snoozed tasks
    }
}
