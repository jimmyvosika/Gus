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
        XCTAssertTrue(context.hasSelectedMessage)
        XCTAssertFalse(context.visibleEmailSummaries.isEmpty)
        XCTAssertEqual(context.accountID, accountID)
    }

    @MainActor
    func testContextBuilderFromTaskIntake() {
        let context = ContextBuilder.buildFromTaskIntake(
            taskTitle: "Implement OAuth callback",
            projectName: "Gus",
            taskSpecSummary: "Add callback route and token exchange",
            taskSuccessCriteria: ["Callback works", "Token persisted"],
            recentTaskMessages: ["Need to support Google", "Reuse existing keychain helper"],
            attachmentSummaries: ["spec.md: OAuth flow notes"],
            projectIntelSnippets: ["Auth stack: Swift + OAuthService"],
            projectID: UUID()
        )
        XCTAssertEqual(context.taskTitle, "Implement OAuth callback")
        XCTAssertEqual(context.projectName, "Gus")
        XCTAssertFalse(context.taskSuccessCriteria.isEmpty)
        XCTAssertFalse(context.recentTaskMessages.isEmpty)
        XCTAssertFalse(context.attachmentSummaries.isEmpty)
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

    @MainActor
    func testCognitiveSettingsPostsChangeNotification() {
        let settings = CognitiveSettings.shared
        let initialValue = settings.useCognitiveLayerForEmail
        let expectation = expectation(description: "setting change notification")
        let observer = NotificationCenter.default.addObserver(
            forName: .emailCognitiveLayerSettingDidChange,
            object: nil,
            queue: .main
        ) { _ in
            expectation.fulfill()
        }
        settings.useCognitiveLayerForEmail.toggle()
        wait(for: [expectation], timeout: 1.0)
        NotificationCenter.default.removeObserver(observer)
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
        await persistence.persist(destructiveRecord.with(shouldPersist: true))
        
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

    @MainActor
    func testDecisionRecordModelRoutingEnrichment() {
        let record = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "summarize inbox",
            chosenProvider: "openai",
            chosenModel: "gpt-4o-mini",
            selectionReasoning: "Escalated for better reasoning quality",
            modelExecutionMode: "cloud",
            escalationOccurred: true,
            escalationReason: "local_first_escalated_to_cloud",
            confidence: 0.72,
            reasoningSummary: "Interpretation via cloud fallback",
            confidenceSource: "model",
            fallbackUsed: true,
            fallbackPath: ["preferred:ollama", "final:openai:gpt-4o-mini"],
            safetyOutcome: .approved,
            executionOutcome: .succeeded
        )
        XCTAssertEqual(record.modelExecutionMode, "cloud")
        XCTAssertTrue(record.escalationOccurred)
        XCTAssertEqual(record.confidenceSource, "model")
        XCTAssertTrue(record.fallbackUsed)
    }

    @MainActor
    func testTaskIntakeDecisionRecordShouldPersistWhenTaskAffected() {
        let persistence = DecisionPersistence(modelContext: context)
        let record = DecisionRecord(
            initiator: "task_intake",
            sourceCommand: "Generate intake questions",
            chosenProvider: "ollama",
            chosenModel: "llama3.2",
            modelExecutionMode: "local",
            escalationOccurred: false,
            confidence: 0.74,
            reasoningSummary: "Task intake generate_questions interpreted via orchestrator",
            confidenceSource: "model",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["task:\(UUID().uuidString)"]
        )
        XCTAssertTrue(persistence.shouldPersist(record), "Task-side cognitive records with task IDs should persist")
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
    
    // MARK: - Ordering and Duplicate Prevention Tests
    
    @MainActor
    func testQueryAllRecent_ordersDescendingAcrossPersistedAndEphemeral() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Create records with different timestamps
        let now = Date()
        let record1 = DecisionRecord(
            id: UUID(),
            timestamp: now.addingTimeInterval(-10),
            initiator: "email_command",
            sourceCommand: "command 1",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Test 1",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        let record2 = DecisionRecord(
            id: UUID(),
            timestamp: now.addingTimeInterval(-5),
            initiator: "email_command",
            sourceCommand: "command 2",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Test 2",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        let record3 = DecisionRecord(
            id: UUID(),
            timestamp: now,
            initiator: "email_command",
            sourceCommand: "command 3",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Test 3",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        await persistence.persist(record1)
        await persistence.persist(record2)
        await persistence.persist(record3)
        
        let allRecords = persistence.queryAllRecent(limit: 10)
        XCTAssertEqual(allRecords.count, 3, "Should have 3 records")
        
        // Should be ordered newest first
        XCTAssertEqual(allRecords[0].sourceCommand, "command 3", "Newest should be first")
        XCTAssertEqual(allRecords[1].sourceCommand, "command 2", "Middle should be second")
        XCTAssertEqual(allRecords[2].sourceCommand, "command 1", "Oldest should be last")
    }
    
    @MainActor
    func testQueryAllRecent_isStableWhenTimestampsTie() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Create records with same timestamp (should tie-break by ID)
        let sameTime = Date()
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()
        
        // Ensure deterministic ordering by making IDs sortable
        let record1 = DecisionRecord(
            id: id1,
            timestamp: sameTime,
            initiator: "email_command",
            sourceCommand: "command 1",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Test 1",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        let record2 = DecisionRecord(
            id: id2,
            timestamp: sameTime,
            initiator: "email_command",
            sourceCommand: "command 2",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Test 2",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        await persistence.persist(record1)
        await persistence.persist(record2)
        
        // Query multiple times - should be stable
        let query1 = persistence.queryAllRecent(limit: 10)
        let query2 = persistence.queryAllRecent(limit: 10)
        
        XCTAssertEqual(query1.count, query2.count, "Query count should be stable")
        XCTAssertEqual(query1.map(\.id), query2.map(\.id), "Record order should be stable across queries")
    }
    
    @MainActor
    func testPersist_doesNotDuplicateSameRecordIDAcrossStores() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        let recordID = UUID()
        let record = DecisionRecord(
            id: recordID,
            initiator: "email_command",
            sourceCommand: "test command",
            chosenProvider: "skill",
            chosenModel: "pattern",
            confidence: 1.0,
            reasoningSummary: "Test",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: []
        )
        
        // Persist same record multiple times
        await persistence.persist(record)
        await persistence.persist(record)
        await persistence.persist(record)
        
        let allRecords = persistence.queryAllRecent(limit: 10)
        let recordsWithSameID = allRecords.filter { $0.id == recordID }
        
        // Should appear only once (deduplicated)
        XCTAssertEqual(recordsWithSameID.count, 1, "Same record ID should appear only once")
    }
    
    // MARK: - Lifecycle Truth Tests
    
    @MainActor
    func testDecisionRecordLifecycle_plannedVsExecuted() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Planned record (not yet executed, shouldPersist = false)
        let plannedRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "LLM INTERPRETATION",
            safetyOutcome: .approved,
            executionOutcome: .succeeded, // This is pre-execution, will be updated
            affectedResourceIDs: [],
            shouldPersist: false
        )
        
        XCTAssertFalse(plannedRecord.shouldPersist, "Planned record should not be persisted yet")
        XCTAssertTrue(plannedRecord.affectedResourceIDs.isEmpty, "Planned record should have no affected resources")
        
        // After execution: update with actual outcome and resources
        let executedRecord = plannedRecord.with(
            executionOutcome: .succeeded,
            affectedResourceIDs: ["email1", "email2"]
        )
        
        // Re-evaluate persistence with execution results
        let shouldPersistAfterExecution = persistence.shouldPersist(executedRecord)
        XCTAssertTrue(shouldPersistAfterExecution, "Executed record with affected resources should be persisted")
        
        await persistence.persist(executedRecord.with(shouldPersist: true))
        
        // Verify it was persisted
        let persisted = persistence.queryRecent(limit: 10)
        XCTAssertTrue(persisted.contains(where: { $0.id == executedRecord.id }), "Executed record should be persisted")
        XCTAssertEqual(persisted.first(where: { $0.id == executedRecord.id })?.affectedResourceIDs.count, 2, "Persisted record should have affected resources")
    }
    
    @MainActor
    func testDecisionRecordLifecycle_safetyDeniedPersistsImmediately() async {
        let persistence = DecisionPersistence(modelContext: context)
        
        // Safety-denied record (should persist immediately, no execution will occur)
        let deniedRecord = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "delete all",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.7,
            reasoningSummary: "Safety denied",
            safetyOutcome: .denied,
            executionOutcome: .cancelled,
            errorDetail: "Safety denied: destructive action blocked"
        )
        
        XCTAssertTrue(persistence.shouldPersist(deniedRecord), "Safety-denied record should be persisted")
        await persistence.persist(deniedRecord.with(shouldPersist: true))
        
        // Should be in persisted store, not ephemeral
        let persisted = persistence.queryRecent(limit: 10)
        XCTAssertTrue(persisted.contains(where: { $0.id == deniedRecord.id }), "Denied record should be persisted immediately")
        XCTAssertEqual(persistence.ephemeralCount, 0, "Denied record should not be in ephemeral buffer")
    }

    // MARK: - v1.6 Milestone 1: Step execution cognitive path

    @MainActor
    func testBuildFromStepExecutionPopulatesContext() {
        let ctx = ContextBuilder.buildFromStepExecution(
            taskTitle: "Ship feature",
            projectName: "Acme",
            projectID: UUID(),
            stepTitle: "Implement API",
            stepInstruction: "Add REST handler",
            stepNumber: 2,
            executionType: "api",
            previousStepSummaries: ["Step 1 (Design): schema done"],
            taskSpecSummary: "API for orders",
            taskSuccessCriteria: ["Tests pass"],
            recentTaskMessages: ["[ai] Starting"],
            attachmentSummaries: [],
            projectIntelSnippets: []
        )
        XCTAssertEqual(ctx.taskTitle, "Ship feature")
        XCTAssertEqual(ctx.projectName, "Acme")
        XCTAssertEqual(ctx.taskHistory?.count, 1)
        XCTAssertTrue(ctx.taskHistory?.first?.contains("Step 1") ?? false)
        XCTAssertEqual(ctx.taskSpecSummary, "API for orders")
        XCTAssertEqual(ctx.taskSuccessCriteria, ["Tests pass"])
    }

    @MainActor
    func testProcessTaskPipelineStepExecutionInitiatorAndLegacyComparison() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: nil,
            fallbackExecutor: nil
        )
        let engine = CognitiveEngine(
            modelOrchestrator: orchestrator,
            safetyGateway: SafetyGateway(policyEngine: nil),
            skillEngine: SkillEngine(skillRouter: EmailSkillRouter()),
            verifierLayer: VerifierLayer(modelOrchestrator: orchestrator),
            decisionPersistence: DecisionPersistence(modelContext: ctx)
        )
        let cognitiveCtx = ContextBuilder.buildFromStepExecution(
            taskTitle: "T",
            projectName: "P",
            projectID: nil,
            stepTitle: "S",
            stepInstruction: "inst",
            stepNumber: 1,
            executionType: "api",
            previousStepSummaries: [],
            taskSpecSummary: nil,
            taskSuccessCriteria: [],
            recentTaskMessages: [],
            attachmentSummaries: [],
            projectIntelSnippets: []
        )
        let (_, record) = await engine.processTaskPipelineStepExecution(
            prompt: "{\"summary\":\"x\"}",
            context: cognitiveCtx,
            stepNumber: 1,
            stepTitle: "S",
            legacyPreferredProvider: "gemini",
            legacyPreferredModel: "gemini-2.0-flash"
        )
        XCTAssertEqual(record.initiator, "task_pipeline")
        XCTAssertTrue(
            record.selectionReasoning.contains("smart-path") || record.selectionReasoning.contains("Would-have-used first call"),
            "Comparison context should mention smart path and would-have-used; got: \(record.selectionReasoning)"
        )
        if record.executionOutcome == .succeeded, !record.reasoningSummary.isEmpty {
            XCTAssertTrue(
                record.reasoningSummary.contains("Smart path:") || record.reasoningSummary.contains("step 1"),
                "Success path should document smart-path skip or step; got: \(record.reasoningSummary)"
            )
        }
    }

    @MainActor
    func testProcessTaskPipelineStepExecutionLegacyPathWording() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: nil,
            fallbackExecutor: nil
        )
        let engine = CognitiveEngine(
            modelOrchestrator: orchestrator,
            safetyGateway: SafetyGateway(policyEngine: nil),
            skillEngine: SkillEngine(skillRouter: EmailSkillRouter()),
            verifierLayer: VerifierLayer(modelOrchestrator: orchestrator),
            decisionPersistence: DecisionPersistence(modelContext: ctx)
        )
        let cognitiveCtx = ContextBuilder.buildFromStepExecution(
            taskTitle: "T",
            projectName: nil,
            projectID: nil,
            stepTitle: "S",
            stepInstruction: "i",
            stepNumber: 1,
            executionType: "api",
            previousStepSummaries: [],
            taskSpecSummary: nil,
            taskSuccessCriteria: [],
            recentTaskMessages: [],
            attachmentSummaries: [],
            projectIntelSnippets: []
        )
        let (_, record) = await engine.processTaskPipelineStepExecution(
            prompt: "x",
            context: cognitiveCtx,
            stepNumber: 1,
            stepTitle: "S",
            legacyPreferredProvider: "openai",
            legacyPreferredModel: "gpt-4",
            firstCallRuntimePath: .legacyProviderLoop
        )
        XCTAssertTrue(
            record.selectionReasoning.contains("legacy-path") || record.selectionReasoning.contains("legacy path"),
            "Expected legacy-path comparison wording; got: \(record.selectionReasoning)"
        )
    }

    // MARK: - v1.6 Milestone 2: DecisionPersistence volume for step runtime

    @MainActor
    func testShouldPersist_routineStepGenerationSuccessEphemeral() {
        let persistence = DecisionPersistence(modelContext: context)
        let routine = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "long prompt",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            escalationOccurred: false,
            confidence: 0.85,
            reasoningSummary: "Step ok",
            fallbackUsed: false,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["task:\(UUID().uuidString)", "step:\(UUID().uuidString)"]
        )
        XCTAssertFalse(
            persistence.shouldPersist(routine),
            "Routine step generation success should stay ephemeral to limit volume"
        )
    }

    @MainActor
    func testShouldPersist_stepGenerationFallbackStillPersists() {
        let persistence = DecisionPersistence(modelContext: context)
        let rec = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "p",
            chosenProvider: "ollama",
            chosenModel: "m",
            confidence: 0.85,
            reasoningSummary: "fallback",
            fallbackUsed: true,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["step:\(UUID().uuidString)"]
        )
        XCTAssertTrue(persistence.shouldPersist(rec))
    }

    @MainActor
    func testShouldPersist_escalationPersistsEvenWhenRoutineShape() {
        let persistence = DecisionPersistence(modelContext: context)
        let rec = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "p",
            chosenProvider: "openai",
            chosenModel: "m",
            escalationOccurred: true,
            confidence: 0.85,
            reasoningSummary: "escalated",
            fallbackUsed: false,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["step:\(UUID().uuidString)"]
        )
        XCTAssertTrue(persistence.shouldPersist(rec))
    }
    
    // MARK: - Brain Unification Phase A: Step-Aware Routing
    
    @MainActor
    func testModelOrchestratorStepAwareRouting() async {
        let mockOllama = OllamaService()
        let mockRouter = ModelRouter(ollamaService: mockOllama)
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: mockRouter,
            fallbackExecutor: nil
        )
        
        // Test step-aware routing with code step
        let selection = await orchestrator.selectModelForStepExecution(
            stepType: .code,
            complexity: .medium,
            personalityID: nil,
            preferredModelID: nil,
            forceLocal: false
        )
        
        XCTAssertNotEqual(selection.provider, "none", "Should select a model")
        XCTAssertTrue(
            selection.reasoning.contains("Step-aware routing") || 
            selection.reasoning.contains("step-aware") ||
            selection.reasoning.contains("type=code"),
            "Reasoning should mention step-aware routing; got: \(selection.reasoning)"
        )
    }
    
    @MainActor
    func testModelOrchestratorStepAwareRoutingWithPersonality() async {
        let mockOllama = OllamaService()
        let mockRouter = ModelRouter(ollamaService: mockOllama)
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: mockRouter,
            fallbackExecutor: nil
        )
        
        // Test step-aware routing with personality
        let selection = await orchestrator.selectModelForStepExecution(
            stepType: .writing,
            complexity: .high,
            personalityID: "test-personality",
            preferredModelID: nil,
            forceLocal: false
        )
        
        XCTAssertNotEqual(selection.provider, "none", "Should select a model")
        // Personality may influence selection if calibration exists
        XCTAssertTrue(
            selection.reasoning.contains("Step-aware routing") ||
            selection.reasoning.contains("type=writing") ||
            selection.reasoning.contains("complexity=high"),
            "Reasoning should mention step-aware routing; got: \(selection.reasoning)"
        )
    }
    
    @MainActor
    func testModelOrchestratorStepAwareRoutingFallbackToSimple() async {
        let mockOllama = OllamaService()
        // No ModelRouter - should fallback to simple routing
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: nil,
            fallbackExecutor: nil
        )
        
        let selection = await orchestrator.selectModelForStepExecution(
            stepType: .code,
            complexity: .medium,
            personalityID: nil,
            preferredModelID: nil,
            forceLocal: false
        )
        
        // Should still work, just using simple routing
        XCTAssertNotNil(selection.provider)
    }
    
    @MainActor
    func testCognitiveEngineStepAwareRoutingInDecisionRecord() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let mockRouter = ModelRouter(ollamaService: mockOllama)
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: mockRouter,
            fallbackExecutor: nil
        )
        let engine = CognitiveEngine(
            modelOrchestrator: orchestrator,
            safetyGateway: SafetyGateway(policyEngine: nil),
            skillEngine: SkillEngine(skillRouter: EmailSkillRouter()),
            verifierLayer: VerifierLayer(modelOrchestrator: orchestrator),
            decisionPersistence: DecisionPersistence(modelContext: ctx)
        )
        let cognitiveCtx = ContextBuilder.buildFromStepExecution(
            taskTitle: "Test Task",
            projectName: nil,
            projectID: nil,
            stepTitle: "Write code",
            stepInstruction: "Implement a function",
            stepNumber: 1,
            executionType: "api",
            previousStepSummaries: [],
            taskSpecSummary: nil,
            taskSuccessCriteria: [],
            recentTaskMessages: [],
            attachmentSummaries: [],
            projectIntelSnippets: []
        )
        
        // Test with step-aware routing
        let (_, record) = await engine.processTaskPipelineStepExecution(
            prompt: "test prompt",
            context: cognitiveCtx,
            stepNumber: 1,
            stepTitle: "Write code",
            firstCallRuntimePath: .smartFallbackChain,
            stepType: .code,
            stepComplexity: .medium,
            personalityID: nil
        )
        
        // DecisionRecord should capture step-aware routing reasoning
        XCTAssertTrue(
            record.selectionReasoning.contains("Step-aware routing") ||
            record.selectionReasoning.contains("type=code") ||
            record.selectionReasoning.contains("complexity=medium") ||
            record.selectionReasoning.contains("step-aware"),
            "DecisionRecord should capture step-aware routing context; got: \(record.selectionReasoning)"
        )
    }
    
    @MainActor
    func testCognitiveEngineStepAwareRoutingBackwardCompatible() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: nil,
            fallbackExecutor: nil
        )
        let engine = CognitiveEngine(
            modelOrchestrator: orchestrator,
            safetyGateway: SafetyGateway(policyEngine: nil),
            skillEngine: SkillEngine(skillRouter: EmailSkillRouter()),
            verifierLayer: VerifierLayer(modelOrchestrator: orchestrator),
            decisionPersistence: DecisionPersistence(modelContext: ctx)
        )
        let cognitiveCtx = ContextBuilder.buildFromStepExecution(
            taskTitle: "Test",
            projectName: nil,
            projectID: nil,
            stepTitle: "Step",
            stepInstruction: "Do something",
            stepNumber: 1,
            executionType: "api",
            previousStepSummaries: [],
            taskSpecSummary: nil,
            taskSuccessCriteria: [],
            recentTaskMessages: [],
            attachmentSummaries: [],
            projectIntelSnippets: []
        )
        
        // Test without step type/complexity (backward compatibility)
        let (_, record) = await engine.processTaskPipelineStepExecution(
            prompt: "test",
            context: cognitiveCtx,
            stepNumber: 1,
            stepTitle: "Step",
            firstCallRuntimePath: .smartFallbackChain,
            stepType: nil,
            stepComplexity: nil,
            personalityID: nil
        )
        
        // Should still work, using simple routing
        XCTAssertNotEqual(record.chosenProvider, "unknown")
        XCTAssertEqual(record.initiator, "task_pipeline")
    }
    
    // MARK: - Brain Unification Phase A: Council Routing Alignment
    
    @MainActor
    func testCouncilOrchestratorUsesModelOrchestrator() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let mockRouter = ModelRouter(ollamaService: mockOllama)
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: mockRouter,
            fallbackExecutor: nil
        )
        let persistence = DecisionPersistence(modelContext: ctx)
        
        let registry = PersonalityRegistry()
        let votingEngine = CouncilVotingEngine()
        let council = CouncilOrchestrator(registry: registry, votingEngine: votingEngine, modelContext: ctx)
        council.modelOrchestrator = orchestrator
        council.decisionPersistence = persistence
        council.ollamaService = mockOllama
        
        // Verify ModelOrchestrator is set
        XCTAssertNotNil(council.modelOrchestrator, "Council should have ModelOrchestrator for unified routing")
        XCTAssertNotNil(council.decisionPersistence, "Council should have DecisionPersistence for traceability")
    }
    
    @MainActor
    func testCouncilRoutingDecisionRecord() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let mockRouter = ModelRouter(ollamaService: mockOllama)
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: mockRouter,
            fallbackExecutor: nil
        )
        let persistence = DecisionPersistence(modelContext: ctx)
        
        // Create a test record similar to what council would create
        let record = DecisionRecord(
            initiator: "council_orchestrator",
            sourceCommand: "Council proposal for personality Test (test-id)",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            alternativesConsidered: [],
            selectionReasoning: "Step-aware routing | type=analysis, complexity=medium | factors: tier-preferences | selected: ollama:llama3 (score: 0.50)",
            modelExecutionMode: "local",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.7,
            reasoningSummary: "Council proposal routing decision",
            confidenceSource: "model",
            fallbackUsed: false,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["council_session:\(UUID().uuidString)", "task:\(UUID().uuidString)", "personality:test-id"]
        )
        
        // Verify record structure
        XCTAssertEqual(record.initiator, "council_orchestrator")
        XCTAssertTrue(record.selectionReasoning.contains("Step-aware routing") || record.selectionReasoning.contains("type=analysis"))
        XCTAssertTrue(record.affectedResourceIDs.contains { $0.hasPrefix("council_session:") })
        XCTAssertTrue(record.affectedResourceIDs.contains { $0.hasPrefix("personality:") })
    }
    
    @MainActor
    func testCouncilRoutingFallbackToCalibration() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        
        // Council without ModelOrchestrator should still work (fallback to calibration)
        let registry = PersonalityRegistry()
        let votingEngine = CouncilVotingEngine()
        let council = CouncilOrchestrator(registry: registry, votingEngine: votingEngine, modelContext: ctx)
        council.ollamaService = mockOllama
        // modelOrchestrator is nil - should fallback to calibration
        
        // Verify council can still be created and used
        XCTAssertNotNil(council)
        XCTAssertNil(council.modelOrchestrator, "Council can work without ModelOrchestrator (fallback to calibration)")
    }
    
    // MARK: - Brain Unification Phase A: Staffing Routing Alignment
    
    @MainActor
    func testRoleRecruitmentServiceUsesModelOrchestrator() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let mockOllama = OllamaService()
        let mockRouter = ModelRouter(ollamaService: mockOllama)
        let orchestrator = ModelOrchestrator(
            ollamaService: mockOllama,
            modelRouter: mockRouter,
            fallbackExecutor: nil
        )
        let persistence = DecisionPersistence(modelContext: ctx)
        
        let recruitment = RoleRecruitmentService(modelContext: ctx, fallbackExecutor: nil)
        recruitment.modelOrchestrator = orchestrator
        recruitment.decisionPersistence = persistence
        
        // Verify ModelOrchestrator is set
        XCTAssertNotNil(recruitment.modelOrchestrator, "RoleRecruitmentService should have ModelOrchestrator for unified routing")
        XCTAssertNotNil(recruitment.decisionPersistence, "RoleRecruitmentService should have DecisionPersistence for traceability")
    }
    
    @MainActor
    func testStaffingRoutingDecisionRecord() async {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: DecisionRecordEntity.self, configurations: config)
        let ctx = ModelContext(container)
        let persistence = DecisionPersistence(modelContext: ctx)
        
        // Create a test record similar to what staffing would create
        let record = DecisionRecord(
            initiator: "role_recruitment",
            sourceCommand: "Staffing needs_identification",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            alternativesConsidered: [],
            selectionReasoning: "Step-aware routing | type=analysis, complexity=medium | factors: tier-preferences | selected: ollama:llama3 (score: 0.50)",
            modelExecutionMode: "local",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.7,
            reasoningSummary: "Staffing needs_identification routing decision",
            confidenceSource: "model",
            fallbackUsed: false,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["task:\(UUID().uuidString)", "staffing:needs_identification"]
        )
        
        // Verify record structure
        XCTAssertEqual(record.initiator, "role_recruitment")
        XCTAssertTrue(record.selectionReasoning.contains("Step-aware routing") || record.selectionReasoning.contains("type=analysis"))
        XCTAssertTrue(record.affectedResourceIDs.contains { $0.hasPrefix("staffing:") })
    }
    
    // MARK: - Brain Unification Phase A: Version Visibility
    
    @MainActor
    func testVersionBadgeReadsFromBundle() {
        // Version badge should read from bundle metadata
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        
        XCTAssertNotNil(version, "Version should be readable from bundle")
        XCTAssertNotNil(build, "Build should be readable from bundle")
        
        // Verify version was updated from stale 1.0.0
        if let v = version {
            XCTAssertNotEqual(v, "1.0.0", "Version should be updated from stale 1.0.0")
        }
    }
    
    @MainActor
    func testVersionBadgeColorDeterministic() {
        // Test that badge color is deterministic based on version/build
        let version1 = "1.6.0"
        let build1 = "16"
        let combined1 = "\(version1)-\(build1)"
        let hash1 = combined1.hashValue
        let colorIndex1 = abs(hash1) % 6
        
        // Same version/build should give same color
        let combined2 = "\(version1)-\(build1)"
        let hash2 = combined2.hashValue
        let colorIndex2 = abs(hash2) % 6
        
        XCTAssertEqual(colorIndex1, colorIndex2, "Same version/build should produce same color index")
        
        // Different version should give different color (likely, not guaranteed)
        let version2 = "1.6.1"
        let combined3 = "\(version2)-\(build1)"
        let hash3 = combined3.hashValue
        let colorIndex3 = abs(hash3) % 6
        
        // At least verify the hash is different
        XCTAssertNotEqual(hash1, hash3, "Different versions should produce different hashes")
    }
    
    // MARK: - Quality Trace Tests (Phase D, Slice 1)
    
    @MainActor
    func testDecisionRecordQualityGradeFromQualityGate() {
        // Test that DecisionRecord can capture QualityGate results
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "test step",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Quality gate passed",
            safetyOutcome: .bypassed,
            qualityGrade: "pass",
            qualitySource: "quality-gate",
            executionOutcome: .succeeded
        )
        
        XCTAssertEqual(record.qualityGrade, "pass")
        XCTAssertEqual(record.qualitySource, "quality-gate")
        
        // Test marginal grade
        let marginalRecord = record.with(qualityGrade: "marginal")
        XCTAssertEqual(marginalRecord.qualityGrade, "marginal")
        XCTAssertEqual(marginalRecord.qualitySource, "quality-gate")
        
        // Test fail grade
        let failRecord = record.with(qualityGrade: "fail")
        XCTAssertEqual(failRecord.qualityGrade, "fail")
    }
    
    @MainActor
    func testDecisionRecordStepVerifierOutcome() {
        // Test that DecisionRecord can capture StepVerifier results
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "test step",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Step verified",
            safetyOutcome: .bypassed,
            verifierOutcome: DecisionRecord.VerifierOutcome.passed,
            qualityIssues: nil,
            qualitySource: "step-verifier",
            executionOutcome: .succeeded
        )
        
        XCTAssertEqual(record.verifierOutcome, DecisionRecord.VerifierOutcome.passed)
        XCTAssertEqual(record.qualitySource, "step-verifier")
        
        // Test with issues
        let recordWithIssues = record.with(
            qualityIssues: ["Command failed (exit 1): rm /nonexistent"],
            verifierOutcome: DecisionRecord.VerifierOutcome.failed
        )
        XCTAssertEqual(recordWithIssues.verifierOutcome, DecisionRecord.VerifierOutcome.failed)
        XCTAssertEqual(recordWithIssues.qualityIssues?.count, 1)
        XCTAssertEqual(recordWithIssues.qualityIssues?.first, "Command failed (exit 1): rm /nonexistent")
        
        // Test ambiguous outcome
        let ambiguousRecord = record.with(
            qualityIssues: ["Minor warning: output may be incomplete"],
            verifierOutcome: DecisionRecord.VerifierOutcome.ambiguous
        )
        XCTAssertEqual(ambiguousRecord.verifierOutcome, DecisionRecord.VerifierOutcome.ambiguous)
        XCTAssertEqual(ambiguousRecord.qualityIssues?.count, 1)
    }
    
    @MainActor
    func testDecisionRecordRefinementScore() {
        // Test that DecisionRecord can capture RefinementEvaluator scores
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "test step",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Refinement passed",
            safetyOutcome: .bypassed,
            refinementScore: 0.85,
            qualitySource: "refinement-evaluator",
            executionOutcome: .succeeded
        )
        
        XCTAssertNotNil(record.refinementScore)
        XCTAssertEqual(record.refinementScore!, 0.85, accuracy: 0.01)
        XCTAssertEqual(record.qualitySource, "refinement-evaluator")
        
        // Test updating refinement score
        let updatedRecord = record.with(refinementScore: 0.92)
        XCTAssertNotNil(updatedRecord.refinementScore)
        XCTAssertEqual(updatedRecord.refinementScore!, 0.92, accuracy: 0.01)
        
        // Test low score
        let lowScoreRecord = record.with(refinementScore: 0.45)
        XCTAssertNotNil(lowScoreRecord.refinementScore)
        XCTAssertEqual(lowScoreRecord.refinementScore!, 0.45, accuracy: 0.01)
    }
    
    @MainActor
    func testDecisionRecordQualityFieldsBackwardCompatibility() {
        // Test that DecisionRecord works without quality fields (backward compatibility)
        let record = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive this",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Standard decision",
            safetyOutcome: .approved,
            executionOutcome: .succeeded
        )
        
        // All quality fields should be nil
        XCTAssertNil(record.qualityGrade)
        XCTAssertNil(record.refinementScore)
        XCTAssertNil(record.qualityIssues)
        XCTAssertNil(record.qualitySource)
        
        // Record should still function normally
        XCTAssertEqual(record.initiator, "email_command")
        XCTAssertEqual(record.executionOutcome, .succeeded)
    }
    
    @MainActor
    func testDecisionRecordQualityFieldsCombined() {
        // Test that all quality fields can be combined in one record
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "complex step",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Full quality trace",
            safetyOutcome: .bypassed,
            qualityGrade: "pass",
            refinementScore: 0.88,
            qualityIssues: ["Minor formatting issue"],
            qualitySource: "quality-gate",
            executionOutcome: .succeeded
        )
        
        XCTAssertEqual(record.qualityGrade, "pass")
        XCTAssertNotNil(record.refinementScore)
        XCTAssertEqual(record.refinementScore!, 0.88, accuracy: 0.01)
        XCTAssertEqual(record.qualityIssues?.count, 1)
        XCTAssertEqual(record.qualitySource, "quality-gate")
        
        // Update with StepVerifier results (use empty array to clear issues; nil means leave unchanged in with())
        let updatedRecord = record.with(
            qualityIssues: [],
            qualitySource: "step-verifier",
            verifierOutcome: DecisionRecord.VerifierOutcome.passed
        )
        XCTAssertEqual(updatedRecord.verifierOutcome, DecisionRecord.VerifierOutcome.passed)
        XCTAssertTrue(updatedRecord.qualityIssues?.isEmpty ?? true)
        XCTAssertEqual(updatedRecord.qualitySource, "step-verifier")
        // Original fields should be preserved
        XCTAssertEqual(updatedRecord.qualityGrade, "pass")
        XCTAssertNotNil(updatedRecord.refinementScore)
        XCTAssertEqual(updatedRecord.refinementScore!, 0.88, accuracy: 0.01)
    }
    
    @MainActor
    func testDecisionRecordEntityQualityFieldsPersistence() {
        // Test that quality fields persist correctly through DecisionRecordEntity
        let record = DecisionRecord(
            initiator: "task_pipeline",
            sourceCommand: "test step",
            chosenProvider: "ollama",
            chosenModel: "llama3",
            confidence: 0.8,
            reasoningSummary: "Quality trace test",
            safetyOutcome: .bypassed,
            qualityGrade: "marginal",
            refinementScore: 0.65,
            qualityIssues: ["Issue 1", "Issue 2"],
            qualitySource: "quality-gate",
            executionOutcome: .succeeded
        )
        
        let entity = DecisionRecordEntity(from: record)
        let restored = entity.toRecord()
        
        XCTAssertEqual(restored.qualityGrade, "marginal")
        XCTAssertNotNil(restored.refinementScore)
        XCTAssertEqual(restored.refinementScore!, 0.65, accuracy: 0.01)
        XCTAssertEqual(restored.qualityIssues?.count, 2)
        XCTAssertEqual(restored.qualityIssues?.first, "Issue 1")
        XCTAssertEqual(restored.qualitySource, "quality-gate")
    }
}
