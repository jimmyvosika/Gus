import XCTest
import SwiftData
@testable import Gus

final class AuditLedgerTests: XCTestCase {

    // MARK: - AuditEventKind Encoding/Decoding

    func testStepStartedRoundTrip() throws {
        let kind = AuditEventKind.stepStarted(stepID: UUID(), estimatedCostCents: 50)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .stepStarted(let stepID, let cost) = decoded {
            if case .stepStarted(let origStepID, let origCost) = kind {
                XCTAssertEqual(stepID, origStepID)
                XCTAssertEqual(cost, origCost)
            }
        } else {
            XCTFail("Expected stepStarted, got \(decoded)")
        }
    }

    func testStepCompletedRoundTrip() throws {
        let kind = AuditEventKind.stepCompleted(stepID: UUID(), inputTokens: 100, outputTokens: 200, costCents: 5, durationSeconds: 1.5)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .stepCompleted(_, let input, let output, let cost, let dur, _) = decoded {
            XCTAssertEqual(input, 100)
            XCTAssertEqual(output, 200)
            XCTAssertEqual(cost, 5)
            XCTAssertEqual(dur, 1.5)
        } else {
            XCTFail("Expected stepCompleted, got \(decoded)")
        }
    }

    func testModelFallbackRoundTrip() throws {
        let kind = AuditEventKind.modelFallback(stepID: UUID(), fromModel: "ollama:qwen2.5", toModel: "anthropic:claude-3.5-sonnet", reason: "rate limit")
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .modelFallback(_, let from, let to, let reason) = decoded {
            XCTAssertEqual(from, "ollama:qwen2.5")
            XCTAssertEqual(to, "anthropic:claude-3.5-sonnet")
            XCTAssertEqual(reason, "rate limit")
        } else {
            XCTFail("Expected modelFallback, got \(decoded)")
        }
    }

    func testPolicyDecisionRoundTrip() throws {
        let kind = AuditEventKind.policyDecision(action: "file_write", riskLevel: "high", approved: true, ruleID: "rule-123")
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .policyDecision(let action, let risk, let approved, let ruleID) = decoded {
            XCTAssertEqual(action, "file_write")
            XCTAssertEqual(risk, "high")
            XCTAssertTrue(approved)
            XCTAssertEqual(ruleID, "rule-123")
        } else {
            XCTFail("Expected policyDecision, got \(decoded)")
        }
    }

    func testBudgetWarningRoundTrip() throws {
        let kind = AuditEventKind.budgetWarning(utilization: 85)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .budgetWarning(let util) = decoded {
            XCTAssertEqual(util, 85)
        } else {
            XCTFail("Expected budgetWarning, got \(decoded)")
        }
    }

    func testCouncilStartedRoundTrip() throws {
        let sessionID = UUID()
        let kind = AuditEventKind.councilStarted(sessionID: sessionID, personalityIDs: ["systems-architect", "code-reviewer"])
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)

