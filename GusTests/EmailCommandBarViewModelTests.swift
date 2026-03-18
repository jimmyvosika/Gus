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
}
