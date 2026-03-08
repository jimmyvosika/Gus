import XCTest
import SwiftData
@testable import ShyftBlox

final class TonightQueueTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var scheduler: OvernightScheduler!
    var workbenchManager: WorkbenchManager!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
                 ProjectTask.self,
                 PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
                 WorkbenchSession.self,
                 MeetingTranscript.self, WorkItem.self,
                 OvernightBatch.self,
                 TonightQueueEntry.self,
            configurations: config
        )
        context = ModelContext(container)
        workbenchManager = WorkbenchManager(modelContext: context)
        workbenchManager.tmuxAvailable = false
        scheduler = OvernightScheduler(modelContext: context, workbenchManager: workbenchManager)
    }

    override func tearDown() {
        scheduler = nil
        workbenchManager = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - TonightExecutionType Enum Tests

    func testTonightExecutionTypeRawValues() {
        XCTAssertEqual(TonightExecutionType.shell.rawValue, "shell")
        XCTAssertEqual(TonightExecutionType.agent.rawValue, "agent")
    }

    func testTonightExecutionTypeLabels() {
        XCTAssertEqual(TonightExecutionType.shell.label, "Shell Command")
        XCTAssertEqual(TonightExecutionType.agent.label, "Claude Code Agent")
    }

    func testTonightExecutionTypeIcons() {
        XCTAssertEqual(TonightExecutionType.shell.icon, "terminal")
        XCTAssertEqual(TonightExecutionType.agent.icon, "sparkle")
    }

    func testTonightExecutionTypeAllCases() {
        XCTAssertEqual(TonightExecutionType.allCases.count, 2)
    }

    // MARK: - TonightQueueStatus Enum Tests

    func testTonightQueueStatusRawValues() {
        XCTAssertEqual(TonightQueueStatus.queued.rawValue, "queued")
        XCTAssertEqual(TonightQueueStatus.running.rawValue, "running")
        XCTAssertEqual(TonightQueueStatus.completed.rawValue, "completed")
        XCTAssertEqual(TonightQueueStatus.failed.rawValue, "failed")
        XCTAssertEqual(TonightQueueStatus.skipped.rawValue, "skipped")
    }

    func testTonightQueueStatusAllCases() {
        XCTAssertEqual(TonightQueueStatus.allCases.count, 5)
    }

    // MARK: - TonightQueueEntry Model Tests

    func testDefaultEntryProperties() {
        let entry = TonightQueueEntry()
        XCTAssertFalse(entry.id.uuidString.isEmpty)
        XCTAssertNil(entry.workItemID)
        XCTAssertEqual(entry.label, "")
        XCTAssertEqual(entry.command, "")
        XCTAssertEqual(entry.executionTypeRaw, "shell")
        XCTAssertEqual(entry.agentTypeRaw, "claude-code")
        XCTAssertNil(entry.projectID)
        XCTAssertEqual(entry.sortOrder, 0)
        XCTAssertEqual(entry.statusRaw, "queued")
        XCTAssertEqual(entry.estimatedMinutes, 5)
        XCTAssertNil(entry.sessionID)
    }

    func testEntryComputedExecutionType() {
        let entry = TonightQueueEntry()
        XCTAssertEqual(entry.executionType, .shell)

        entry.executionType = .agent
        XCTAssertEqual(entry.executionTypeRaw, "agent")
        XCTAssertEqual(entry.executionType, .agent)
    }

    func testEntryComputedStatus() {
        let entry = TonightQueueEntry()
        XCTAssertEqual(entry.status, .queued)
        XCTAssertTrue(entry.isQueued)
        XCTAssertFalse(entry.isTerminal)

        entry.status = .completed
        XCTAssertEqual(entry.statusRaw, "completed")
        XCTAssertFalse(entry.isQueued)
        XCTAssertTrue(entry.isTerminal)

        entry.status = .failed
        XCTAssertTrue(entry.isTerminal)

        entry.status = .running
        XCTAssertFalse(entry.isQueued)
        XCTAssertFalse(entry.isTerminal)
    }

    func testEntryCustomCommandInit() {
        let entry = TonightQueueEntry(label: "Build project", command: "swift build", executionType: .shell, workingDirectory: "/tmp", projectID: UUID())
        XCTAssertEqual(entry.label, "Build project")
        XCTAssertEqual(entry.command, "swift build")
        XCTAssertEqual(entry.executionType, .shell)
        XCTAssertEqual(entry.workingDirectory, "/tmp")
        XCTAssertNotNil(entry.projectID)
    }

    func testEntryInvalidStatusFallback() {
        let entry = TonightQueueEntry()
        entry.statusRaw = "invalid"
        XCTAssertEqual(entry.status, .queued) // fallback
    }

    func testEntryInvalidExecutionTypeFallback() {
        let entry = TonightQueueEntry()
        entry.executionTypeRaw = "invalid"
        XCTAssertEqual(entry.executionType, .shell) // fallback
    }

    // MARK: - Queue Management Tests

    func testQueueCustomCommand() {
        scheduler.queueCustomCommand(label: "Test", command: "echo hello", workingDirectory: "/tmp")

        let queue = scheduler.fetchTonightQueue()
        XCTAssertEqual(queue.count, 1)
        XCTAssertEqual(queue.first?.label, "Test")
        XCTAssertEqual(queue.first?.command, "echo hello")
        XCTAssertEqual(queue.first?.executionType, .shell)
    }

    func testQueueCustomCommandWithAgentType() {
        scheduler.queueCustomCommand(label: "Agent task", command: "fix all bugs", executionType: .agent)

        let queue = scheduler.fetchTonightQueue()
        XCTAssertEqual(queue.count, 1)
        XCTAssertEqual(queue.first?.executionType, .agent)
    }

    func testQueueMultipleEntriesOrdering() {
        scheduler.queueCustomCommand(label: "First", command: "echo 1")
        scheduler.queueCustomCommand(label: "Second", command: "echo 2")
        scheduler.queueCustomCommand(label: "Third", command: "echo 3")

        let queue = scheduler.fetchTonightQueue()
        XCTAssertEqual(queue.count, 3)
        XCTAssertEqual(queue[0].label, "First")
        XCTAssertEqual(queue[1].label, "Second")
        XCTAssertEqual(queue[2].label, "Third")

        // Sort order should be ascending
        XCTAssertLessThan(queue[0].sortOrder, queue[1].sortOrder)
        XCTAssertLessThan(queue[1].sortOrder, queue[2].sortOrder)
    }

    func testRemoveFromQueue() {
        scheduler.queueCustomCommand(label: "Keep", command: "echo keep")
        scheduler.queueCustomCommand(label: "Remove", command: "echo remove")

        var queue = scheduler.fetchTonightQueue()
        XCTAssertEqual(queue.count, 2)

        let removeID = queue.first(where: { $0.label == "Remove" })!.id
        scheduler.removeFromQueue(id: removeID)

        queue = scheduler.fetchTonightQueue()
        XCTAssertEqual(queue.count, 1)
        XCTAssertEqual(queue.first?.label, "Keep")
    }

    func testClearTonightQueue() {
        scheduler.queueCustomCommand(label: "A", command: "echo a")
        scheduler.queueCustomCommand(label: "B", command: "echo b")

        XCTAssertEqual(scheduler.fetchTonightQueue().count, 2)

        scheduler.clearTonightQueue()

        XCTAssertEqual(scheduler.fetchTonightQueue().count, 0)
    }

    func testFetchPendingQueueEntries() {
        scheduler.queueCustomCommand(label: "Queued", command: "echo queued")
        scheduler.queueCustomCommand(label: "Also queued", command: "echo also")

        // Mark one as completed
        let entries = scheduler.fetchTonightQueue()
        entries.first?.status = .completed
        try? context.save()

        let pending = scheduler.fetchPendingQueueEntries()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.label, "Also queued")
    }

    func testTonightQueueEstimate() {
        scheduler.queueCustomCommand(label: "A", command: "echo a")
        scheduler.queueCustomCommand(label: "B", command: "echo b")

        // Default estimated minutes = 5 each
        XCTAssertEqual(scheduler.tonightQueueEstimate, 10)
    }

    func testTonightQueueCount() {
        XCTAssertEqual(scheduler.tonightQueueCount, 0)

        scheduler.queueCustomCommand(label: "A", command: "echo a")
        scheduler.queueCustomCommand(label: "B", command: "echo b")

        XCTAssertEqual(scheduler.tonightQueueCount, 2)
    }

    // MARK: - API Route Tests

    func testQueueAddRouteCustomCommand() {
        let router = APIRouter(modelContext: context, workbenchManager: workbenchManager)
        var routerWithScheduler = router
        routerWithScheduler.overnightScheduler = scheduler

        let body = #"{"label":"Test","command":"echo test","execution_type":"shell","cwd":"/tmp"}"#.data(using: .utf8)
        let response = routerWithScheduler.route(method: "POST", path: "/v1/batch/queue/add", body: body)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("queued"))

        // Verify entry was created
        XCTAssertEqual(scheduler.fetchTonightQueue().count, 1)
    }

    func testQueueAddRouteMissingCommand() {
        var router = APIRouter(modelContext: context, workbenchManager: workbenchManager)
        router.overnightScheduler = scheduler

        let body = #"{"label":"No command"}"#.data(using: .utf8)
        let response = router.route(method: "POST", path: "/v1/batch/queue/add", body: body)

        XCTAssertTrue(response.contains("400"))
    }

    func testQueueListRoute() {
        scheduler.queueCustomCommand(label: "A", command: "echo a")
        scheduler.queueCustomCommand(label: "B", command: "echo b")

        var router = APIRouter(modelContext: context, workbenchManager: workbenchManager)
        router.overnightScheduler = scheduler

        let response = router.route(method: "GET", path: "/v1/batch/queue", body: nil)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("entries"))
        XCTAssertTrue(response.contains("\"pending\":2"))
    }

    func testQueueClearRoute() {
        scheduler.queueCustomCommand(label: "A", command: "echo a")
        XCTAssertEqual(scheduler.fetchTonightQueue().count, 1)

        var router = APIRouter(modelContext: context, workbenchManager: workbenchManager)
        router.overnightScheduler = scheduler

        let response = router.route(method: "DELETE", path: "/v1/batch/queue/clear", body: nil)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("cleared"))
        XCTAssertEqual(scheduler.fetchTonightQueue().count, 0)
    }

    func testQueueNoSchedulerReturns500() {
        let router = APIRouter(modelContext: context, workbenchManager: workbenchManager)
        // No scheduler set
        let response = router.route(method: "GET", path: "/v1/batch/queue", body: nil)
        XCTAssertTrue(response.contains("500"))
    }

    // MARK: - ClaudeBinaryResolver Tests

    func testClaudeBinaryResolverResetCache() {
        // Just verify reset doesn't crash
        ClaudeBinaryResolver.resetCache()
        // Whether resolve returns something depends on local install
        _ = ClaudeBinaryResolver.isAvailable
    }
}
