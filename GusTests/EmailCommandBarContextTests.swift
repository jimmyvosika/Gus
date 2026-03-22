// GusTests/EmailCommandBarContextTests.swift
import XCTest
import SwiftData
@testable import Gus

@MainActor
final class EmailCommandBarContextTests: XCTestCase {

    private func makeViewModelWithMessageSchema() throws -> (EmailCommandBarViewModel, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: EmailActionRecord.self, EmailFilterRule.self, WorkItem.self, EmailMessage.self,
            configurations: config
        )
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

    func testApplyListSelectionContext_listCapTruncatesVisibleEmails() throws {
        let (vm, ctx) = try makeViewModelWithMessageSchema()
        let aid = UUID()
        var rows: [EmailMessage] = []
        for i in 0..<250 {
            let m = EmailMessage(providerMessageID: "id-\(i)", accountID: aid)
            m.fromName = "S\(i)"
            m.subject = "Sub \(i)"
            ctx.insert(m)
            rows.append(m)
        }
        try ctx.save()

        vm.applyListSelectionContext(messages: rows, selectedIDs: [], listMayHaveMore: false)
        XCTAssertEqual(vm.visibleEmails.count, EmailCommandBarViewModel.maxCommandContextEmails)
        XCTAssertEqual(vm.multiSelectMessageCount, 0)
        XCTAssertTrue(vm.commandScopeFootnote.contains("250"))
    }

    func testApplyListSelectionContext_multiSelectUsesAllWhenUnderCap() throws {
        let (vm, ctx) = try makeViewModelWithMessageSchema()
        let aid = UUID()
        var rows: [EmailMessage] = []
        for i in 0..<5 {
            let m = EmailMessage(providerMessageID: "id-\(i)", accountID: aid)
            ctx.insert(m)
            rows.append(m)
        }
        try ctx.save()

        let two = Set([rows[0].id, rows[3].id])
        vm.applyListSelectionContext(messages: rows, selectedIDs: two, listMayHaveMore: false)
        XCTAssertEqual(vm.visibleEmails.count, 2)
        XCTAssertEqual(vm.multiSelectMessageCount, 2)
        XCTAssertTrue(vm.commandScopeFootnote.contains("2 selected"))
    }

    func testApplyListSelectionContext_loadMoreMentionedWhenMayHaveMore() throws {
        let (vm, _) = try makeViewModelWithMessageSchema()
        vm.applyListSelectionContext(messages: [], selectedIDs: [], listMayHaveMore: true)
        XCTAssertTrue(vm.commandScopeFootnote.contains("Load more"))
    }

    // MARK: - Slice 2: Scope Clarity — Precedence and Truthful Copy

    func testScopeSummary_multiSelectTakesPrecedence_overActiveMessage() throws {
        let (vm, ctx) = try makeViewModelWithMessageSchema()
        let aid = UUID()
        var rows: [EmailMessage] = []
        for i in 0..<5 {
            let m = EmailMessage(providerMessageID: "id-\(i)", accountID: aid)
            m.fromName = "Sender\(i)"
            m.subject = "Sub\(i)"
            ctx.insert(m)
            rows.append(m)
        }
        try ctx.save()

        vm.selectedEmailID = rows[0].providerMessageID
        vm.selectedEmailSender = rows[0].fromName
        vm.selectedEmailSubject = rows[0].subject

        let twoSelected = Set([rows[1].id, rows[2].id])
        vm.applyListSelectionContext(messages: rows, selectedIDs: twoSelected, listMayHaveMore: false)

        XCTAssertTrue(vm.commandScopeSummary.contains("2 selected"),
                      "Multi-select must take precedence in scope summary; got: \(vm.commandScopeSummary)")
        XCTAssertTrue(vm.commandScopeDetail.lowercased().contains("overrides"),
                      "Detail should explain selection overrides active message; got: \(vm.commandScopeDetail)")
    }

