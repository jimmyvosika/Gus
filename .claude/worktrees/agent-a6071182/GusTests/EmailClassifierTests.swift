import XCTest
@testable import Gus

final class EmailClassifierTests: XCTestCase {

    // MARK: - Prompt Construction

    func testBuildClassificationPromptSingleEmail() {
        let summaries = [
            EmailClassifier.EmailSummary(
                fromAddress: "newsletter@shop.com",
                subject: "Weekly Deals!",
                snippet: "Check out our latest offers..."
            )
        ]
        let prompt = EmailClassifier.buildClassificationPrompt(emails: summaries)

        XCTAssertTrue(prompt.contains("newsletter@shop.com"))
        XCTAssertTrue(prompt.contains("Weekly Deals!"))
        XCTAssertTrue(prompt.contains("[1]"))
        XCTAssertTrue(prompt.contains("emailType"))
        XCTAssertTrue(prompt.contains("JSON array"))
    }

    func testBuildClassificationPromptMultipleEmails() {
        let summaries = (1...5).map {
            EmailClassifier.EmailSummary(
                fromAddress: "user\($0)@test.com",
                subject: "Subject \($0)",
                snippet: "Snippet \($0)"
            )
        }
        let prompt = EmailClassifier.buildClassificationPrompt(emails: summaries)

        XCTAssertTrue(prompt.contains("[1]"))
        XCTAssertTrue(prompt.contains("[5]"))
        XCTAssertTrue(prompt.contains("user3@test.com"))
    }

    func testBuildClassificationPromptBatchSize() {
        XCTAssertEqual(EmailClassifier.batchSize, 10)
    }

    // MARK: - Response Parsing

    func testParseValidJSON() {
        let json = """
        [
            {"emailType": "newsletter", "tone": "casual", "urgency": "none", "isSpam": false, "isOrderConfirmation": false, "hasUnsubscribeLink": true},
            {"emailType": "business", "tone": "formal", "urgency": "high", "isSpam": false, "isOrderConfirmation": false, "hasUnsubscribeLink": false}
        ]
        """
        let results = EmailClassifier.parseClassificationResponse(json)

        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].emailType, .newsletter)
        XCTAssertEqual(results[0].tone, .casual)
        XCTAssertEqual(results[0].urgency, EmailUrgency.none)
        XCTAssertFalse(results[0].isSpam)
        XCTAssertTrue(results[0].hasUnsubscribeLink)

        XCTAssertEqual(results[1].emailType, .business)
        XCTAssertEqual(results[1].tone, .formal)
        XCTAssertEqual(results[1].urgency, .high)
    }

    func testParseWithMarkdownFences() {
        let json = """
        ```json
        [{"emailType": "personal", "tone": "friendly", "urgency": "low", "isSpam": false, "isOrderConfirmation": false, "hasUnsubscribeLink": false}]
        ```
        """
        let results = EmailClassifier.parseClassificationResponse(json)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].emailType, .personal)
    }

    func testParseWithGenericFences() {
        let json = """
        ```
        [{"emailType": "spam", "tone": "neutral", "urgency": "none", "isSpam": true, "isOrderConfirmation": false, "hasUnsubscribeLink": true}]
        ```
        """
        let results = EmailClassifier.parseClassificationResponse(json)
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].isSpam)
        XCTAssertEqual(results[0].emailType, .spam)
    }

    func testParseOrderConfirmation() {
        let json = """
        [{"emailType": "order", "tone": "formal", "urgency": "medium", "isSpam": false, "isOrderConfirmation": true, "hasUnsubscribeLink": false}]
        """
        let results = EmailClassifier.parseClassificationResponse(json)
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].isOrderConfirmation)
        XCTAssertEqual(results[0].emailType, .order)
    }

    func testParseInvalidJSON() {
        let results = EmailClassifier.parseClassificationResponse("not json at all")
        XCTAssertTrue(results.isEmpty)
    }

    func testParseEmptyArray() {
        let results = EmailClassifier.parseClassificationResponse("[]")
        XCTAssertTrue(results.isEmpty)
    }

    func testParseUnknownEnumValues() {
        let json = """
        [{"emailType": "unknown_type", "tone": "unknown_tone", "urgency": "unknown", "isSpam": false, "isOrderConfirmation": false, "hasUnsubscribeLink": false}]
        """
        let results = EmailClassifier.parseClassificationResponse(json)
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results[0].emailType)
        XCTAssertNil(results[0].tone)
        XCTAssertNil(results[0].urgency)
    }

    func testParseMissingFields() {
        let json = """
        [{"emailType": "personal"}]
        """
        let results = EmailClassifier.parseClassificationResponse(json)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].emailType, .personal)
        XCTAssertNil(results[0].tone)
        XCTAssertFalse(results[0].isSpam)
    }
}
