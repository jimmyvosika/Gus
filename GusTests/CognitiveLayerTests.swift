import XCTest
@testable import Gus

final class CognitiveLayerTests: XCTestCase {
    
    // MARK: - DecisionRecord Tests
    
    func testDecisionRecordEmission() {
        let record = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive this",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Skill pattern matched",
            safetyOutcome: .approved,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["email1", "email2"]
        )
        
        XCTAssertEqual(record.initiator, "email_command")
        XCTAssertEqual(record.chosenProvider, "ollama")
        XCTAssertEqual(record.executionOutcome, .succeeded)
        XCTAssertEqual(record.affectedResourceIDs.count, 2)
    }
    
    func testDecisionRecordPersistenceTriggers() {
        let persistence = DecisionPersistence(modelContext: ModelContext(for: DecisionRecordEntity.self))
        
        // Should persist: destructive action
        let destructive = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "delete all",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Delete action",
            safetyOutcome: .asked,
            executionOutcome: .succeeded
        )
        XCTAssertTrue(persistence.shouldPersist(destructive), "Destructive actions should be persisted")
        
        // Should persist: fallback used
        let fallback = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Used fallback",
            fallbackUsed: true,
            safetyOutcome: .approved,
            executionOutcome: .succeeded
        )
        XCTAssertTrue(persistence.shouldPersist(fallback), "Fallback usage should be persisted")
        
        // Should persist: execution failure
        let failed = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Failed",
            safetyOutcome: .approved,
            executionOutcome: .failed
        )
        XCTAssertTrue(persistence.shouldPersist(failed), "Failed executions should be persisted")
        
        // Should persist: user-visible successful action
        let successful = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Success",
            safetyOutcome: .approved,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["email1"]
        )
        XCTAssertTrue(persistence.shouldPersist(successful), "Successful user-visible actions should be persisted")
        
        // Should NOT persist: low-risk successful operation with no affected resources
        let lowRisk = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "search",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Search query",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        XCTAssertFalse(persistence.shouldPersist(lowRisk), "Low-risk operations should not be persisted")
    }
    
    // MARK: - SafetyGateway Tests
    
    func testSafetyGatewayMandatoryCheck() {
        let gateway = SafetyGateway()
        
        // Destructive action should require verification
        let destructiveIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .delete, excludeIDs: []))
        let context = CognitiveContext(selectedEmailID: "email1", accountID: UUID())
        let result = gateway.evaluate(destructiveIntent, context: context)
        
        XCTAssertTrue(result.requiresVerification || result.outcome == .asked, "Destructive actions should require verification")
    }
    
    func testSafetyGatewayMissingTarget() {
        let gateway = SafetyGateway()
        
        // Action with no target should be denied
        let intent = ExecutionIntent.from(.bulkAction(emailIDs: [], action: .archive, excludeIDs: []))
        let context = CognitiveContext(visibleEmailIDs: [], accountID: UUID())
        let result = gateway.evaluate(intent, context: context)
        
        XCTAssertFalse(result.validationErrors.isEmpty, "Missing target should produce validation errors")
    }
    
    // MARK: - ExecutionIntent Tests
    
    func testExecutionIntentMarksDestructiveActions() {
        let deleteIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .delete, excludeIDs: []))
        XCTAssertTrue(deleteIntent.isDestructive, "Delete should be marked destructive")
        
        let permanentDeleteIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .permanentDelete, excludeIDs: []))
        XCTAssertTrue(permanentDeleteIntent.isDestructive, "Permanent delete should be marked destructive")
        
        let archiveIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .archive, excludeIDs: []))
        XCTAssertFalse(archiveIntent.isDestructive, "Archive should not be marked destructive")
    }
    
    // MARK: - ContextBuilder Tests
    
    func testContextBuilderFromEmail() {
        let visibleEmails = [
            EmailSummaryItem(id: "email1", sender: "sender1", subject: "Subject 1"),
            EmailSummaryItem(id: "email2", sender: "sender2", subject: "Subject 2")
        ]
        let accountID = UUID()
        
        let context = ContextBuilder.buildFromEmail(
            folderName: "Inbox",
            folderEmailCount: 10,
            selectedEmailID: "email1",
            selectedEmailSender: "sender1",
            selectedEmailSubject: "Subject 1",
            visibleEmails: visibleEmails,
            recentLedgerEntries: [],
            accountID: accountID,
            accountDisplayName: "test@example.com"
        )
        
        XCTAssertEqual(context.folderName, "Inbox")
        XCTAssertEqual(context.selectedEmailID, "email1")
        XCTAssertEqual(context.visibleEmailIDs, ["email1", "email2"])
        XCTAssertEqual(context.accountID, accountID)
    }
}