    func testScopeSummary_activeMessageShown_whenNoMultiSelect() throws {
        let (vm, ctx) = try makeViewModelWithMessageSchema()
        let aid = UUID()
        let m = EmailMessage(providerMessageID: "id-active", accountID: aid)
        m.fromName = "Alice"
        m.subject = "Hello World"
        ctx.insert(m)
        try ctx.save()

        vm.selectedEmailID = m.providerMessageID
        vm.selectedEmailSender = "Alice"
        vm.selectedEmailSubject = "Hello World"
        vm.applyListSelectionContext(messages: [m], selectedIDs: [], listMayHaveMore: false)

        XCTAssertTrue(vm.commandScopeSummary.contains("Alice"),
                      "Scope summary must reference active sender; got: \(vm.commandScopeSummary)")
        XCTAssertTrue(vm.commandScopeSummary.contains("Hello World"),
                      "Scope summary must reference active subject; got: \(vm.commandScopeSummary)")
        XCTAssertTrue(vm.commandScopeDetail.lowercased().contains("active message"),
                      "Detail must mention active message context; got: \(vm.commandScopeDetail)")
    }

    func testScopeSummary_fallsBackToListContext_whenNothingSelected() throws {
        let (vm, _) = try makeViewModelWithMessageSchema()
        vm.currentFolderName = "Inbox"
        vm.currentFolderCount = 42
        vm.selectedEmailID = nil
        vm.selectedEmailSender = nil
        vm.selectedEmailSubject = nil
        vm.applyListSelectionContext(messages: [], selectedIDs: [], listMayHaveMore: false)

        XCTAssertTrue(vm.commandScopeSummary.contains("Inbox"),
                      "Scope summary must show folder; got: \(vm.commandScopeSummary)")
        XCTAssertTrue(vm.commandScopeSummary.contains("42"),
                      "Scope summary must show message count; got: \(vm.commandScopeSummary)")
    }

    func testScopeSummary_longSenderTruncated() throws {
        let (vm, ctx) = try makeViewModelWithMessageSchema()
        let aid = UUID()
        let m = EmailMessage(providerMessageID: "id-long", accountID: aid)
        let longSender = String(repeating: "A", count: 60)
        m.fromName = longSender
        m.subject = "Short"
        ctx.insert(m)
        try ctx.save()

        vm.selectedEmailSender = longSender
        vm.selectedEmailSubject = "Short"
        vm.applyListSelectionContext(messages: [m], selectedIDs: [], listMayHaveMore: false)

        XCTAssertTrue(vm.commandScopeSummary.contains("…"),
                      "Long sender name must be truncated with ellipsis; got: \(vm.commandScopeSummary)")
        XCTAssertTrue(vm.commandScopeSummary.count < 80,
                      "Scope summary must be reasonably short; got \(vm.commandScopeSummary.count) chars")
    }

    func testScopePresentation_recomputedOnEveryListContextUpdate() throws {
        let (vm, ctx) = try makeViewModelWithMessageSchema()
        let aid = UUID()
        var rows: [EmailMessage] = []
        for i in 0..<3 {
            let m = EmailMessage(providerMessageID: "id-\(i)", accountID: aid)
            m.fromName = "S\(i)"
            ctx.insert(m)
            rows.append(m)
        }
        try ctx.save()

        vm.selectedEmailSender = "S0"
        vm.applyListSelectionContext(messages: rows, selectedIDs: [], listMayHaveMore: false)
        XCTAssertTrue(vm.commandScopeSummary.contains("S0"), "Initially active sender shown")

        let selected = Set([rows[1].id, rows[2].id])
        vm.applyListSelectionContext(messages: rows, selectedIDs: selected, listMayHaveMore: false)
        XCTAssertTrue(vm.commandScopeSummary.contains("2 selected"),
                      "After multi-select, scope must update to show selection count")
    }

    // MARK: - Slice 2: Affected Provider Message IDs Tracking

    func testAffectedProviderMessageIDs_initiallyEmpty() throws {
        let (vm, _) = try makeViewModelWithMessageSchema()
        XCTAssertTrue(vm.lastAffectedProviderMessageIDs.isEmpty,
                      "Affected IDs should start empty")
    }
}
