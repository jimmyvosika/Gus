// GusTests/EmailCommandInterpreterTests.swift
import XCTest
@testable import Gus

final class EmailCommandInterpreterTests: XCTestCase {

    // Test the JSON parsing logic directly — no OllamaService call needed
    func testParsesBulkActionJSON() throws {
        let json = """
        [
          {"intent":"bulkAction","emailIDs":["id1","id2"],"action":"moveToFolder","folder":"Archive","excludeIDs":[]},
          {"intent":"keepEmail","emailID":"id3","preference":"alwaysInbox"}
        ]
        """
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        XCTAssertEqual(intents.count, 2)
        if case .bulkAction(let ids, let action, _) = intents[0] {
            XCTAssertEqual(ids, ["id1", "id2"])
            if case .moveToFolder(let name) = action {
                XCTAssertEqual(name, "Archive")
            } else { XCTFail("Expected moveToFolder") }
        } else { XCTFail("Expected bulkAction") }
        if case .keepEmail(let id, let pref) = intents[1] {
            XCTAssertEqual(id, "id3")
            if case .alwaysInbox = pref { } else { XCTFail("Expected alwaysInbox") }
        } else { XCTFail("Expected keepEmail") }
    }

    func testParsesSearchJSON() throws {
        let json = #"[{"intent":"search","query":"email from Emily with company documents"}]"#
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        XCTAssertEqual(intents.count, 1)
        if case .search(let q) = intents[0] {
            XCTAssertTrue(q.contains("Emily"))
        } else { XCTFail("Expected search") }
    }

    func testParsesHistoryQueryJSON() throws {
        let json = #"[{"intent":"historyQuery","filter":"amazon sign-in"}]"#
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        if case .historyQuery(let filter) = intents[0] {
            XCTAssertEqual(filter, "amazon sign-in")
        } else { XCTFail("Expected historyQuery") }
    }

    func testFallbackToClarifyOnBadJSON() {
        let intents = EmailCommandInterpreter.parseIntents(from: "not json at all")
        XCTAssertEqual(intents.count, 1)
        if case .clarify(let q, _) = intents[0] {
            XCTAssertFalse(q.isEmpty)
        } else { XCTFail("Expected clarify fallback") }
    }

    func testStripsMarkdownFences() {
        let json = """
        ```json
        [{"intent":"search","query":"test"}]
        ```
        """
        let intents = EmailCommandInterpreter.parseIntents(from: json)
        XCTAssertEqual(intents.count, 1)
        if case .search = intents[0] { } else { XCTFail("Expected search after stripping fences") }
    }

    func testBuildSystemPromptContainsFolder() {
        let ctx = EmailCommandContext(
            folderName: "Newsletters",
            folderEmailCount: 22,
            selectedEmailID: nil,
            selectedEmailSender: nil,
            selectedEmailSubject: nil,
            visibleEmails: [],
            recentLedgerEntries: []
        )
        let prompt = EmailCommandInterpreter.buildSystemPrompt(context: ctx)
        XCTAssertTrue(prompt.contains("Newsletters"))
        XCTAssertTrue(prompt.contains("22"))
    }
}
