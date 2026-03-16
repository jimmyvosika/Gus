import XCTest
@testable import Gus

final class EmailNormalizerTests: XCTestCase {

    // MARK: - Auth Header Parsing

    func testParseAuthenticationResults_allPass() {
        let header = "mx.google.com; dkim=pass header.d=example.com; spf=pass smtp.mailfrom=example.com; dmarc=pass"
        let result = EmailNormalizer.parseAuthResults(header)
        XCTAssertEqual(result.spf, .pass)
        XCTAssertEqual(result.dkim, .pass)
        XCTAssertEqual(result.dmarc, .pass)
    }

    func testParseAuthenticationResults_mixed() {
        let header = "server; spf=fail; dkim=pass; dmarc=fail"
        let result = EmailNormalizer.parseAuthResults(header)
        XCTAssertEqual(result.spf, .fail)
        XCTAssertEqual(result.dkim, .pass)
        XCTAssertEqual(result.dmarc, .fail)
    }

    func testParseAuthenticationResults_missing() {
        let result = EmailNormalizer.parseAuthResults("")
        XCTAssertEqual(result.spf, .unknown)
        XCTAssertEqual(result.dkim, .unknown)
        XCTAssertEqual(result.dmarc, .unknown)
    }

    func testParseAuthenticationResults_neutral() {
        let header = "server; spf=neutral; dkim=none; dmarc=none"
        let result = EmailNormalizer.parseAuthResults(header)
        XCTAssertEqual(result.spf, .neutral)
        XCTAssertEqual(result.dkim, .none)
        XCTAssertEqual(result.dmarc, .none)
    }

    // MARK: - URL Extraction

    func testExtractURLsFromHTML() {
        let html = """
        <a href="https://example.com/login">Click here</a>
        <a href="http://192.168.1.1/phish">Verify</a>
        """
        let urls = EmailNormalizer.extractURLs(html: html, plainText: "")
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls[0].domain, "example.com")
        XCTAssertEqual(urls[0].displayText, "Click here")
        XCTAssertTrue(urls[1].containsIP)
    }

    func testExtractURLsFromPlainText() {
        let text = "Visit https://bit.ly/abc123 or https://example.com/page"
        let urls = EmailNormalizer.extractURLs(html: nil, plainText: text)
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls[0].isShortener)
        XCTAssertFalse(urls[1].isShortener)
    }

    func testExtractURLs_deduplication() {
        let html = "<a href=\"https://example.com\">Link</a>"
        let text = "https://example.com"
        let urls = EmailNormalizer.extractURLs(html: html, plainText: text)
        XCTAssertEqual(urls.count, 1)
    }

    func testExtractURLs_punycode() {
        let html = "<a href=\"https://xn--pple-43d.com/login\">Apple</a>"
        let urls = EmailNormalizer.extractURLs(html: html, plainText: "")
        XCTAssertTrue(urls[0].isPunycode)
    }

    func testExtractURLs_loginPath() {
        let html = "<a href=\"https://evil.com/signin?redirect=bank\">Sign In</a>"
        let urls = EmailNormalizer.extractURLs(html: html, plainText: "")
        XCTAssertEqual(urls[0].path, "/signin")
    }

    // MARK: - Domain Extraction

    func testExtractDomain() {
        XCTAssertEqual(EmailNormalizer.extractDomain(from: "user@example.com"), "example.com")
        XCTAssertEqual(EmailNormalizer.extractDomain(from: "USER@EXAMPLE.COM"), "example.com")
        XCTAssertNil(EmailNormalizer.extractDomain(from: "invalid"))
    }

    // MARK: - Full Normalization

    func testNormalize() {
        let msg = makeTestMessage(from: "sender@example.com", fromName: "Sender", subject: "Hello")
        let headers: [String: String] = [
            "Authentication-Results": "server; spf=pass; dkim=pass; dmarc=pass",
            "Return-Path": "<sender@example.com>"
        ]
        let normalized = EmailNormalizer.normalize(message: msg, rawHeaders: headers)
        XCTAssertEqual(normalized.fromDomain, "example.com")
        XCTAssertEqual(normalized.spfResult, .pass)
        XCTAssertEqual(normalized.returnPathDomain, "example.com")
    }

    // MARK: - Helpers

    private func makeTestMessage(from: String, fromName: String, subject: String) -> EmailMessage {
        let msg = EmailMessage(providerMessageID: "test", accountID: UUID())
        msg.fromAddress = from
        msg.fromName = fromName
        msg.subject = subject
        msg.bodyText = ""
        msg.bodyHTML = ""
        return msg
    }
}
