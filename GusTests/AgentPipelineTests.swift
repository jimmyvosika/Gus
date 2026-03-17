import XCTest
import SwiftData
@testable import Gus

final class AgentPipelineTests: XCTestCase {
    func testPipelineStateTransitions() {
        XCTAssertEqual(AgentPipeline.Phase.intelligence.rawValue, "intelligence")
        XCTAssertEqual(AgentPipeline.Phase.plan.rawValue, "plan")
        XCTAssertEqual(AgentPipeline.Phase.implement.rawValue, "implement")
        XCTAssertEqual(AgentPipeline.Phase.verify.rawValue, "verify")
        XCTAssertEqual(AgentPipeline.Phase.handoff.rawValue, "handoff")
        XCTAssertEqual(AgentPipeline.Phase.completed.rawValue, "completed")
        XCTAssertEqual(AgentPipeline.Phase.paused.rawValue, "paused")
        XCTAssertEqual(AgentPipeline.Phase.failed.rawValue, "failed")
        XCTAssertEqual(AgentPipeline.Phase.awaitingHuman.rawValue, "awaiting_human")
    }

    func testCircuitBreakerTrips() {
        let breaker = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10, cooldownSeconds: 900)
        for _ in 0..<6 { breaker.recordFailure() }
        for _ in 0..<4 { breaker.recordSuccess() }
        XCTAssertTrue(breaker.isTripped) // 6/10 > 50%
    }

    func testCircuitBreakerResets() {
        let breaker = AgentPipeline.CircuitBreaker(maxFailures: 5, windowSize: 10, cooldownSeconds: 0)
        for _ in 0..<6 { breaker.recordFailure() }
        for _ in 0..<4 { breaker.recordSuccess() }
        XCTAssertTrue(breaker.isTripped)
        XCTAssertTrue(breaker.canProbe) // 0 cooldown = can probe immediately
    }

    func testCostGuardTrips() {
        let guard_ = AgentPipeline.CostGuard(maxCentsPerTask: 500, maxDailyCents: 5000)
        let taskID = UUID()
        guard_.recordCost(taskID: taskID, cents: 400)
        XCTAssertFalse(guard_.isTaskOverBudget(taskID: taskID, maxCents: 500))
        guard_.recordCost(taskID: taskID, cents: 200)
        XCTAssertTrue(guard_.isTaskOverBudget(taskID: taskID, maxCents: 500))
    }

    @MainActor
    func testTaskHasAgentPreferences() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: ProjectTask.self, Project.self, configurations: config)
        let context = container.mainContext

        let project = Project(name: "Test Project", colorHex: "#FF0000", weeklyGoalMinutes: 300)
        context.insert(project)

        let task = ProjectTask(title: "Write report", project: project)
        task.agentNotes = "Keep it under 500 words"
        task.agentOutputFormatRaw = "pdf"
        context.insert(task)
        try context.save()

        // Verify round-trip
        XCTAssertEqual(task.agentNotes, "Keep it under 500 words")
        XCTAssertEqual(task.agentOutputFormatRaw, "pdf")
        XCTAssertEqual(task.agentOutputFormat, OutputFormat.pdf)
        XCTAssertEqual(task.agentOutputFormat.label, "PDF")

        // Verify computed setter
        task.agentOutputFormat = OutputFormat.word
        XCTAssertEqual(task.agentOutputFormatRaw, "word")
        XCTAssertEqual(task.agentOutputFormat, OutputFormat.word)
    }

    @MainActor
    func testWhatsAppServiceWiring() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: ProjectTask.self, Project.self, TaskMessage.self, AgentStep.self, TokenUsageRecord.self, configurations: config)
        let context = container.mainContext
        let router = QuestionRouter()
        let pipeline = AgentPipeline(taskID: UUID(), modelContext: context, questionRouter: router)

        XCTAssertNil(pipeline.whatsAppService)

        let service = WhatsAppService()
        pipeline.whatsAppService = service

        XCTAssertNotNil(pipeline.whatsAppService)
    }
}
