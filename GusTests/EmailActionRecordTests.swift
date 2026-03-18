// GusTests/EmailActionRecordTests.swift
import XCTest
import SwiftData
@testable import Gus

final class EmailActionRecordTests: XCTestCase {

    @MainActor
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailActionRecord.self, configurations: config)
        return container.mainContext
    }

    @MainActor
    func testDefaultValues() throws {
        let ctx = try makeContext()
        let record = EmailActionRecord()
        ctx.insert(record)
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].actionType, "")
        XCTAssertEqual(fetched[0].canUndo, false)
        XCTAssertEqual(fetched[0].undoExecuted, false)
        XCTAssertEqual(fetched[0].affectedEmailIDs, [])
    }

    @MainActor
    func testAffectedEmailIDsRoundTrip() throws {
        let ctx = try makeContext()
        let record = EmailActionRecord()
        record.affectedEmailIDs = ["msg1", "msg2", "msg3"]
        ctx.insert(record)
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertEqual(fetched[0].affectedEmailIDs, ["msg1", "msg2", "msg3"])
    }

    @MainActor
    func testUndoDeadlineStored() throws {
        let ctx = try makeContext()
        let record = EmailActionRecord()
        record.canUndo = true
        let deadline = Date().addingTimeInterval(8)
        record.undoDeadline = deadline
        ctx.insert(record)
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<EmailActionRecord>())
        XCTAssertNotNil(fetched[0].undoDeadline)
        XCTAssertTrue(fetched[0].canUndo)
    }
}
