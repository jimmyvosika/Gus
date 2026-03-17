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

        if case .stepCompleted(_, let input, let output, let cost, let dur) = decoded {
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
        if case .stepCompleted(let sid, let input, _, _, _) = decoded {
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
}
