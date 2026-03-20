import XCTest
@testable import Gus

final class ComposeBodyExtractorTests: XCTestCase {

    func testExtractPlainTextFromAttributedString() {
        let attrString = NSAttributedString(string: "Hello, this is a test email.")
        let result = ComposeBodyExtractor.extract(from: attrString, sessionID: UUID(), stagingService: ComposeStagingService())
        XCTAssertEqual(result.bodyText, "Hello, this is a test email.")
        XCTAssertTrue(result.bodyHTML.contains("Hello, this is a test email."))
        XCTAssertTrue(result.inlineImages.isEmpty)
    }

    func testExtractPreservesNewlines() {
        let attrString = NSAttributedString(string: "Line 1\nLine 2\nLine 3")
        let result = ComposeBodyExtractor.extract(from: attrString, sessionID: UUID(), stagingService: ComposeStagingService())
        XCTAssertTrue(result.bodyText.contains("Line 1"))
        XCTAssertTrue(result.bodyText.contains("Line 2"))
        XCTAssertTrue(result.bodyHTML.contains("<br>"))
    }

    func testExtractEscapesHTMLEntities() {
        let attrString = NSAttributedString(string: "if x < 5 && y > 3")
        let result = ComposeBodyExtractor.extract(from: attrString, sessionID: UUID(), stagingService: ComposeStagingService())
        XCTAssertTrue(result.bodyHTML.contains("&lt;"))
        XCTAssertTrue(result.bodyHTML.contains("&amp;"))
        XCTAssertTrue(result.bodyHTML.contains("&gt;"))
        XCTAssertEqual(result.bodyText, "if x < 5 && y > 3")
    }

    func testExtractEmptyString() {
        let attrString = NSAttributedString(string: "")
        let result = ComposeBodyExtractor.extract(from: attrString, sessionID: UUID(), stagingService: ComposeStagingService())
        XCTAssertEqual(result.bodyText, "")
        XCTAssertTrue(result.inlineImages.isEmpty)
    }
}
