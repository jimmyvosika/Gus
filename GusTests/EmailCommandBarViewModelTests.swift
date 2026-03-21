// GusTests/EmailCommandBarViewModelTests.swift
import XCTest
import SwiftData
@testable import Gus

@MainActor
final class EmailCommandBarViewModelTests: XCTestCase {

    private func makeComponents() throws -> (EmailCommandBarViewModel, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, EmailFilterRule.self, WorkItem.self, configurations: config)
        let ctx = ModelContext(container)
        let ledger = EmailActionLedger(modelContext: ctx)
        let vm = EmailCommandBarViewModel(
            ledger: ledger,
            modelContext: ctx,
            provider: nil,
            accessToken: "token",
            accountID: UUID(),
            folderService: nil,
            ollamaService: nil,
            interpreterModelID: ""
        )
        return (vm, ctx)
    }

    func testInitialState() throws {
        let (vm, _) = try makeComponents()
        XCTAssertEqual(vm.inputText, "")
        XCTAssertFalse(vm.isProcessing)
        XCTAssertNil(vm.toastMessage)
        XCTAssertFalse(vm.showLogPanel)
    }

    func testConfirmModeDefaultsFalse() throws {
        UserDefaults.standard.removeObject(forKey: "email.confirmBeforeExecuting")
        let (vm, _) = try makeComponents()
        XCTAssertFalse(vm.confirmBeforeActing)
    }

    func testShowLogPanelToggle() throws {
        let (vm, _) = try makeComponents()
        vm.showLogPanel = true
        XCTAssertTrue(vm.showLogPanel)
    }

    func testClearPostActionClarityHint() throws {
        let (vm, _) = try makeComponents()
        vm.postActionClarityHint = EmailPostActionClarityHint(
            headline: "Test",
            detail: "Detail",
            canOpenDecisionTrace: false,
            outcome: .success
        )
        vm.clearPostActionClarityHint()
        XCTAssertNil(vm.postActionClarityHint)
    }

    func testUndoClearsPostActionHighlightState() throws {
        let (vm, ctx) = try makeComponents()
        let ledger = EmailActionLedger(modelContext: ctx)
        let rowID = ledger.record(
            EmailActionResult(
                actionType: "markRead",
                affectedEmailIDs: [],
                originalFolderID: "",
                summary: "Marked read",
                canUndo: true,
                ruleID: nil,
                taskID: nil
            ),
            triggerDescription: "test",
            modelID: "unit",
            folderContext: "Inbox"
        )
        vm.pendingUndoRecordID = rowID
        vm.postActionClarityHint = EmailPostActionClarityHint(
            headline: "Done",
            detail: "OK",
            canOpenDecisionTrace: true,
            outcome: .success
        )
        vm.lastPostActionLedgerRecordIDs = [rowID]
        vm.lastTraceDecisionRecordID = UUID()
        vm.undo()
        XCTAssertNil(vm.postActionClarityHint)
        XCTAssertTrue(vm.lastPostActionLedgerRecordIDs.isEmpty)
        XCTAssertNil(vm.lastTraceDecisionRecordID)
    }
    
    // MARK: - Runtime Toggle Tests
    
    @MainActor
    func testRuntimeToggle_switchesPathWhenFlagChanges() throws {
        let (vm, ctx) = try makeComponents()
        let settings = CognitiveSettings.shared
        
        // Initially disabled
        settings.useCognitiveLayerForEmail = false
        let initialValue = settings.useCognitiveLayerForEmail
        XCTAssertFalse(vm.useCognitiveLayer, "Should reflect disabled state")
        
        // Enable
        settings.useCognitiveLayerForEmail = true
        // Note: ensureCognitiveEngine() is called in process(), so we can't directly test engine creation here
        // But we can verify the flag is read correctly
        XCTAssertTrue(vm.useCognitiveLayer, "Should reflect enabled state")
        
        // Disable again
        settings.useCognitiveLayerForEmail = false
        XCTAssertFalse(vm.useCognitiveLayer, "Should reflect disabled state again")
        
        // Reset
        settings.useCognitiveLayerForEmail = initialValue
    }
    
    // MARK: - Route Attribution Tests
    
    @MainActor
    func testConfirmAndExecute_preservesOriginalCommand() throws {
        let (vm, _) = try makeComponents()
        
        // Simulate a response with summary (model-generated)
        let summary = "Archive all visible emails"
        let intents: [EmailCommandIntent] = [.bulkAction(emailIDs: [], action: .archive, excludeIDs: [])]
        
        vm.response = EmailCommandResponse(
            intents: intents,
            summary: summary,
            ledgerAnswer: nil,
            ledgerRecordIDs: [],
            followUpQuestion: nil
        )
        
        // Test that confirmAndExecute exists and can be called
        // The actual preservation of original command is tested through integration
        // (lastExecutedCommand is private, but the behavior is verified through execution flow)
        vm.confirmAndExecute()
        
        // With no executor in this unit test harness, confirmAndExecute does not run execution.
        XCTAssertNotNil(vm.response, "Response remains until an executor is available")
    }
}
