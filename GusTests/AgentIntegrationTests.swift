import XCTest
import SwiftData
@testable import Gus

final class AgentIntegrationTests: XCTestCase {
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
                 TokenUsageRecord.self,
                 AgentStep.self,
                 TaskMessage.self,
                 SecretEntry.self,
            configurations: config
        )
        context = ModelContext(container)
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Test 1: TaskMessage creation

    func testTaskMessageCreatedForAITask() {
        let project = Project(name: "TestProject", colorHex: "#FF0000", weeklyGoalMinutes: 60)
        context.insert(project)

        let task = ProjectTask(title: "Build API", project: project)
        task.ownerRaw = TaskOwner.ai.rawValue
        context.insert(task)
        try! context.save()

        // Create a message as the pipeline would
        let msg = TaskMessage(taskID: task.id, content: "Investigating task: Build API", sender: .ai, messageType: .status)
        context.insert(msg)
        try! context.save()

        let tid = task.id
        let descriptor = FetchDescriptor<TaskMessage>(predicate: #Predicate { $0.taskID == tid })
        let messages = try! context.fetch(descriptor)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.content, "Investigating task: Build API")
    }

    // MARK: - Test 2: AgentStep creation during decomposition

    func testAgentStepCreationForTask() {
        let project = Project(name: "TestProject", colorHex: "#FF0000", weeklyGoalMinutes: 60)
        context.insert(project)

        let task = ProjectTask(title: "Research topic", project: project)
        task.ownerRaw = TaskOwner.ai.rawValue
        context.insert(task)
        try! context.save()

        // Create steps as decompose would
        let step1 = AgentStep(
            taskID: task.id, stepNumber: 1, title: "Gather sources",
            instruction: "Find relevant papers", resourceWeight: .lightweight,
            estimatedMinutes: 5, executionType: "api"
        )
        let step2 = AgentStep(
            taskID: task.id, stepNumber: 2, title: "Summarize findings",
            instruction: "Create summary", resourceWeight: .moderate,
            estimatedMinutes: 10, executionType: "api"
        )
        context.insert(step1)
        context.insert(step2)
        try! context.save()

        let tid = task.id
        let descriptor = FetchDescriptor<AgentStep>(
            predicate: #Predicate { $0.taskID == tid },
            sortBy: [SortDescriptor(\AgentStep.stepNumber)]
        )
        let steps = try! context.fetch(descriptor)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].title, "Gather sources")
        XCTAssertEqual(steps[1].title, "Summarize findings")
    }

    // MARK: - Test 3: Cost guard pauses when budget exceeded

    func testCostGuardPausesPipeline() {
        let guard_ = AgentPipeline.CostGuard(maxCentsPerTask: 100, maxDailyCents: 500)
        let taskID = UUID()

        // Record costs up to limit
        guard_.recordCost(taskID: taskID, cents: 50)
        XCTAssertFalse(guard_.isTaskOverBudget(taskID: taskID, maxCents: 100))

        guard_.recordCost(taskID: taskID, cents: 60) // Total: 110, over 100
        XCTAssertTrue(guard_.isTaskOverBudget(taskID: taskID, maxCents: 100))
    }

    // MARK: - Test 4: Circuit breaker trips after repeated failures

    func testCircuitBreakerTripsOnFailures() {
        let breaker = AgentPipeline.CircuitBreaker(maxFailures: 3, windowSize: 6, cooldownSeconds: 60)

        // Record enough failures to trip (> 50% of window)
        breaker.recordFailure()
        breaker.recordFailure()
        breaker.recordFailure()
        breaker.recordFailure() // 4 out of 4 — over 50%

        XCTAssertTrue(breaker.isTripped)
    }

    // MARK: - Test 5: Crash recovery marks running steps as pending

    func testCrashRecoveryResetsRunningSteps() {
        let project = Project(name: "TestProject", colorHex: "#FF0000", weeklyGoalMinutes: 60)
        context.insert(project)

        let task = ProjectTask(title: "Interrupted task", project: project)
        task.ownerRaw = TaskOwner.ai.rawValue
        task.progressRaw = TaskProgress.inProgress.rawValue
        context.insert(task)

        // Create a step that was "running" when app crashed
        let step = AgentStep(
            taskID: task.id, stepNumber: 1, title: "Was running",
            instruction: "Do something", resourceWeight: .lightweight,
            estimatedMinutes: 5, executionType: "api"
        )
        step.statusRaw = AgentStepStatus.running.rawValue
        step.startedAt = Date()
        context.insert(step)
        try! context.save()

        // Simulate recovery: fetch running steps and reset to pending
        let runningRaw = AgentStepStatus.running.rawValue
        let descriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.statusRaw == runningRaw })
        let runningSteps = try! context.fetch(descriptor)

        XCTAssertEqual(runningSteps.count, 1)

        for s in runningSteps {
            s.statusRaw = AgentStepStatus.pending.rawValue
            s.errorMessage = "Interrupted by app restart — will retry"
            s.startedAt = nil
            s.attemptCount = 0
        }
        try! context.save()

        // Verify step is now pending
        let pendingRaw = AgentStepStatus.pending.rawValue
        let pendingDescriptor = FetchDescriptor<AgentStep>(predicate: #Predicate { $0.statusRaw == pendingRaw })
        let pendingSteps = try! context.fetch(pendingDescriptor)
        XCTAssertEqual(pendingSteps.count, 1)
        XCTAssertEqual(pendingSteps.first?.errorMessage, "Interrupted by app restart — will retry")
    }

    // MARK: - Test 6: QuestionRouter escalation timing

    func testQuestionRouterEscalationTiming() {
        let router = QuestionRouter()
        router.notificationsEnabled = false

        // Ask a question
        let taskID = UUID()
        let messageID = UUID()
        router.ask(taskID: taskID, messageID: messageID, content: "What color?")

        // Immediately after asking, escalation should not happen for step 1 (10 min delay)
        // checkEscalations runs without crashing
        router.checkEscalations()

        // Resolve the question
        router.resolve(messageID: messageID)

        // Verify it works without crashing after resolution (basic smoke test)
        router.checkEscalations()
    }

    // MARK: - Test 7: Daily cost budget reset

    func testCostGuardDailyBudget() {
        let guard_ = AgentPipeline.CostGuard(maxCentsPerTask: 500, maxDailyCents: 100)

        guard_.recordCost(taskID: UUID(), cents: 50)
        guard_.recordCost(taskID: UUID(), cents: 60) // Total: 110, over 100

        XCTAssertTrue(guard_.isDailyOverBudget())
    }
}
