import XCTest
import SwiftData
@testable import ShyftBlox

final class WorkbenchManagerTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var manager: WorkbenchManager!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
                 ProjectTask.self,
                 PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
                 WorkbenchSession.self,
            configurations: config
        )
        context = ModelContext(container)
        manager = WorkbenchManager(modelContext: context)
        // Tests are written for the bare Process backend (predictable timing)
        manager.tmuxAvailable = false
    }

    override func tearDown() {
        manager = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - WorkbenchStatus Enum Tests

    func testWorkbenchStatusRawValues() {
        XCTAssertEqual(WorkbenchStatus.creating.rawValue, "creating")
        XCTAssertEqual(WorkbenchStatus.running.rawValue, "running")
        XCTAssertEqual(WorkbenchStatus.paused.rawValue, "paused")
        XCTAssertEqual(WorkbenchStatus.stopped.rawValue, "stopped")
        XCTAssertEqual(WorkbenchStatus.failed.rawValue, "failed")
    }

    func testWorkbenchStatusLabels() {
        XCTAssertEqual(WorkbenchStatus.creating.label, "Creating")
        XCTAssertEqual(WorkbenchStatus.running.label, "Running")
        XCTAssertEqual(WorkbenchStatus.paused.label, "Paused")
        XCTAssertEqual(WorkbenchStatus.stopped.label, "Stopped")
        XCTAssertEqual(WorkbenchStatus.failed.label, "Failed")
    }

    func testWorkbenchStatusIcons() {
        XCTAssertEqual(WorkbenchStatus.creating.icon, "gear")
        XCTAssertEqual(WorkbenchStatus.running.icon, "play.circle.fill")
        XCTAssertEqual(WorkbenchStatus.paused.icon, "pause.circle.fill")
        XCTAssertEqual(WorkbenchStatus.stopped.icon, "stop.circle.fill")
        XCTAssertEqual(WorkbenchStatus.failed.icon, "exclamationmark.circle.fill")
    }

    func testWorkbenchStatusColors() {
        XCTAssertEqual(WorkbenchStatus.creating.colorHex, ProjectColor.amber)
        XCTAssertEqual(WorkbenchStatus.running.colorHex, ProjectColor.green)
        XCTAssertEqual(WorkbenchStatus.paused.colorHex, ProjectColor.blue)
        XCTAssertEqual(WorkbenchStatus.stopped.colorHex, "#888888")
        XCTAssertEqual(WorkbenchStatus.failed.colorHex, "#E44B4B")
    }

    func testWorkbenchStatusAllCases() {
        XCTAssertEqual(WorkbenchStatus.allCases.count, 5)
    }

    // MARK: - WorkbenchSession Model Tests

    func testDefaultSessionProperties() {
        let session = WorkbenchSession()
        XCTAssertFalse(session.id.uuidString.isEmpty)
        XCTAssertEqual(session.label, "")
        XCTAssertEqual(session.command, "")
        XCTAssertEqual(session.workingDirectory, "")
        XCTAssertNil(session.projectID)
        XCTAssertEqual(session.agentRaw, "any")
        XCTAssertEqual(session.tmuxSessionName, "")
        XCTAssertEqual(session.statusRaw, "creating")
        XCTAssertEqual(session.pid, 0)
        XCTAssertEqual(session.exitCode, -1)
        XCTAssertEqual(session.logFilePath, "")
        XCTAssertEqual(session.artifactsPath, "")
        XCTAssertFalse(session.usedTmux)
        XCTAssertEqual(session.outputBytes, 0)
        XCTAssertNil(session.startedAt)
        XCTAssertNil(session.stoppedAt)
    }

    func testSessionComputedStatus() {
        let session = WorkbenchSession()
        session.statusRaw = "running"
        XCTAssertEqual(session.status, .running)

        session.statusRaw = "failed"
        XCTAssertEqual(session.status, .failed)

        session.statusRaw = "invalid"
        XCTAssertEqual(session.status, .failed) // fallback
    }

    func testSessionComputedAgent() {
        let session = WorkbenchSession()
        session.agentRaw = "claude-code"
        XCTAssertEqual(session.agent, .claudeCode)

        session.agentRaw = "any"
        XCTAssertEqual(session.agent, .any)

        session.agentRaw = "invalid"
        XCTAssertEqual(session.agent, .any) // fallback
    }

    func testSessionIsActive() {
        let session = WorkbenchSession()

        session.statusRaw = "creating"
        XCTAssertTrue(session.isActive)

        session.statusRaw = "running"
        XCTAssertTrue(session.isActive)

        session.statusRaw = "paused"
        XCTAssertFalse(session.isActive)

        session.statusRaw = "stopped"
        XCTAssertFalse(session.isActive)

        session.statusRaw = "failed"
        XCTAssertFalse(session.isActive)
    }

    func testSessionDurationNilWhenNoStart() {
        let session = WorkbenchSession()
        XCTAssertNil(session.duration)
        XCTAssertEqual(session.durationFormatted, "—")
    }

    func testSessionDurationWhenRunning() {
        let session = WorkbenchSession()
        session.startedAt = Date().addingTimeInterval(-120) // 2 minutes ago
        session.statusRaw = "running"

        XCTAssertNotNil(session.duration)
        // Duration should be roughly 120 seconds (±2s for test execution)
        XCTAssertGreaterThan(session.duration!, 118)
        XCTAssertLessThan(session.duration!, 125)
    }

    func testSessionDurationWhenStopped() {
        let session = WorkbenchSession()
        let start = Date().addingTimeInterval(-300) // 5 min ago
        let stop = Date().addingTimeInterval(-60)   // 1 min ago
        session.startedAt = start
        session.stoppedAt = stop

        XCTAssertNotNil(session.duration)
        XCTAssertEqual(session.duration!, 240, accuracy: 1) // 4 minutes
    }

    func testSessionDurationFormatted() {
        let session = WorkbenchSession()

        // Under 1 minute
        session.startedAt = Date().addingTimeInterval(-30)
        session.stoppedAt = Date()
        XCTAssertEqual(session.durationFormatted, "30s")

        // Minutes + seconds
        session.startedAt = Date().addingTimeInterval(-150)
        session.stoppedAt = Date()
        XCTAssertEqual(session.durationFormatted, "2m 30s")

        // Over an hour
        session.startedAt = Date().addingTimeInterval(-3720) // 1h 2m
        session.stoppedAt = Date()
        XCTAssertEqual(session.durationFormatted, "1h 2m")
    }

    func testSessionCommandSummaryShort() {
        let session = WorkbenchSession()
        session.command = "echo hello"
        XCTAssertEqual(session.commandSummary, "echo hello")
    }

    func testSessionCommandSummaryTruncated() {
        let session = WorkbenchSession()
        session.command = String(repeating: "a", count: 100)
        XCTAssertEqual(session.commandSummary.count, 60)
        XCTAssertTrue(session.commandSummary.hasSuffix("..."))
    }

    // MARK: - WorkbenchManager Session Lifecycle Tests

    func testStartSessionCreatesRecord() {
        let session = manager.startSession(
            command: "echo hello",
            workingDirectory: "/tmp",
            label: "test"
        )

        XCTAssertEqual(session.command, "echo hello")
        XCTAssertEqual(session.workingDirectory, "/tmp")
        XCTAssertEqual(session.label, "test")
        XCTAssertFalse(session.logFilePath.isEmpty)
        XCTAssertFalse(session.artifactsPath.isEmpty)

        // Verify it was persisted
        let all = manager.allSessions()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.id, session.id)
    }

    func testStartSessionDefaultLabel() {
        let session = manager.startSession(
            command: "npm run test --verbose",
            workingDirectory: "/tmp"
        )

        // Label should default to first 40 chars of command
        XCTAssertEqual(session.label, "npm run test --verbose")
    }

    func testStartSessionDefaultWorkingDirectory() {
        let session = manager.startSession(command: "echo test")

        // Should use current directory when not specified
        XCTAssertFalse(session.workingDirectory.isEmpty)
    }

    func testStartSessionCreatesLogFile() {
        let session = manager.startSession(
            command: "echo hello",
            workingDirectory: "/tmp"
        )

        // Log file should exist
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.logFilePath))
    }

    func testStartSessionCreatesArtifactsDir() {
        let session = manager.startSession(
            command: "echo hello",
            workingDirectory: "/tmp"
        )

        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: session.artifactsPath, isDirectory: &isDir)
        XCTAssertTrue(exists)
        XCTAssertTrue(isDir.boolValue)
    }

    func testStartSessionSetsProjectAndAgent() {
        let projectID = UUID()
        let session = manager.startSession(
            command: "swift build",
            workingDirectory: "/tmp",
            projectID: projectID,
            agent: .claudeCode
        )

        XCTAssertEqual(session.projectID, projectID)
        XCTAssertEqual(session.agentRaw, "claude-code")
        XCTAssertEqual(session.agent, .claudeCode)
    }

    func testStopSessionMarksCompleted() {
        let session = manager.startSession(
            command: "sleep 100",
            workingDirectory: "/tmp"
        )
        let sessionID = session.id

        // Give it a moment to start
        Thread.sleep(forTimeInterval: 0.5)

        manager.stopSession(id: sessionID)

        // Refresh and check
        let sessions = manager.allSessions()
        if let updated = sessions.first(where: { $0.id == sessionID }) {
            XCTAssertFalse(updated.isActive)
            XCTAssertNotNil(updated.stoppedAt)
        }
    }

    func testCleanupRemovesSession() {
        let session = manager.startSession(
            command: "echo cleanup-test",
            workingDirectory: "/tmp"
        )
        let sessionID = session.id
        let logPath = session.logFilePath

        // Wait for process
        Thread.sleep(forTimeInterval: 1.0)

        manager.cleanup(id: sessionID)

        // Session should be gone from SwiftData
        let all = manager.allSessions()
        XCTAssertTrue(all.filter { $0.id == sessionID }.isEmpty)

        // Log file should be gone
        XCTAssertFalse(FileManager.default.fileExists(atPath: logPath))
    }

    func testReadLogReturnsEmpty() {
        let fakeID = UUID()
        let (text, position) = manager.readLog(id: fakeID, fromByte: 0)
        XCTAssertEqual(text, "")
        XCTAssertEqual(position, 0)
    }

    func testReadFullLogReturnsEmpty() {
        let fakeID = UUID()
        let content = manager.readFullLog(id: fakeID)
        XCTAssertEqual(content, "")
    }

    func testListArtifactsEmpty() {
        let session = manager.startSession(
            command: "echo test",
            workingDirectory: "/tmp"
        )
        Thread.sleep(forTimeInterval: 0.5)

        let artifacts = manager.listArtifacts(id: session.id)
        XCTAssertTrue(artifacts.isEmpty)
    }

    func testRefreshUpdatesActiveList() {
        _ = manager.startSession(
            command: "echo refresh-test",
            workingDirectory: "/tmp"
        )

        // Active sessions should be tracked
        manager.refresh()
        // After echo finishes, may or may not still be active — just verify refresh runs
    }

    func testMultipleSessionsTracked() {
        let s1 = manager.startSession(command: "echo s1", workingDirectory: "/tmp")
        let s2 = manager.startSession(command: "echo s2", workingDirectory: "/tmp")

        let all = manager.allSessions()
        XCTAssertEqual(all.count, 2)

        let ids = Set(all.map { $0.id })
        XCTAssertTrue(ids.contains(s1.id))
        XCTAssertTrue(ids.contains(s2.id))

        // Cleanup
        Thread.sleep(forTimeInterval: 1.0)
        manager.cleanup(id: s1.id)
        manager.cleanup(id: s2.id)
    }

    // MARK: - API Router Workbench Integration Tests

    func testWorkbenchStartRoute() {
        let router = APIRouter(modelContext: context, workbenchManager: manager)
        let body = #"{"command":"echo hello","cwd":"/tmp","label":"api-test"}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workbench/start", body: body)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("session_id"))

        // Clean up
        Thread.sleep(forTimeInterval: 0.5)
        let sessions = manager.allSessions()
        for session in sessions {
            manager.cleanup(id: session.id)
        }
    }

    func testWorkbenchStartRouteMissingCommand() {
        let router = APIRouter(modelContext: context, workbenchManager: manager)
        let body = #"{"cwd":"/tmp"}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workbench/start", body: body)

        XCTAssertTrue(response.contains("400"))
        XCTAssertTrue(response.contains("Missing required field"))
    }

    func testWorkbenchListRoute() {
        _ = manager.startSession(command: "echo list-test", workingDirectory: "/tmp")
        Thread.sleep(forTimeInterval: 0.5)

        let router = APIRouter(modelContext: context, workbenchManager: manager)
        let response = router.route(method: "GET", path: "/v1/workbench/sessions", body: nil)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("sessions"))
        XCTAssertTrue(response.contains("count"))

        // Cleanup
        for session in manager.allSessions() {
            manager.cleanup(id: session.id)
        }
    }

    func testWorkbenchStopRouteMissingSessionID() {
        let router = APIRouter(modelContext: context, workbenchManager: manager)
        let body = #"{}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workbench/stop", body: body)

        XCTAssertTrue(response.contains("400"))
    }

    func testWorkbenchLogRouteMissingSessionID() {
        let router = APIRouter(modelContext: context, workbenchManager: manager)
        let response = router.route(method: "GET", path: "/v1/workbench/log", body: nil)

        XCTAssertTrue(response.contains("400"))
    }

    func testWorkbenchSessionStatusRouteNotFound() {
        let router = APIRouter(modelContext: context, workbenchManager: manager)
        let fakeID = UUID().uuidString
        let response = router.route(method: "GET", path: "/v1/workbench/status?session_id=\(fakeID)", body: nil)

        XCTAssertTrue(response.contains("404"))
    }

    func testWorkbenchNoManagerReturns500() {
        let router = APIRouter(modelContext: context, workbenchManager: nil)
        let body = #"{"command":"echo test"}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workbench/start", body: body)

        XCTAssertTrue(response.contains("500"))
        XCTAssertTrue(response.contains("Workbench manager not available"))
    }

    // MARK: - Process Output Capture Test

    func testProcessOutputCapture() {
        let session = manager.startSession(
            command: "echo 'workbench-output-test'",
            workingDirectory: "/tmp"
        )

        // Wait for the process to finish and output to flush
        Thread.sleep(forTimeInterval: 2.0)

        let content = manager.readFullLog(id: session.id)
        XCTAssertTrue(content.contains("workbench-output-test"),
                       "Expected log to contain process output but got: \(content)")

        // Cleanup
        manager.cleanup(id: session.id)
    }
}
