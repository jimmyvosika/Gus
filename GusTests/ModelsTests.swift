import XCTest
import SwiftData
@testable import Gus

final class ModelsTests: XCTestCase {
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

    func testCreateProject() {
        let project = Project(
            name: "TestProject",
            colorHex: "#FF0000",
            weeklyGoalMinutes: 420
        )
        context.insert(project)
        try! context.save()

        let descriptor = FetchDescriptor<Project>()
        let projects = try! context.fetch(descriptor)
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(projects.first?.name, "TestProject")
        XCTAssertEqual(projects.first?.weeklyGoalMinutes, 420)
        XCTAssertTrue(projects.first?.isActive ?? false)
        XCTAssertTrue(projects.first?.allowOverGoal ?? false)
    }

    func testProjectDefaultBlockSizes() {
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        XCTAssertEqual(project.minBlockMinutes, 30)
        XCTAssertEqual(project.preferredBlockMinutes, 60)
        XCTAssertEqual(project.maxBlockMinutes, 120)
        XCTAssertEqual(project.priorityBoost, 1.0)
    }

    func testProjectRulesRelationship() {
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        let rules = ProjectRules(
            dayMask: Weekday.weekdays,
            bucketMask: TimeBucket.daytime.rawValue,
            project: project
        )
        context.insert(project)
        context.insert(rules)
        try! context.save()

        let descriptor = FetchDescriptor<Project>()
        let fetched = try! context.fetch(descriptor)
        XCTAssertNotNil(fetched.first?.rules)
        XCTAssertEqual(fetched.first?.rules?.dayMask, Weekday.weekdays)
    }

    func testCreateSession() {
        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        context.insert(project)

        let session = Session(
            project: project,
            startTimestamp: Date(),
            endTimestamp: Date().addingTimeInterval(3600),
            activeSeconds: 3400,
            pausedSeconds: 200
        )
        context.insert(session)
        try! context.save()

        XCTAssertEqual(project.sessions?.count, 1)
        XCTAssertEqual(session.activeSeconds, 3400)
        XCTAssertEqual(session.pausedSeconds, 200)
    }

    func testWeekAndOverride() {
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start)!
        let week = Week(startDate: start, endDate: end)
        context.insert(week)

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 60)
        context.insert(project)

        let override = WeeklyOverride(
            week: week,
            project: project,
            carryoverMinutes: 30
        )
        context.insert(override)
        try! context.save()

        XCTAssertEqual(week.overrides?.count, 1)
        XCTAssertEqual(override.carryoverMinutes, 30)
        XCTAssertNil(override.adjustedGoalMinutes)
    }

    // MARK: - AgentStep Tests

    func testAgentStepDefaults() {
        let step = AgentStep(taskID: UUID())
        XCTAssertEqual(step.stepNumber, 0)
        XCTAssertEqual(step.title, "")
        XCTAssertEqual(step.instruction, "")
        XCTAssertEqual(step.resourceWeight, "lightweight")
        XCTAssertEqual(step.estimatedMinutes, 5)
        XCTAssertEqual(step.statusRaw, "pending")
        XCTAssertEqual(step.providerRaw, "")
        XCTAssertEqual(step.executionType, "api")
        XCTAssertEqual(step.output, "")
        XCTAssertEqual(step.inputTokens, 0)
        XCTAssertEqual(step.outputTokens, 0)
        XCTAssertNil(step.startedAt)
        XCTAssertNil(step.completedAt)
    }

    func testAgentStepComputedProperties() {
        let step = AgentStep(taskID: UUID())
        XCTAssertEqual(step.status, .pending)
        XCTAssertEqual(step.weight, .lightweight)

        step.statusRaw = "running"
        XCTAssertEqual(step.status, .running)

        step.resourceWeight = "heavyweight"
        XCTAssertEqual(step.weight, .heavyweight)
    }

    func testAgentStepInitWithParameters() {
        let taskID = UUID()
        let step = AgentStep(
            taskID: taskID,
            stepNumber: 3,
            title: "Build scraper",
            instruction: "Write a Python scraper",
            resourceWeight: .moderate,
            estimatedMinutes: 15,
            executionType: "cli"
        )
        XCTAssertEqual(step.taskID, taskID)
        XCTAssertEqual(step.stepNumber, 3)
        XCTAssertEqual(step.title, "Build scraper")
        XCTAssertEqual(step.resourceWeight, "moderate")
        XCTAssertEqual(step.estimatedMinutes, 15)
        XCTAssertEqual(step.executionType, "cli")
    }

    // MARK: - TaskMessage Tests

    func testTaskMessageDefaults() {
        let msg = TaskMessage(taskID: UUID(), content: "Hello")
        XCTAssertEqual(msg.senderRaw, "ai")
        XCTAssertEqual(msg.content, "Hello")
        XCTAssertEqual(msg.messageTypeRaw, "text")
        XCTAssertFalse(msg.isRead)
        XCTAssertFalse(msg.awaitingReply)
        XCTAssertNil(msg.stepID)
        XCTAssertNil(msg.replyDeadline)
    }

    func testTaskMessageComputedProperties() {
        let msg = TaskMessage(taskID: UUID(), content: "Q?", sender: .ai, messageType: .question)
        XCTAssertEqual(msg.sender, .ai)
        XCTAssertEqual(msg.messageType, .question)
        XCTAssertEqual(msg.senderRaw, "ai")
        XCTAssertEqual(msg.messageTypeRaw, "question")
    }

    func testTaskMessageArtifactPaths() {
        let msg = TaskMessage(taskID: UUID(), content: "file")
        msg.artifactPaths = ["/tmp/out.md", "/tmp/data.csv"]
        XCTAssertEqual(msg.artifactPaths.count, 2)
        XCTAssertEqual(msg.artifactPaths[0], "/tmp/out.md")
    }
}
