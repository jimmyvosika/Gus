import XCTest
import SwiftData
@testable import Gus

final class CognitiveLayerTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    
    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: DecisionRecordEntity.self,
            configurations: config
        )
        context = ModelContext(container)
    }
    
    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }
    
    // MARK: - DecisionRecord Tests
    
    @MainActor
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
    
    @MainActor
    func testDecisionRecordPersistenceTriggers() {
        let persistence = DecisionPersistence(modelContext: context)
        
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
    
    @MainActor
    func testSafetyGatewayMandatoryCheck() {
        let gateway = SafetyGateway()
        
        // Destructive action should require verification
        let destructiveIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .delete, excludeIDs: []))
        let context = CognitiveContext(selectedEmailID: "email1", accountID: UUID())
        let result = gateway.evaluate(destructiveIntent, context: context)
        
        XCTAssertTrue(result.requiresVerification || result.outcome == .asked, "Destructive actions should require verification")
    }
    
    @MainActor
    func testSafetyGatewayMissingTarget() {
        let gateway = SafetyGateway()
        
        // Action with no target should be denied
        let intent = ExecutionIntent.from(.bulkAction(emailIDs: [], action: .archive, excludeIDs: []))
        let context = CognitiveContext(visibleEmailIDs: [], accountID: UUID())
        let result = gateway.evaluate(intent, context: context)
        
        XCTAssertFalse(result.validationErrors.isEmpty, "Missing target should produce validation errors")
    }
    
    // MARK: - ExecutionIntent Tests
    
    @MainActor
    func testExecutionIntentMarksDestructiveActions() {
        let deleteIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .delete, excludeIDs: []))
        XCTAssertTrue(deleteIntent.isDestructive, "Delete should be marked destructive")
        
        let permanentDeleteIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .permanentDelete, excludeIDs: []))
        XCTAssertTrue(permanentDeleteIntent.isDestructive, "Permanent delete should be marked destructive")
        
        let archiveIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .archive, excludeIDs: []))
        XCTAssertFalse(archiveIntent.isDestructive, "Archive should not be marked destructive")
    }
    
    // MARK: - ContextBuilder Tests
    
    @MainActor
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
    
    // MARK: - Feature Flag Routing Tests
    
    @MainActor
    func testCognitiveSettingsFeatureFlag() {
        let settings = CognitiveSettings.shared
        
        // Test default state (should be false)
        let initialValue = settings.useCognitiveLayerForEmail
        settings.useCognitiveLayerForEmail = true
        XCTAssertTrue(settings.useCognitiveLayerForEmail, "Feature flag should be settable")
        
        // Verify it persists to UserDefaults
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "email.useCognitiveLayer"), "Feature flag should persist to UserDefaults")
        
        // Reset
        settings.useCognitiveLayerForEmail = initialValue
    }
    
    // MARK: - Ephemeral Buffer Tests
    
    @MainActor
    func testEphemeralBufferStorage() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Create a low-risk record (should go to ephemeral buffer)
        let lowRiskRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "search emails",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Search query",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        XCTAssertFalse(persistence.shouldPersist(lowRiskRecord), "Low-risk record should not be persisted")
        
        await persistence.persist(lowRiskRecord)
        
        // Should be in ephemeral buffer
        XCTAssertEqual(persistence.ephemeralCount, 1, "Low-risk record should be in ephemeral buffer")
        
        // Should appear in queryAllRecent
        let allRecords = persistence.queryAllRecent(limit: 10)
        XCTAssertEqual(allRecords.count, 1, "Ephemeral record should appear in queryAllRecent")
        XCTAssertNil(allRecords.first?.persistedAt, "Ephemeral record should have nil persistedAt")
    }
    
    @MainActor
    func testEphemeralBufferBoundedSize() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Add more than maxEphemeralRecords (100) low-risk records
        for i in 0..<150 {
            let record = DecisionRecord(
                initiator: "email_command",
                sourceCommand: "search \(i)",
                chosenProvider: "skill",
                chosenModel: "pattern",
                confidence: 1.0,
                reasoningSummary: "Search",
                safetyOutcome: .bypassed,
                executionOutcome: .succeeded,
                affectedResourceIDs: []
            )
            await persistence.persist(record)
        }
        
        // Should be capped at maxEphemeralRecords
        XCTAssertLessThanOrEqual(persistence.ephemeralCount, 100, "Ephemeral buffer should be bounded")
    }
    
    @MainActor
    func testPersistenceHybridRouting() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // High-value record (destructive) should go to SwiftData
        let destructiveRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "delete all",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Delete action",
            safetyOutcome: .asked,
            executionOutcome: .succeeded
        )
        
        XCTAssertTrue(persistence.shouldPersist(destructiveRecord), "Destructive record should be persisted")
        await persistence.persist(destructiveRecord)
        
        // Should be in SwiftData, not ephemeral buffer
        XCTAssertEqual(persistence.ephemeralCount, 0, "Destructive record should not be in ephemeral buffer")
        
        // Should appear in queryRecent (persisted)
        let persisted = persistence.queryRecent(limit: 10)
        XCTAssertEqual(persisted.count, 1, "Destructive record should be persisted to SwiftData")
        XCTAssertNotNil(persisted.first?.persistedAt, "Persisted record should have persistedAt timestamp")
    }
    
    // MARK: - Safety Denial Tests
    
    @MainActor
    func testSafetyDenialWithPolicyEngine() {
        let policyEngine = PolicyEngine(modelContext: context)
        policyEngine.seedDefaultRules()
        
        let gateway = SafetyGateway(policyEngine: policyEngine)
        
        // Create a destructive intent
        let destructiveIntent = ExecutionIntent.from(.bulkAction(emailIDs: ["email1"], action: .delete, excludeIDs: []))
        let context = CognitiveContext(selectedEmailID: "email1", accountID: UUID())
        
        let result = gateway.evaluate(destructiveIntent, context: context)
        
        // Should either be denied or asked (depending on policy)
        XCTAssertTrue(result.outcome == .denied || result.outcome == .asked, "Destructive action should be denied or asked")
        XCTAssertNotNil(result.policyDecision, "Policy decision should be set for destructive actions")
    }
    
    // MARK: - Fallback Capture Tests
    
    @MainActor
    func testFallbackCaptureInDecisionRecord() {
        // Test that fallback information is captured
        let recordWithFallback = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Used fallback",
            fallbackUsed: true,
            fallbackPath: ["openai", "ollama"],
            retryCount: 1,
            safetyOutcome: .approved,
            executionOutcome: .succeeded
        )
        
        XCTAssertTrue(recordWithFallback.fallbackUsed, "Fallback should be marked")
        XCTAssertEqual(recordWithFallback.fallbackPath?.count, 2, "Fallback path should be captured")
        XCTAssertEqual(recordWithFallback.retryCount, 1, "Retry count should be captured")
        
        // Fallback records should be persisted
        let persistence = DecisionPersistence(modelContext: context)
        XCTAssertTrue(persistence.shouldPersist(recordWithFallback), "Fallback records should be persisted")
    }
    
    // MARK: - Verifier Outcome Tests
    
    @MainActor
    func testVerifierDisagreementPersistence() {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Record with verifier failure should be persisted
        let verifierFailed = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "delete",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Verifier failed",
            safetyOutcome: .approved,
            verifierOutcome: .failed,
            executionOutcome: .succeeded
        )
        
        XCTAssertTrue(persistence.shouldPersist(verifierFailed), "Verifier failure should be persisted")
        
        // Record with verifier ambiguous should be persisted
        let verifierAmbiguous = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "delete",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Verifier ambiguous",
            safetyOutcome: .approved,
            verifierOutcome: .ambiguous,
            executionOutcome: .succeeded
        )
        
        XCTAssertTrue(persistence.shouldPersist(verifierAmbiguous), "Verifier ambiguity should be persisted")
    }
    
    // MARK: - Record Emission Tests
    
    @MainActor
    func testDecisionRecordEmissionForAllPaths() {
        // Test skill fast path emission
        let skillRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive this",
            chosenProvider: "skill",
            chosenModel: "archive_pattern",
            confidence: 0.9,
            reasoningSummary: "SKILL FAST PATH: Matched skill pattern",
            safetyOutcome: .approved,
            executionOutcome: .succeeded
        )
        
        XCTAssertEqual(skillRecord.chosenProvider, "skill", "Skill path should be marked")
        XCTAssertTrue(skillRecord.reasoningSummary.contains("SKILL FAST PATH"), "Skill path should be in reasoning")
        
        // Test LLM interpretation path emission
        let llmRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "triage my inbox",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "LLM INTERPRETATION via ollama:llama3 - 2 intent(s), risk: medium",
            safetyOutcome: .approved,
            executionOutcome: .succeeded
        )
        
        XCTAssertEqual(llmRecord.chosenProvider, "ollama", "LLM path should be marked")
        XCTAssertTrue(llmRecord.reasoningSummary.contains("LLM INTERPRETATION"), "LLM path should be in reasoning")
    }
}
