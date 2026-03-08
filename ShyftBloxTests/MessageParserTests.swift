import XCTest
@testable import ShyftBlox

final class MessageParserTests: XCTestCase {
    let parser = MessageParser()

    // MARK: - Status Queries

    func testStatusQueryGlobal() {
        let result = parser.parse("status")
        if case .statusQuery(let projectName) = result.type {
            XCTAssertNil(projectName)
        } else {
            XCTFail("Expected statusQuery")
        }
    }

    func testStatusQueryWithProject() {
        let result = parser.parse("status ShyftBlox")
        if case .statusQuery(let projectName) = result.type {
            XCTAssertEqual(projectName, "ShyftBlox")
        } else {
            XCTFail("Expected statusQuery")
        }
    }

    func testStatusQueryCaseInsensitive() {
        let result = parser.parse("Status")
        if case .statusQuery = result.type {
            // pass
        } else {
            XCTFail("Expected statusQuery")
        }
    }

    // MARK: - Task Add (Simple)

    func testAddSimpleTask() {
        let result = parser.parse("add Fix login bug to ShyftBlox")
        if case .taskAdd(let title, let projectName, let recurring, let estimatedMinutes, let isAITask) = result.type {
            XCTAssertEqual(title, "Fix login bug")
            XCTAssertEqual(projectName, "ShyftBlox")
            XCTAssertNil(recurring)
            XCTAssertNil(estimatedMinutes)
            XCTAssertFalse(isAITask)
        } else {
            XCTFail("Expected taskAdd, got \(result.type)")
        }
    }

    // MARK: - Task Add with Duration

    func testAddTaskWithMinutes() {
        let result = parser.parse("add Review PRs to ShyftBlox 30m")
        if case .taskAdd(let title, let projectName, _, let estimatedMinutes, _) = result.type {
            XCTAssertEqual(title, "Review PRs")
            XCTAssertEqual(projectName, "ShyftBlox")
            XCTAssertEqual(estimatedMinutes, 30)
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    func testAddTaskWithHours() {
        let result = parser.parse("add Deep work session to Research 2h")
        if case .taskAdd(let title, let projectName, _, let estimatedMinutes, _) = result.type {
            XCTAssertEqual(title, "Deep work session")
            XCTAssertEqual(projectName, "Research")
            XCTAssertEqual(estimatedMinutes, 120)
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    // MARK: - Task Add with Recurring

    func testAddRecurringTask() {
        let result = parser.parse("add Review PRs to ShyftBlox, every Thursday 30m")
        if case .taskAdd(let title, let projectName, let recurring, let estimatedMinutes, _) = result.type {
            XCTAssertEqual(title, "Review PRs")
            XCTAssertEqual(projectName, "ShyftBlox")
            XCTAssertEqual(recurring, "Thursday")
            XCTAssertEqual(estimatedMinutes, 30)
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    func testAddRecurringWeekly() {
        let result = parser.parse("add Standup to Engineering, every Monday")
        if case .taskAdd(let title, let projectName, let recurring, _, _) = result.type {
            XCTAssertEqual(title, "Standup")
            XCTAssertEqual(projectName, "Engineering")
            XCTAssertEqual(recurring, "Monday")
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    // MARK: - Task Add with AI Flag

    func testAddAITask() {
        let result = parser.parse("add Summarize docs to Research, every Thursday 30m, AI task")
        if case .taskAdd(let title, let projectName, let recurring, let estimatedMinutes, let isAITask) = result.type {
            XCTAssertEqual(title, "Summarize docs")
            XCTAssertEqual(projectName, "Research")
            XCTAssertEqual(recurring, "Thursday")
            XCTAssertEqual(estimatedMinutes, 30)
            XCTAssertTrue(isAITask)
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    func testAddAITaskSimple() {
        let result = parser.parse("add Generate report to Analytics, AI task")
        if case .taskAdd(let title, let projectName, _, _, let isAITask) = result.type {
            XCTAssertEqual(title, "Generate report")
            XCTAssertEqual(projectName, "Analytics")
            XCTAssertTrue(isAITask)
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    // MARK: - Unknown Commands

    func testUnknownCommand() {
        let result = parser.parse("hello world")
        if case .unknown = result.type {
            // pass
        } else {
            XCTFail("Expected unknown")
        }
    }

    func testAddWithoutProject() {
        let result = parser.parse("add something without target")
        if case .unknown = result.type {
            // pass — no "to" separator found
        } else {
            XCTFail("Expected unknown for add without 'to'")
        }
    }

    // MARK: - Edge Cases

    func testEmptyInput() {
        let result = parser.parse("")
        if case .unknown = result.type {
            // pass
        } else {
            XCTFail("Expected unknown")
        }
    }

    func testWhitespaceHandling() {
        let result = parser.parse("  add  Clean up code  to  ShyftBlox  ")
        if case .taskAdd(let title, let projectName, _, _, _) = result.type {
            XCTAssertEqual(title, "Clean up code")
            XCTAssertEqual(projectName, "ShyftBlox")
        } else {
            XCTFail("Expected taskAdd")
        }
    }

    func testRawTextPreserved() {
        let input = "add Test to Project"
        let result = parser.parse(input)
        XCTAssertEqual(result.rawText, input)
    }
}
