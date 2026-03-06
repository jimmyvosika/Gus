import XCTest
import SwiftData
@testable import FlowShift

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
}
