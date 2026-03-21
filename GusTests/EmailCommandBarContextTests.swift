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
}
