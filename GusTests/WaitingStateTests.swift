import XCTest
import SwiftData
@testable import Gus

final class WaitingStateTests: XCTestCase {

    // MARK: - WaitingState Encoding / Decoding

    func testWaitingOnHumanRoundTrips() throws {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: "jimmy@example.com")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnHumanNilEmailRoundTrips() throws {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: nil)
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnExternalRoundTrips() throws {
        let state = WaitingState.waitingOnExternal(
            description: "Client API creds",
            emailAddress: "client@acme.com",
            emailThreadID: "thread-123"
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnExternalNilFieldsRoundTrips() throws {
        let state = WaitingState.waitingOnExternal(
            description: "Vendor shipment",
            emailAddress: nil,
            emailThreadID: nil
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnTaskRoundTrips() throws {
        let taskID = UUID()
        let state = WaitingState.waitingOnTask(taskID: taskID, taskTitle: "Deploy migration")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    func testWaitingOnScheduleRoundTrips() throws {
        let date = Date(timeIntervalSince1970: 1710000000)
        let state = WaitingState.waitingOnSchedule(date: date, reason: "Sprint starts")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WaitingState.self, from: data)
        XCTAssertEqual(state, decoded)
    }

    // MARK: - Display Description

    func testDisplayDescriptionHuman() {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: "jimmy@test.com")
        XCTAssertEqual(state.displayDescription, "Waiting on Jimmy (jimmy@test.com)")
    }

    func testDisplayDescriptionHumanNoEmail() {
        let state = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: nil)
        XCTAssertEqual(state.displayDescription, "Waiting on Jimmy")
    }

    func testDisplayDescriptionTask() {
        let state = WaitingState.waitingOnTask(taskID: UUID(), taskTitle: "Deploy DB")
        XCTAssertEqual(state.displayDescription, "Waiting on task: Deploy DB")
    }

    // MARK: - Email Matching Helpers

    func testEmailAddressExtraction() {
        let human = WaitingState.waitingOnHuman(name: "A", emailAddress: "a@b.com")
        XCTAssertEqual(human.emailAddress, "a@b.com")

        let external = WaitingState.waitingOnExternal(description: "X", emailAddress: "x@y.com", emailThreadID: nil)
        XCTAssertEqual(external.emailAddress, "x@y.com")

        let task = WaitingState.waitingOnTask(taskID: UUID(), taskTitle: "T")
        XCTAssertNil(task.emailAddress)

        let schedule = WaitingState.waitingOnSchedule(date: Date(), reason: "R")
        XCTAssertNil(schedule.emailAddress)
    }

    func testEmailThreadIDExtraction() {
        let external = WaitingState.waitingOnExternal(description: "X", emailAddress: nil, emailThreadID: "thread-abc")
        XCTAssertEqual(external.emailThreadID, "thread-abc")

        let human = WaitingState.waitingOnHuman(name: "A", emailAddress: nil)
        XCTAssertNil(human.emailThreadID)
    }

    // MARK: - ProjectTask Integration

    func testProjectTaskWaitingStateGetSet() throws {
        let container = try ModelContainer(for: ProjectTask.self, Project.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 600)
        context.insert(project)
        let task = ProjectTask(title: "Test Task", project: project)
        context.insert(task)

        XCTAssertNil(task.waitingState)
        XCTAssertFalse(task.isWaitingOn)

        task.waitingState = WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: "j@test.com")
        XCTAssertTrue(task.isWaitingOn)
        XCTAssertEqual(task.waitingState, WaitingState.waitingOnHuman(name: "Jimmy", emailAddress: "j@test.com"))

        task.waitingState = nil
        XCTAssertFalse(task.isWaitingOn)
        XCTAssertNil(task.waitingState)
    }

    func testIsWaitingOnBackwardsCompatible() throws {
        let container = try ModelContainer(for: ProjectTask.self, Project.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)

        let project = Project(name: "Test", colorHex: "#000", weeklyGoalMinutes: 600)
        context.insert(project)
        let task = ProjectTask(title: "Test Task", project: project)
        context.insert(task)

        task.waitingOnName = "John"
        XCTAssertTrue(task.isWaitingOn)

        task.waitingOnName = nil
        task.waitingState = WaitingState.waitingOnSchedule(date: Date(), reason: "Later")
        XCTAssertTrue(task.isWaitingOn)
    }

    // MARK: - AuditEventKind taskUnblocked

    func testTaskUnblockedAuditEventRoundTrips() throws {
        let kind = AuditEventKind.taskUnblocked(previousState: "Waiting on Jimmy", waitedSeconds: 3600.0)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)
        XCTAssertEqual(kind, decoded)
    }

    func testTaskUnblockedDiscriminator() {
        let kind = AuditEventKind.taskUnblocked(previousState: "test", waitedSeconds: 0)
        XCTAssertEqual(kind.discriminator, "taskUnblocked")
    }

    // MARK: - WaitingStateDetector

    func testDetectorParsesHumanTag() {
        let detector = WaitingStateDetector()
        let text = """
        I've completed the analysis but need client sign-off.
        [WAITING: type=human, name="Jimmy", reason="Need approval on wireframes"]
        Let me know when you hear back.
        """
        let result = detector.detect(in: text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, "human")
        XCTAssertEqual(result?.name, "Jimmy")
        XCTAssertEqual(result?.reason, "Need approval on wireframes")
    }

    func testDetectorParsesExternalTag() {
        let detector = WaitingStateDetector()
        let text = "[WAITING: type=external, name=\"Acme Corp\", reason=\"API credentials pending\"]"
        let result = detector.detect(in: text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, "external")
        XCTAssertEqual(result?.name, "Acme Corp")
    }

    func testDetectorParsesScheduleTag() {
        let detector = WaitingStateDetector()
        let text = "[WAITING: type=schedule, name=\"2026-04-01\", reason=\"Sprint 5 starts\"]"
        let result = detector.detect(in: text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, "schedule")
    }

    func testDetectorReturnsNilForNoTag() {
        let detector = WaitingStateDetector()
        XCTAssertNil(detector.detect(in: "Just a normal response with no waiting tag."))
    }

    func testDetectorReturnsNilForInvalidType() {
        let detector = WaitingStateDetector()
        let text = "[WAITING: type=task, name=\"Other\", reason=\"Depends on it\"]"
        XCTAssertNil(detector.detect(in: text))
    }

    func testDetectorReturnsNilForMalformedTag() {
        let detector = WaitingStateDetector()
        XCTAssertNil(detector.detect(in: "[WAITING: broken"))
        XCTAssertNil(detector.detect(in: "[WAITING type=human name=X reason=Y]"))
    }

    func testBuildWaitingStateFromDetection() {
        let detector = WaitingStateDetector()
        let detection = WaitingStateDetector.Detection(type: "human", name: "Jimmy", reason: "Review needed")
        let state = detector.buildWaitingState(from: detection)
        XCTAssertEqual(state, .waitingOnHuman(name: "Jimmy", emailAddress: nil))
    }

    func testBuildWaitingStateExternal() {
        let detector = WaitingStateDetector()
        let detection = WaitingStateDetector.Detection(type: "external", name: "Acme", reason: "API creds")
        let state = detector.buildWaitingState(from: detection)
        XCTAssertEqual(state, .waitingOnExternal(description: "API creds", emailAddress: nil, emailThreadID: nil))
    }
}
