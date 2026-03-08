import XCTest
import SwiftData
@testable import ShyftBlox

final class PlannerServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var weekService: WeekService!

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
        weekService = WeekService(modelContext: context)
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    private func makeProject(
        name: String,
        goalMinutes: Int,
        dayMask: Int = Weekday.allDays,
        bucketMask: Int = TimeBucket.allMask,
        preferBucketMask: Int = 0
    ) -> Project {
        let project = Project(name: name, colorHex: "#000", weeklyGoalMinutes: goalMinutes)
        context.insert(project)
        let rules = ProjectRules(
            dayMask: dayMask,
            bucketMask: bucketMask,
            project: project,
            preferBucketMask: preferBucketMask
        )
        context.insert(rules)
        try! context.save()
        return project
    }

    func testScoreHigherForMoreUrgentProject() {
        let urgent = makeProject(name: "Urgent", goalMinutes: 420)
        let relaxed = makeProject(name: "Relaxed", goalMinutes: 60)

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let week = weekService.getOrCreateCurrentWeek()

        let urgentScore = planner.computeScore(for: urgent, in: week)
        let relaxedScore = planner.computeScore(for: relaxed, in: week)

        XCTAssertGreaterThan(urgentScore, relaxedScore)
    }

    func testCompletedProjectIneligible() {
        let project = makeProject(name: "Done", goalMinutes: 60)
        project.allowOverGoal = false

        let week = weekService.getOrCreateCurrentWeek()
        let session = Session(
            project: project,
            startTimestamp: week.startDate,
            endTimestamp: week.startDate.addingTimeInterval(3600),
            activeSeconds: 3600
        )
        context.insert(session)
        try! context.save()

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let suggestion = planner.computeSuggestion(for: project, in: week)
        XCTAssertNil(suggestion)
    }

    func testQueueGeneration() {
        let _ = makeProject(name: "A", goalMinutes: 420)
        let _ = makeProject(name: "B", goalMinutes: 300)
        let _ = makeProject(name: "C", goalMinutes: 180)

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let queue = planner.generateQueue(maxItems: 5)
        XCTAssertGreaterThan(queue.count, 0)
        XCTAssertLessThanOrEqual(queue.count, 5)
    }

    func testBlockDurationSelection() {
        let duration = PlannerService.selectBlockDuration(
            preferred: 60, min: 30, max: 120, remaining: 420
        )
        XCTAssertEqual(duration, 60)
    }

    func testBlockDurationWhenRemainingSmall() {
        let duration = PlannerService.selectBlockDuration(
            preferred: 60, min: 30, max: 120, remaining: 45
        )
        XCTAssertEqual(duration, 45)
    }

    func testBlockDurationWhenRemainingTiny() {
        let duration = PlannerService.selectBlockDuration(
            preferred: 60, min: 30, max: 120, remaining: 20
        )
        XCTAssertEqual(duration, 30) // remaining < min, use min
    }

    func testNextSuggestion() {
        let _ = makeProject(name: "TopPriority", goalMinutes: 600)

        let planner = PlannerService(modelContext: context, weekService: weekService)
        let next = planner.nextSuggestion()
        XCTAssertNotNil(next)
        XCTAssertEqual(next?.projectName, "TopPriority")
    }

    func testBlockDurationCatchUp() {
        // When behind with 2 days left, should suggest larger blocks
        let duration = PlannerService.selectBlockDuration(
            preferred: 60, min: 30, max: 120, remaining: 180, daysLeft: 2
        )
        XCTAssertEqual(duration, 120) // capped at max
    }

    func testBlockDurationCatchUpSmallRemaining() {
        // Catch-up but remaining is smaller than max
        let duration = PlannerService.selectBlockDuration(
            preferred: 60, min: 30, max: 120, remaining: 90, daysLeft: 1
        )
        XCTAssertEqual(duration, 90)
    }

    func testBlockDurationNoCatchUpWhenPlentyOfDays() {
        // With many days left, don't catch up even if remaining > preferred
        let duration = PlannerService.selectBlockDuration(
            preferred: 60, min: 30, max: 120, remaining: 180, daysLeft: 5
        )
        XCTAssertEqual(duration, 60) // normal preferred
    }

    func testRefreshUpdatesQueue() {
        let _ = makeProject(name: "A", goalMinutes: 420)
        let _ = makeProject(name: "B", goalMinutes: 300)

        let planner = PlannerService(modelContext: context, weekService: weekService)
        XCTAssertTrue(planner.currentQueue.isEmpty)

        planner.refresh()

        XCTAssertFalse(planner.currentQueue.isEmpty)
        XCTAssertNotNil(planner.nextBlock)
    }
}
