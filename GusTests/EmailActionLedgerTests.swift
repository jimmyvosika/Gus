// GusTests/EmailActionLedgerTests.swift
import XCTest
import SwiftData
@testable import Gus

final class EmailActionLedgerTests: XCTestCase {

    @MainActor
    private func makeLedger() throws -> (EmailActionLedger, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, configurations: config)
        let ctx = ModelContext(container)
        return (EmailActionLedger(modelContext: ctx), ctx)
    }

    @MainActor
    func testRecordStoresEntry() throws {
        let (ledger, ctx) = try makeLedger()
        let result = EmailActionResult(
            actionType: "bulkMove",
            affectedEmailIDs: ["msg1", "msg2"],
            originalFolderID: "inbox-folder-id",
            summary: "Moved 2 to Archive",
            canUndo: true,
            ruleID: nil,
            taskID: nil
        )
        ledger.record(result, triggerDescription: "move these to archive", modelID: "llama3.1:8b", folderContext: "Inbox")

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].actionType, "bulkMove")
        XCTAssertEqual(fetched[0].affectedEmailIDs, ["msg1", "msg2"])
        XCTAssertEqual(fetched[0].summary, "Moved 2 to Archive")
        XCTAssertTrue(fetched[0].canUndo)
        XCTAssertNotNil(fetched[0].undoDeadline)
    }

    @MainActor
    func testQueryByKeyword() throws {
        let (ledger, _) = try makeLedger()
        let result1 = EmailActionResult(actionType: "bulkMove", affectedEmailIDs: [], originalFolderID: "", summary: "Moved Amazon emails to Junk", canUndo: true, ruleID: nil, taskID: nil)
        let result2 = EmailActionResult(actionType: "createRule", affectedEmailIDs: [], originalFolderID: "", summary: "Created rule for newsletters", canUndo: true, ruleID: UUID(), taskID: nil)
        ledger.record(result1, triggerDescription: "delete amazon sign-in", modelID: "llama3.1:8b", folderContext: "Inbox")
        ledger.record(result2, triggerDescription: "archive newsletters", modelID: "llama3.1:8b", folderContext: "Inbox")

        let results = ledger.query(containing: "amazon")
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].triggerDescription.lowercased().contains("amazon"))
    }

    @MainActor
    func testCanUndoWithinWindow() throws {
        let (ledger, _) = try makeLedger()
        let result = EmailActionResult(actionType: "bulkMove", affectedEmailIDs: ["id1"], originalFolderID: "inbox", summary: "Moved 1", canUndo: true, ruleID: nil, taskID: nil)
        ledger.record(result, triggerDescription: "move it", modelID: "llama3.1:8b", folderContext: "Inbox")
        let entries = ledger.recentEntries(limit: 1)
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(ledger.canUndo(recordID: entries[0].id))
    }

    @MainActor
    func testMarkUndonePreventsFurtherUndo() throws {
        let (ledger, _) = try makeLedger()
        let result = EmailActionResult(actionType: "bulkMove", affectedEmailIDs: ["id1"], originalFolderID: "inbox", summary: "Moved 1", canUndo: true, ruleID: nil, taskID: nil)
        ledger.record(result, triggerDescription: "move it", modelID: "llama3.1:8b", folderContext: "Inbox")
        let entries = ledger.recentEntries(limit: 1)
        let id = entries[0].id
        ledger.markUndone(recordID: id)
        XCTAssertFalse(ledger.canUndo(recordID: id))
    }
}
