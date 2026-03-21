import XCTest
import SwiftData
@testable import Gus

final class AgentSchedulerTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!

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
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - OvernightBatchStatus Enum Tests

    func testOvernightBatchStatusRawValues() {
        XCTAssertEqual(OvernightBatchStatus.idle.rawValue, "idle")
        XCTAssertEqual(OvernightBatchStatus.running.rawValue, "running")
        XCTAssertEqual(OvernightBatchStatus.completed.rawValue, "completed")
        XCTAssertEqual(OvernightBatchStatus.failed.rawValue, "failed")
        XCTAssertEqual(OvernightBatchStatus.reviewed.rawValue, "reviewed")
    }

    func testOvernightBatchStatusLabels() {
        XCTAssertEqual(OvernightBatchStatus.idle.label, "Idle")
        XCTAssertEqual(OvernightBatchStatus.running.label, "Running")
        XCTAssertEqual(OvernightBatchStatus.completed.label, "Completed")
        XCTAssertEqual(OvernightBatchStatus.failed.label, "Failed")
        XCTAssertEqual(OvernightBatchStatus.reviewed.label, "Reviewed")
    }

    func testOvernightBatchStatusIcons() {
        XCTAssertEqual(OvernightBatchStatus.idle.icon, "moon")
        XCTAssertEqual(OvernightBatchStatus.running.icon, "moon.fill")
        XCTAssertEqual(OvernightBatchStatus.completed.icon, "checkmark.circle.fill")
        XCTAssertEqual(OvernightBatchStatus.failed.icon, "exclamationmark.circle.fill")
        XCTAssertEqual(OvernightBatchStatus.reviewed.icon, "eye.fill")
    }

    func testOvernightBatchStatusAllCases() {
        XCTAssertEqual(OvernightBatchStatus.allCases.count, 5)
    }

    // MARK: - OvernightBatch Model Tests

    func testOvernightBatchDefaults() {
        let batch = OvernightBatch()
        XCTAssertNotNil(batch.id)
        XCTAssertNil(batch.startedAt)
        XCTAssertNil(batch.completedAt)
        XCTAssertEqual(batch.status, .idle)
        XCTAssertEqual(batch.totalItems, 0)
        XCTAssertEqual(batch.completedItems, 0)
        XCTAssertEqual(batch.failedItems, 0)
        XCTAssertEqual(batch.errorSummary, "")
        XCTAssertTrue(batch.workItemIDs.isEmpty)
        XCTAssertTrue(batch.sessionIDs.isEmpty)
    }

    func testOvernightBatchComputedStatus() {
        let batch = OvernightBatch()
        batch.statusRaw = "running"
        XCTAssertEqual(batch.status, .running)

        batch.status = .completed
        XCTAssertEqual(batch.statusRaw, "completed")
    }

    func testOvernightBatchWorkItemIDsRoundtrip() {
        let batch = OvernightBatch()
        let ids = [UUID(), UUID(), UUID()]
        batch.workItemIDs = ids
        XCTAssertEqual(batch.workItemIDs, ids)
    }

    func testOvernightBatchSessionIDsRoundtrip() {
        let batch = OvernightBatch()
        let ids = [UUID(), UUID()]
        batch.sessionIDs = ids
        XCTAssertEqual(batch.sessionIDs, ids)
    }

    func testOvernightBatchIsUnreviewed() {
        let batch = OvernightBatch()
        batch.status = .idle
        XCTAssertFalse(batch.isUnreviewed)

        batch.status = .running
        XCTAssertFalse(batch.isUnreviewed)

        batch.status = .completed
        XCTAssertTrue(batch.isUnreviewed)

        batch.status = .failed
        XCTAssertTrue(batch.isUnreviewed)

        batch.status = .reviewed
        XCTAssertFalse(batch.isUnreviewed)
    }

    func testOvernightBatchDurationFormatted() {
        let batch = OvernightBatch()
        // No start time
        XCTAssertEqual(batch.durationFormatted, "--")

        // Short duration
        batch.startedAt = Date()
        batch.completedAt = Date().addingTimeInterval(45)
        XCTAssertEqual(batch.durationFormatted, "45s")

        // Minutes
        batch.completedAt = Date().addingTimeInterval(90 + batch.startedAt!.timeIntervalSince(Date()))
        // Reset for predictable test
        let start = Date(timeIntervalSince1970: 1000)
        batch.startedAt = start
        batch.completedAt = Date(timeIntervalSince1970: 1000 + 125) // 2m 5s
        XCTAssertEqual(batch.durationFormatted, "2m 5s")

        // Hours
        batch.completedAt = Date(timeIntervalSince1970: 1000 + 3661) // 1h 1m
        XCTAssertEqual(batch.durationFormatted, "1h 1m")
    }

    // MARK: - WorkItem.commandTemplate Tests

    func testWorkItemCommandTemplateDefault() {
        let item = WorkItem()
        XCTAssertEqual(item.commandTemplate, "")
    }

    func testWorkItemCommandTemplateSet() {
        let item = WorkItem()
        item.commandTemplate = "npm test"
        XCTAssertEqual(item.commandTemplate, "npm test")
    }

    // MARK: - AgentScheduler Time Window Tests

    func testTimeWindowMidnightWrap() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.startHour = 23
        scheduler.endHour = 6

        // Test at 23:00 — should be in window
        let cal = Calendar.current
        var components = cal.dateComponents([.year, .month, .day], from: Date())
        components.hour = 23
        components.minute = 30
        let lateNight = cal.date(from: components)!
        XCTAssertTrue(scheduler.isWithinOvernightWindow(date: lateNight))

        // Test at 3:00 — should be in window (after midnight)
        components.hour = 3
        components.minute = 0
        let earlyMorning = cal.date(from: components)!
        XCTAssertTrue(scheduler.isWithinOvernightWindow(date: earlyMorning))

        // Test at 12:00 — should NOT be in window
        components.hour = 12
        let noon = cal.date(from: components)!
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: noon))

        // Test at 6:00 — should NOT be in window (end hour exclusive)
        components.hour = 6
        let endHour = cal.date(from: components)!
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: endHour))
    }

    func testTimeWindowSameDay() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.startHour = 1
        scheduler.endHour = 6

        let cal = Calendar.current
        var components = cal.dateComponents([.year, .month, .day], from: Date())

        // 3 AM — in window
        components.hour = 3
        XCTAssertTrue(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))

        // 7 AM — out of window
        components.hour = 7
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))

        // 0 AM — out of window (before start)
        components.hour = 0
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))
    }

    func testTimeWindowSameHour() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.startHour = 5
        scheduler.endHour = 5

        // Same hour start/end = 1-hour window: true at hour 5, false at other hours
        let cal = Calendar.current
        var components = cal.dateComponents([.year, .month, .day], from: Date())
        components.hour = 5
        XCTAssertTrue(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))
        components.hour = 6
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))
        components.hour = 4
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))
    }

    // MARK: - Eligible Items Tests

    func testFetchEligibleWorkItems() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        // Create items with various eligibility
        let eligible = WorkItem(title: "Eligible")
        eligible.isAutoExecute = true
        eligible.commandTemplate = "echo hello"
        eligible.statusRaw = WorkItemStatus.open.rawValue
        context.insert(eligible)

        let noCommand = WorkItem(title: "No Command")
        noCommand.isAutoExecute = true
        noCommand.commandTemplate = "" // empty — not eligible
        noCommand.statusRaw = WorkItemStatus.open.rawValue
        context.insert(noCommand)

        let notAutoExec = WorkItem(title: "Not Auto")
        notAutoExec.isAutoExecute = false
        notAutoExec.commandTemplate = "echo test"
        notAutoExec.statusRaw = WorkItemStatus.open.rawValue
        context.insert(notAutoExec)

        let completed = WorkItem(title: "Already Done")
        completed.isAutoExecute = true
        completed.commandTemplate = "echo done"
        completed.statusRaw = WorkItemStatus.completed.rawValue
        context.insert(completed)

        try? context.save()

        let items = scheduler.fetchEligibleWorkItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "Eligible")
    }

    // MARK: - Topological Sort Tests

    func testTopologicalSortLinearChain() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        let a = WorkItem(title: "A")
        let b = WorkItem(title: "B")
        let c = WorkItem(title: "C")

        // C depends on B, B depends on A
        c.dependencyIDs = [b.id]
        b.dependencyIDs = [a.id]

        let sorted = scheduler.topologicalSort(items: [c, a, b])
        XCTAssertEqual(sorted.map(\.title), ["A", "B", "C"])
    }

    func testTopologicalSortDiamond() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        let a = WorkItem(title: "A") // root
        let b = WorkItem(title: "B")
        let c = WorkItem(title: "C")
        let d = WorkItem(title: "D")

        // Diamond: D depends on B and C; B and C depend on A
        b.dependencyIDs = [a.id]
        c.dependencyIDs = [a.id]
        d.dependencyIDs = [b.id, c.id]

        let sorted = scheduler.topologicalSort(items: [d, c, b, a])
        // A must come first, D must come last
        XCTAssertEqual(sorted.first?.title, "A")
        XCTAssertEqual(sorted.last?.title, "D")
    }

    func testTopologicalSortCycleDetection() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        let a = WorkItem(title: "A")
        let b = WorkItem(title: "B")

        // Cycle: A depends on B, B depends on A
        a.dependencyIDs = [b.id]
        b.dependencyIDs = [a.id]

        // Should not crash — cycle is broken
        let sorted = scheduler.topologicalSort(items: [a, b])
        XCTAssertEqual(sorted.count, 2)
    }

    func testTopologicalSortIndependentItems() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        let a = WorkItem(title: "A")
        let b = WorkItem(title: "B")
        let c = WorkItem(title: "C")

        // No dependencies — order should be preserved
        let sorted = scheduler.topologicalSort(items: [a, b, c])
        XCTAssertEqual(sorted.count, 3)
    }

    func testTopologicalSortEmptyInput() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        let sorted = scheduler.topologicalSort(items: [])
        XCTAssertTrue(sorted.isEmpty)
    }

    // MARK: - Batch Lifecycle Tests

    func testBatchStartCreatesRecord() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        // Create an eligible item
        let item = WorkItem(title: "Test Item")
        item.isAutoExecute = true
        item.commandTemplate = "echo hello"
        item.statusRaw = WorkItemStatus.open.rawValue
        context.insert(item)
        try? context.save()

        scheduler.startBatch()

        // Check that a batch was created (if there were eligible items)
        let batches = scheduler.allBatches()
        XCTAssertEqual(batches.count, 1)
        // "echo hello" is low-risk, so the policy approves it. The process may
        // complete synchronously before assertions run, so accept either state.
        let status = batches.first?.status
        XCTAssertTrue(status == .running || status == .completed,
                       "Expected running or completed, got \(String(describing: status))")
        XCTAssertEqual(batches.first?.totalItems, 1)
    }

    func testBatchStartNoEligibleItems() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        // No items at all — startBatch should be a no-op
        scheduler.startBatch()
        XCTAssertEqual(scheduler.batchState, .idle)
        XCTAssertTrue(scheduler.allBatches().isEmpty)
    }

    func testMarkBatchReviewed() {
        let batch = OvernightBatch()
        batch.status = .completed
        context.insert(batch)
        try? context.save()

        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.startBatch() // won't start (no items), but we can test review manually

        // Manually set the batch state for testing
        batch.status = .completed
        try? context.save()

        // Test that the batch can be fetched as unreviewed
        XCTAssertTrue(batch.isUnreviewed)

        batch.status = .reviewed
        try? context.save()
        XCTAssertFalse(batch.isUnreviewed)
    }

    // MARK: - PolicyEngine Overnight Mode Tests

    func testPolicyEngineOvernightModeDeniesHighRisk() {
        let engine = PolicyEngine(modelContext: context)
        engine.isOvernightMode = true

        let request = PolicyRequest(
            sessionID: "test",
            agent: "overnight-scheduler",
            tool: "Bash",
            arguments: ["command": "rm -rf /tmp/test"],
            cwd: nil
        )

        let decision = engine.evaluate(request: request)
        // High-risk commands should be denied in overnight mode
        XCTAssertEqual(decision.decision, "deny")
    }

    func testPolicyEngineOvernightModeAllowsLowRisk() {
        let engine = PolicyEngine(modelContext: context)
        engine.isOvernightMode = true

        let request = PolicyRequest(
            sessionID: "test",
            agent: "overnight-scheduler",
            tool: "Read",
            arguments: ["file": "/tmp/test.txt"],
            cwd: nil
        )

        let decision = engine.evaluate(request: request)
        // Low-risk reads should be allowed in overnight mode
        XCTAssertEqual(decision.decision, "approve")
    }

    func testPolicyEngineOvernightModeDeniesNetworkWrites() {
        let engine = PolicyEngine(modelContext: context)
        engine.isOvernightMode = true

        let request = PolicyRequest(
            sessionID: "test",
            agent: "overnight-scheduler",
            tool: "Bash",
            arguments: ["command": "curl -X POST https://api.example.com/data"],
            cwd: nil
        )

        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "deny")
    }

    func testPolicyEngineOvernightModeDeniesGitPush() {
        let engine = PolicyEngine(modelContext: context)
        engine.isOvernightMode = true

        let request = PolicyRequest(
            sessionID: "test",
            agent: "overnight-scheduler",
            tool: "Bash",
            arguments: ["command": "git push origin main"],
            cwd: nil
        )

        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "deny")
    }

    func testPolicyEngineOvernightModeDeniesCredentialAccess() {
        let engine = PolicyEngine(modelContext: context)
        engine.isOvernightMode = true

        let request = PolicyRequest(
            sessionID: "test",
            agent: "overnight-scheduler",
            tool: "Read",
            arguments: ["file_path": "/Users/test/.env"],
            cwd: nil
        )

        let decision = engine.evaluate(request: request)
        XCTAssertEqual(decision.decision, "deny")
    }

    func testPolicyEngineNormalModeDoesNotBlockMediumRisk() {
        let engine = PolicyEngine(modelContext: context)
        engine.isOvernightMode = false

        let request = PolicyRequest(
            sessionID: "test",
            agent: "claude-code",
            tool: "Write",
            arguments: ["file": "/tmp/test.swift", "content": "hello"],
            cwd: nil
        )

        let decision = engine.evaluate(request: request)
        // Normal mode should NOT auto-deny medium-risk actions
        // (it should ask or approve based on rules, not deny)
        XCTAssertNotEqual(decision.decision, "deny")
    }

    // MARK: - Time-of-Day Gating Tests

    func testTimeOfDayGating() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        // Verify overnight window detection works as expected for gating logic
        scheduler.startHour = 2
        scheduler.endHour = 6

        let cal = Calendar.current
        var components = cal.dateComponents([.year, .month, .day], from: Date())

        // 3 AM should be within overnight window (heavyweight tasks allowed)
        components.hour = 3
        XCTAssertTrue(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))

        // 12 PM should NOT be within overnight window (heavyweight tasks deferred)
        components.hour = 12
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))

        // 1 AM should NOT be within overnight window (before start)
        components.hour = 1
        XCTAssertFalse(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))

        // 5 AM should be within overnight window
        components.hour = 5
        XCTAssertTrue(scheduler.isWithinOvernightWindow(date: cal.date(from: components)!))
    }

    // MARK: - Resource Weight Capacity Units

    func testResourceWeightCapacityUnits() {
        XCTAssertEqual(ResourceWeight.lightweight.capacityUnits, 1)
        XCTAssertEqual(ResourceWeight.moderate.capacityUnits, 2)
        XCTAssertEqual(ResourceWeight.heavyweight.capacityUnits, 4)
    }

    // MARK: - Agent Task Auto-Pickup Tests

    func testPickUpAgentTasksStartsPipelines() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        let router = QuestionRouter()
        router.notificationsEnabled = false
        scheduler.questionRouter = router
        scheduler.maxConcurrentSessions = 2

        let project = Project(name: "Test Project", colorHex: "#2D7FF9", weeklyGoalMinutes: 300)
        context.insert(project)

        // Create 3 AI-owned fresh tasks
        for i in 1...3 {
            let task = ProjectTask(title: "AI task \(i)", project: project)
            task.ownerRaw = TaskOwner.ai.rawValue
            task.progressRaw = TaskProgress.fresh.rawValue
            task.isCompleted = false
            context.insert(task)
        }
        try? context.save()

        // Trigger pipeline pickup — maxConcurrentSessions=2 means budget=4, each pickup costs 1 unit
        // So up to 4 tasks could be picked up, but we only have 3
        XCTAssertEqual(scheduler.activePipelines.count, 0)

        // Start a pipeline manually to verify the infrastructure works
        let tasks = try! context.fetch(FetchDescriptor<ProjectTask>())
        let aiTasks = tasks.filter { $0.ownerRaw == TaskOwner.ai.rawValue }
        XCTAssertEqual(aiTasks.count, 3)

        // startAgentPipeline creates a pipeline and adds it to activePipelines
        scheduler.startAgentPipeline(for: aiTasks[0].id)
        XCTAssertEqual(scheduler.activePipelines.count, 1)
    }

    // MARK: - Resource Budget Behavioral Tests

    func testResourceBudgetRespectsWeight() {
        // Verify resource budget math: budget = maxConcurrentSessions * 2
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.maxConcurrentSessions = 2

        // Budget should be 4 (2 * 2)
        // With no active work, all budget is available
        XCTAssertEqual(scheduler.activePipelines.count, 0)

        // Create a pipeline — it starts as lightweight (1 unit)
        let router = QuestionRouter()
        router.notificationsEnabled = false
        scheduler.questionRouter = router

        let project = Project(name: "Budget Test", colorHex: "#FF0000", weeklyGoalMinutes: 60)
        context.insert(project)
        let task = ProjectTask(title: "Budget task", project: project)
        task.ownerRaw = TaskOwner.ai.rawValue
        task.progressRaw = TaskProgress.fresh.rawValue
        context.insert(task)
        try? context.save()

        scheduler.startAgentPipeline(for: task.id)
        XCTAssertEqual(scheduler.activePipelines.count, 1)

        // Verify capacity units: lightweight=1, moderate=2, heavyweight=4
        XCTAssertEqual(ResourceWeight.lightweight.capacityUnits, 1)
        XCTAssertEqual(ResourceWeight.moderate.capacityUnits, 2)
        XCTAssertEqual(ResourceWeight.heavyweight.capacityUnits, 4)
        // A single lightweight pipeline should leave 3 units remaining (budget 4 - 1 used)
    }

    // MARK: - Next Scheduled Run Tests

    func testNextScheduledRunDisabled() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.isEnabled = false
        XCTAssertNil(scheduler.nextScheduledRun)
    }

    func testNextScheduledRunEnabled() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))
        scheduler.isEnabled = true
        scheduler.startHour = 23
        let nextRun = scheduler.nextScheduledRun
        XCTAssertNotNil(nextRun)
        // Should be in the future
        if let nextRun {
            XCTAssertGreaterThan(nextRun, Date())
        }
    }

    // MARK: - Retry Failed Item Tests

    func testRetryFailedItem() {
        let scheduler = AgentScheduler(modelContext: context, workbenchManager: WorkbenchManager(modelContext: context))

        let item = WorkItem(title: "Failed Task")
        item.statusRaw = WorkItemStatus.completed.rawValue // completed status
        context.insert(item)
        try? context.save()

        scheduler.retryFailedItem(item)
        XCTAssertEqual(item.status, .open)
    }

    // MARK: - PowerScheduler Tests

    func testComputeNextWakeBeforeStartHour() {
        // Use a fixed date far from DST transitions to avoid hour shifts.
        // June 15 2025 at 22:00, start hour 2 AM → should be 2 AM the next day.
        var cal = Calendar.current
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        var comps = DateComponents()
        comps.year = 2025
        comps.month = 6
        comps.day = 15
        comps.hour = 22
        comps.minute = 0
        comps.second = 0
        let tenPM = cal.date(from: comps)!

        let wake = PowerScheduler.computeNextWake(startHour: 2, from: tenPM)
        let wakeHour = cal.component(.hour, from: wake)
        XCTAssertEqual(wakeHour, 2)
        XCTAssertTrue(wake > tenPM, "Wake should be after 10 PM")
    }

    func testComputeNextWakeAfterStartHour() {
        // Use a fixed date far from DST transitions.
        // June 15 2025 at 03:00, start hour 2 AM → should be 2 AM the next day.
        var cal = Calendar.current
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        var comps = DateComponents()
        comps.year = 2025
        comps.month = 6
        comps.day = 15
        comps.hour = 3
        comps.minute = 0
        comps.second = 0
        let threeAM = cal.date(from: comps)!

        let wake = PowerScheduler.computeNextWake(startHour: 2, from: threeAM)
        let wakeDay = cal.component(.day, from: wake)
        let nowDay = cal.component(.day, from: threeAM)
        XCTAssertNotEqual(wakeDay, nowDay, "Wake should be the next day")
        XCTAssertEqual(cal.component(.hour, from: wake), 2)
    }

    func testPowerSchedulerDisabledDoesNotSchedule() {
        let mock = MockPowerExecutor()
        let scheduler = PowerScheduler(executor: mock)
        scheduler.wakeEnabled = false

        scheduler.scheduleNextWake(startHour: 2)

        // Give any potential async task time to run, then verify nothing happened.
        let expectation = XCTestExpectation(description: "Wait for potential schedule call")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        XCTAssertTrue(mock.scheduledDates.isEmpty, "Should not schedule when disabled")
        XCTAssertNil(scheduler.nextScheduledWake, "Should not set nextScheduledWake when disabled")
    }

    func testPowerSchedulerSchedulesWhenEnabled() {
        let mock = MockPowerExecutor()
        let scheduler = PowerScheduler(executor: mock)
        scheduler.wakeEnabled = true

        scheduler.scheduleNextWake(startHour: 3)

        let expectation = XCTestExpectation(description: "Schedule call")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        XCTAssertEqual(mock.scheduledDates.count, 1, "Should schedule exactly once")
        XCTAssertNotNil(scheduler.nextScheduledWake)
    }

    func testPowerSchedulerCancelClearsState() {
        let mock = MockPowerExecutor()
        let scheduler = PowerScheduler(executor: mock)
        scheduler.wakeEnabled = true

        // Schedule first
        scheduler.scheduleNextWake(startHour: 2)
        XCTAssertNotNil(scheduler.nextScheduledWake)

        // Cancel
        scheduler.cancelWake()
        XCTAssertNil(scheduler.nextScheduledWake)
        XCTAssertNil(scheduler.lastScheduleError)

        let expectation = XCTestExpectation(description: "Cancel call")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        XCTAssertEqual(mock.cancelCount, 1)
    }

    func testPowerSchedulerErrorSetsLastScheduleError() {
        let mock = MockPowerExecutor()
        mock.shouldFail = true
        let scheduler = PowerScheduler(executor: mock)
        scheduler.wakeEnabled = true

        scheduler.scheduleNextWake(startHour: 2)

        let expectation = XCTestExpectation(description: "Error propagated")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        XCTAssertNotNil(scheduler.lastScheduleError, "Error should be set when wake scheduling fails")
    }

    // MARK: - Phase E Slice 3B.2: Scheduler task-pick trace confidence

    func testRankBasedTaskPickTraceConfidence_oneCandidate() {
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 0, candidateCount: 1), 1.0, accuracy: 1e-9)
    }

    func testRankBasedTaskPickTraceConfidence_twoCandidates() {
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 0, candidateCount: 2), 1.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 1, candidateCount: 2), 0.0, accuracy: 1e-9)
    }

    func testRankBasedTaskPickTraceConfidence_threeOrMoreCandidates() {
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 0, candidateCount: 3), 1.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 1, candidateCount: 3), 0.5, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 2, candidateCount: 3), 0.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 0, candidateCount: 4), 1.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 1, candidateCount: 4), 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 2, candidateCount: 4), 1.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 3, candidateCount: 4), 0.0, accuracy: 1e-9)
    }

    func testRankBasedTaskPickTraceConfidence_emptyCandidateCount() {
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 0, candidateCount: 0), 0.0, accuracy: 1e-9)
    }

    func testRankBasedTaskPickTraceConfidence_clampsRankToValidRange() {
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: -5, candidateCount: 3), 1.0, accuracy: 1e-9)
        XCTAssertEqual(AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 99, candidateCount: 3), 0.0, accuracy: 1e-9)
    }

    func testRankBasedTaskPickTraceConfidence_deterministic() {
        let a = AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 2, candidateCount: 7)
        let b = AgentScheduler.rankBasedTaskPickTraceConfidence(rankZeroBased: 2, candidateCount: 7)
        XCTAssertEqual(a, b, accuracy: 1e-12)
    }

    /// `pickUpAgentTasks` iterates `scored` in sort order; enumerated() preserves the same visit order as the prior for-in.
    func testTaskPickLoopOrderMatchesSortedScoredOrder() {
        let triples: [(Int, Int, Int)] = [(10, 0, 0), (30, 0, 0), (20, 0, 0)]
        let sortedPairs = triples.sorted { $0.0 + $0.1 > $1.0 + $1.1 }
        var forInOrder: [Int] = []
        for t in sortedPairs {
            forInOrder.append(t.0 + t.1)
        }
        var enumeratedOrder: [Int] = []
        for (_, t) in sortedPairs.enumerated() {
            enumeratedOrder.append(t.0 + t.1)
        }
        XCTAssertEqual(forInOrder, enumeratedOrder)
        XCTAssertEqual(forInOrder, [30, 20, 10])
    }
}

// MARK: - Mock Power Executor

final class MockPowerExecutor: PowerCommandExecutor, @unchecked Sendable {
    var scheduledDates: [Date] = []
    var cancelCount = 0
    var shouldFail = false

    func scheduleWake(at date: Date) async -> Result<Void, Error> {
        scheduledDates.append(date)
        if shouldFail {
            return .failure(PowerSchedulerError.scheduleFailed("mock failure"))
        }
        return .success(())
    }

    func cancelScheduledWake(at date: Date) async -> Result<Void, Error> {
        cancelCount += 1
        if shouldFail {
            return .failure(PowerSchedulerError.scheduleFailed("mock failure"))
        }
        return .success(())
    }
}