        if case .councilStarted(let sid, let ids) = decoded {
            XCTAssertEqual(sid, sessionID)
            XCTAssertEqual(ids, ["systems-architect", "code-reviewer"])
        } else {
            XCTFail("Expected councilStarted, got \(decoded)")
        }
    }

    // MARK: - AuditEvent Model

    private func makeContext() throws -> ModelContext {
        let schema = Schema([AuditEvent.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testAuditEventCreation() throws {
        let context = try makeContext()
        let kind = AuditEventKind.stepStarted(stepID: UUID(), estimatedCostCents: 50)
        let event = AuditEvent(kind: kind, taskID: UUID(), personalityID: "systems-architect", modelID: "ollama:qwen2.5-coder:7b")
        context.insert(event)

        XCTAssertEqual(event.kindRaw, "stepStarted")
        XCTAssertEqual(event.personalityID, "systems-architect")
        XCTAssertEqual(event.modelID, "ollama:qwen2.5-coder:7b")
        XCTAssertNotNil(event.payloadData)
    }

    func testAuditEventPayloadDecodable() throws {
        let context = try makeContext()
        let stepID = UUID()
        let kind = AuditEventKind.stepCompleted(stepID: stepID, inputTokens: 100, outputTokens: 200, costCents: 5, durationSeconds: 1.5)
        let event = AuditEvent(kind: kind, taskID: UUID(), personalityID: "code-reviewer", modelID: "anthropic:claude-3.5-sonnet")
        context.insert(event)

        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: event.payloadData!)
        if case .stepCompleted(let sid, let input, _, _, _, _) = decoded {
            XCTAssertEqual(sid, stepID)
            XCTAssertEqual(input, 100)
        } else {
            XCTFail("Expected stepCompleted")
        }
    }

    func testAuditEventDefaults() throws {
        let context = try makeContext()
        let kind = AuditEventKind.budgetResumed
        let event = AuditEvent(kind: kind, taskID: nil, personalityID: "systems-architect", modelID: nil)
        context.insert(event)

        XCTAssertNil(event.taskID)
        XCTAssertNil(event.modelID)
        XCTAssertEqual(event.kindRaw, "budgetResumed")
    }

    func testDiscriminatorStrings() {
        XCTAssertEqual(AuditEventKind.taskCreated(projectID: nil, source: "manual").discriminator, "taskCreated")
        XCTAssertEqual(AuditEventKind.stepStarted(stepID: UUID(), estimatedCostCents: 0).discriminator, "stepStarted")
        XCTAssertEqual(AuditEventKind.stepCompleted(stepID: UUID(), inputTokens: 0, outputTokens: 0, costCents: 0, durationSeconds: 0).discriminator, "stepCompleted")
        XCTAssertEqual(AuditEventKind.stepFailed(stepID: UUID(), error: "", attemptNumber: 0).discriminator, "stepFailed")
        XCTAssertEqual(AuditEventKind.stepPaused(stepID: UUID(), reason: "").discriminator, "stepPaused")
        XCTAssertEqual(AuditEventKind.stepResumed(stepID: UUID()).discriminator, "stepResumed")
        XCTAssertEqual(AuditEventKind.stepRetrying(stepID: UUID(), attemptNumber: 0, previousError: "").discriminator, "stepRetrying")
        XCTAssertEqual(AuditEventKind.modelFallback(stepID: UUID(), fromModel: "", toModel: "", reason: "").discriminator, "modelFallback")
        XCTAssertEqual(AuditEventKind.policyDecision(action: "", riskLevel: "", approved: false, ruleID: nil).discriminator, "policyDecision")
        XCTAssertEqual(AuditEventKind.budgetWarning(utilization: 0).discriminator, "budgetWarning")
        XCTAssertEqual(AuditEventKind.budgetPaused(spentCents: 0, limitCents: 0).discriminator, "budgetPaused")
        XCTAssertEqual(AuditEventKind.budgetResumed.discriminator, "budgetResumed")
        XCTAssertEqual(AuditEventKind.budgetReset(previousSpendCents: 0).discriminator, "budgetReset")
        XCTAssertEqual(AuditEventKind.councilStarted(sessionID: UUID(), personalityIDs: []).discriminator, "councilStarted")
        XCTAssertEqual(AuditEventKind.councilVoteCompleted(sessionID: UUID(), winnerPersonalityID: "", agreementScore: 0).discriminator, "councilVoteCompleted")
        XCTAssertEqual(AuditEventKind.councilCompleted(sessionID: UUID(), costCents: 0, rounds: 0).discriminator, "councilCompleted")
        XCTAssertEqual(AuditEventKind.circuitBreakerTripped(reason: "").discriminator, "circuitBreakerTripped")
        XCTAssertEqual(AuditEventKind.archivalCompleted(archivedCount: 0, remainingCount: 0).discriminator, "archivalCompleted")
        XCTAssertEqual(AuditEventKind.taskCompleted(stepCount: 0, totalCostCents: 0, durationSeconds: 0).discriminator, "taskCompleted")
        XCTAssertEqual(AuditEventKind.taskFailed(reason: "").discriminator, "taskFailed")
    }

    // MARK: - AuditLedgerService

    func testRecordCreatesEvent() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: taskID, personalityID: nil, modelID: nil)

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.kindRaw, "taskCreated")
        XCTAssertEqual(events.first?.taskID, taskID)
    }

    func testRecordStepEnforcesRequiredFields() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()
        let stepID = UUID()

        service.recordStep(.stepStarted(stepID: stepID, estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.personalityID, "systems-architect")
        XCTAssertEqual(events.first?.modelID, "ollama:qwen2.5")
        XCTAssertEqual(events.first?.taskID, taskID)
    }

    func testQueryFilterByType() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()
        let stepID = UUID()

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: taskID, personalityID: nil, modelID: nil)
        service.recordStep(.stepStarted(stepID: stepID, estimatedCostCents: 50), taskID: taskID, personalityID: "code-reviewer", modelID: "anthropic:claude-3.5-sonnet")

        let stepEvents = service.events(ofType: "stepStarted")
        XCTAssertEqual(stepEvents.count, 1)
        XCTAssertEqual(stepEvents.first?.kindRaw, "stepStarted")
    }

    func testQueryFilterByPersonality() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let stepID1 = UUID()
        let stepID2 = UUID()
        let taskID = UUID()

        service.recordStep(.stepStarted(stepID: stepID1, estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")
        service.recordStep(.stepStarted(stepID: stepID2, estimatedCostCents: 30), taskID: taskID, personalityID: "code-reviewer", modelID: "ollama:qwen2.5")

        let architectEvents = service.events(personalityID: "systems-architect")
        XCTAssertEqual(architectEvents.count, 1)
    }

    func testQueryFilterByModel() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.recordStep(.stepStarted(stepID: UUID(), estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")
        service.recordStep(.stepStarted(stepID: UUID(), estimatedCostCents: 30), taskID: taskID, personalityID: "code-reviewer", modelID: "anthropic:claude-3.5-sonnet")

        let ollamaEvents = service.events(modelID: "ollama:qwen2.5")
        XCTAssertEqual(ollamaEvents.count, 1)
    }

    func testQueryFilterByTaskID() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let task1 = UUID()
        let task2 = UUID()

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: task1, personalityID: nil, modelID: nil)
        service.record(.taskCreated(projectID: nil, source: "overnight"), taskID: task2, personalityID: nil, modelID: nil)

        let task1Events = service.events(taskID: task1)
        XCTAssertEqual(task1Events.count, 1)
    }

    func testQueryWithLimit() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        for i in 0..<10 {
            service.record(.taskCreated(projectID: nil, source: "test-\(i)"), taskID: UUID(), personalityID: nil, modelID: nil)
        }

        let limited = service.events(limit: 3)
        XCTAssertEqual(limited.count, 3)
    }

    func testEventCount() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        XCTAssertEqual(service.eventCount(), 0)

        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: UUID(), personalityID: nil, modelID: nil)
        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: UUID(), personalityID: nil, modelID: nil)

        XCTAssertEqual(service.eventCount(), 2)
    }

    func testRecordPolicyConvenience() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.recordPolicy(.policyDecision(action: "file_write", riskLevel: "high", approved: true, ruleID: "rule-1"), taskID: taskID)

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.taskID, taskID)
        XCTAssertEqual(events.first?.kindRaw, "policyDecision")
    }

    func testRecordBudgetConvenience() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        service.recordBudget(.budgetWarning(utilization: 85), personalityID: "systems-architect")

        let events = service.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.personalityID, "systems-architect")
        XCTAssertEqual(events.first?.kindRaw, "budgetWarning")
    }

    func testArchiveIfNeededBelowThreshold() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)

        for _ in 0..<5 {
            service.record(.taskCreated(projectID: nil, source: "test"), taskID: UUID(), personalityID: nil, modelID: nil)
        }

        service.archiveIfNeeded()
        XCTAssertEqual(service.eventCount(), 5)
    }

    func testQueryCombinedFilters() throws {
        let context = try makeContext()
        let service = AuditLedgerService(modelContext: context)
        let taskID = UUID()

        service.recordStep(.stepStarted(stepID: UUID(), estimatedCostCents: 50), taskID: taskID, personalityID: "systems-architect", modelID: "ollama:qwen2.5")
        service.recordStep(.stepStarted(stepID: UUID(), estimatedCostCents: 30), taskID: taskID, personalityID: "code-reviewer", modelID: "ollama:qwen2.5")
        service.record(.taskCreated(projectID: nil, source: "manual"), taskID: taskID, personalityID: nil, modelID: nil)

        let filtered = service.events(ofType: "stepStarted", personalityID: "systems-architect")
        XCTAssertEqual(filtered.count, 1)
    }
}
