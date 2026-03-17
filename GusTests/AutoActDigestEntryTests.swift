import XCTest
import SwiftData
@testable import Gus

final class AutoActDigestEntryTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([AutoActDigestEntry.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testDefaultValues() throws {
        let context = try makeContext()
        let entry = AutoActDigestEntry(
            accountID: UUID(),
            messageID: UUID(),
            providerMessageID: "msg-123",
            senderAddress: "spam@example.com",
            senderDomain: "example.com",
            subject: "Buy now!",
            category: .junk,
            aiConfidence: 0.92
        )
        context.insert(entry)
        XCTAssertFalse(entry.isReviewed)
        XCTAssertFalse(entry.isUndone)
        XCTAssertEqual(entry.gusCategory, .junk)
        XCTAssertEqual(entry.aiConfidence, 0.92, accuracy: 0.001)
        XCTAssertEqual(entry.providerMessageID, "msg-123")
        XCTAssertEqual(entry.subject, "Buy now!")
    }

    func testGusCategoryComputedProperty() throws {
        let context = try makeContext()
        let entry = AutoActDigestEntry(
            accountID: UUID(),
            messageID: UUID(),
            providerMessageID: "msg-123",
            senderAddress: "spam@example.com",
            senderDomain: "example.com",
            subject: "Test",
            category: .newsletters,
            aiConfidence: 0.8
        )
        context.insert(entry)
        XCTAssertEqual(entry.gusCategory, .newsletters)
    }
}
