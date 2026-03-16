import XCTest
@testable import Gus

final class ThreatAIClassifierTests: XCTestCase {

    // MARK: - Prompt Construction

    func testPromptContainsRequiredFields() {
        let email = NormalizedEmail(
            fromName: "Test", fromAddress: "test@example.com", fromDomain: "example.com",
            replyToAddress: nil, replyToDomain: nil, returnPathDomain: "example.com",
            spfResult: .pass, dkimResult: .pass, dmarcResult: .pass,
            subject: "Hello", textBody: "This is a test email body",
            htmlBody: nil, urls: [], attachments: [], isReply: false, threadParticipants: []
        )
        let ruleHits = ["R103"]
        let prompt = ThreatAIClassifier.buildPrompt(normalized: email, ruleHits: ruleHits, senderKnown: true)

        XCTAssertTrue(prompt.contains("example.com"), "Prompt should contain sender domain")
        XCTAssertTrue(prompt.contains("Hello"), "Prompt should contain subject")
        XCTAssertTrue(prompt.contains("test email body"), "Prompt should contain body text")
        XCTAssertTrue(prompt.contains("R103"), "Prompt should contain rule hits")
        XCTAssertTrue(prompt.contains("sender_known"), "Prompt should contain sender familiarity")
    }

    func testPromptTruncatesLongBody() {
        let longBody = String(repeating: "word ", count: 1000)
        let email = NormalizedEmail(
            fromName: "Test", fromAddress: "test@example.com", fromDomain: "example.com",
            replyToAddress: nil, replyToDomain: nil, returnPathDomain: nil,
            spfResult: .unknown, dkimResult: .unknown, dmarcResult: .unknown,
            subject: "Test", textBody: longBody,
            htmlBody: nil, urls: [], attachments: [], isReply: false, threadParticipants: []
        )
        let prompt = ThreatAIClassifier.buildPrompt(normalized: email, ruleHits: [], senderKnown: false)
        XCTAssertLessThan(prompt.count, 4000)
    }

    // MARK: - Response Parsing

    func testParseValidJSON() throws {
        let json = """
        {
            "intent": "newsletter",
            "social_engineering_signals": [],
            "requested_actions": [],
            "claimed_identity": "",
            "confidence_malicious": 0.05,
            "confidence_bulk": 0.9,
            "confidence_personal_legit": 0.05,
            "explanation": "Regular newsletter"
        }
        """
        let result = try ThreatAIClassifier.parseResponse(json)
        XCTAssertEqual(result.intent, .newsletter)
        XCTAssertEqual(result.confidenceBulk, 0.9, accuracy: 0.01)
        XCTAssertEqual(result.confidenceMalicious, 0.05, accuracy: 0.01)
    }

    func testParseMarkdownFencedJSON() throws {
        let response = """
        ```json
        {
            "intent": "personal",
            "social_engineering_signals": [],
            "requested_actions": [],
            "claimed_identity": "",
            "confidence_malicious": 0.0,
            "confidence_bulk": 0.0,
            "confidence_personal_legit": 0.95,
            "explanation": "Normal personal email"
        }
        ```
        """
        let result = try ThreatAIClassifier.parseResponse(response)
        XCTAssertEqual(result.intent, .personal)
        XCTAssertEqual(result.confidencePersonal, 0.95, accuracy: 0.01)
    }

    func testParseMalformedJSON() {
        let garbage = "This is not JSON at all"
        XCTAssertThrowsError(try ThreatAIClassifier.parseResponse(garbage))
    }

    func testParsePhishingResult() throws {
        let json = """
        {
            "intent": "credential_harvest",
            "social_engineering_signals": ["urgency", "authority_impersonation"],
            "requested_actions": ["click_login_link", "verify_account"],
            "claimed_identity": "PayPal",
            "confidence_malicious": 0.92,
            "confidence_bulk": 0.0,
            "confidence_personal_legit": 0.0,
            "explanation": "Fake PayPal requesting credentials"
        }
        """
        let result = try ThreatAIClassifier.parseResponse(json)
        XCTAssertEqual(result.intent, .credentialHarvest)
        XCTAssertEqual(result.socialEngineeringSignals, ["urgency", "authority_impersonation"])
        XCTAssertEqual(result.claimedIdentity, "PayPal")
        XCTAssertGreaterThan(result.confidenceMalicious, 0.9)
    }
}
