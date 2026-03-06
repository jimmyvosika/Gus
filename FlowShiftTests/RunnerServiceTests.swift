import XCTest
import SwiftData
@testable import FlowShift

final class RunnerServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var project: Project!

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
        project = Project(name: "Test", colorHex: "#FF0000", weeklyGoalMinutes: 420)
        context.insert(project)
        try! context.save()
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    func testInitialStateIsIdle() {
        let runner = RunnerService(modelContext: context)
        XCTAssertTrue(runner.state.isIdle)
    }

    func testStartBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)

        XCTAssertTrue(runner.state.isRunning)
        XCTAssertEqual(runner.state.currentProjectID, project.id)
        XCTAssertEqual(runner.state.remainingSeconds, 3600)
    }

    func testPauseBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.pause()

        XCTAssertTrue(runner.state.isPaused)
        XCTAssertEqual(runner.state.currentProjectID, project.id)
        XCTAssertGreaterThan(runner.state.remainingSeconds ?? 0, 3500)
    }

    func testResumeBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.pause()
        runner.resume()

        XCTAssertTrue(runner.state.isRunning)
    }

    func testExtendBlock() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        let initialRemaining = runner.state.remainingSeconds ?? 0
        runner.extend(minutes: 10)

        let newRemaining = runner.state.remainingSeconds ?? 0
        // Allow 1 second tolerance for timing
        XCTAssertTrue(abs(newRemaining - (initialRemaining + 600)) <= 1)
    }

    func testExtendWhilePaused() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.pause()
        let pausedRemaining = runner.state.remainingSeconds ?? 0
        runner.extend(minutes: 15)

        XCTAssertTrue(runner.state.isPaused)
        XCTAssertEqual(runner.state.remainingSeconds, pausedRemaining + 900)
    }

    func testFinishCreatesSession() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)

        Thread.sleep(forTimeInterval: 0.1)

        runner.finish()

        XCTAssertTrue(runner.state.isIdle)

        let descriptor = FetchDescriptor<Session>()
        let sessions = try! context.fetch(descriptor)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.project?.id, project.id)
        XCTAssertGreaterThanOrEqual(sessions.first?.activeSeconds ?? -1, 0)
    }

    func testCannotPauseWhenIdle() {
        let runner = RunnerService(modelContext: context)
        runner.pause()
        XCTAssertTrue(runner.state.isIdle)
    }

    func testCannotStartWhenRunning() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        let project2 = Project(name: "Other", colorHex: "#00F", weeklyGoalMinutes: 100)
        context.insert(project2)
        runner.start(project: project2, durationMinutes: 30)
        XCTAssertEqual(runner.state.currentProjectID, project.id)
    }

    func testFinishWithNote() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)
        runner.currentNote = "Deep focus session"
        Thread.sleep(forTimeInterval: 0.1)
        runner.finish()

        let descriptor = FetchDescriptor<Session>()
        let sessions = try! context.fetch(descriptor)
        XCTAssertEqual(sessions.first?.note, "Deep focus session")
    }

    func testSwitchProject() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)

        let project2 = Project(name: "Other", colorHex: "#00F", weeklyGoalMinutes: 100)
        context.insert(project2)
        try! context.save()

        Thread.sleep(forTimeInterval: 0.1)
        runner.switchTo(project: project2, durationMinutes: 30)

        XCTAssertTrue(runner.state.isRunning)
        XCTAssertEqual(runner.state.currentProjectID, project2.id)

        // Should have logged a session for the first project
        let descriptor = FetchDescriptor<Session>()
        let sessions = try! context.fetch(descriptor)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.project?.id, project.id)
    }

    func testCancelDoesNotCreateSession() {
        let runner = RunnerService(modelContext: context)
        runner.start(project: project, durationMinutes: 60)

        Thread.sleep(forTimeInterval: 0.1)

        runner.cancel()

        XCTAssertTrue(runner.state.isIdle)

        let descriptor = FetchDescriptor<Session>()
        let sessions = try! context.fetch(descriptor)
        XCTAssertEqual(sessions.count, 0)
    }

    func testCancelWhenIdleIsHarmless() {
        let runner = RunnerService(modelContext: context)
        runner.cancel()
        XCTAssertTrue(runner.state.isIdle)
    }
}
