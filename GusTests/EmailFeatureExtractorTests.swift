import XCTest
@testable import Gus

final class EmailFeatureExtractorTests: XCTestCase {

    // MARK: - Sender Identity

    func testFromReplyToMismatch() {
        let email = makeNormalized(fromDomain: "company.com", replyToDomain: "evil.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.fromReplyToMismatch)
    }

    func testFromReplyToMatch() {
        let email = makeNormalized(fromDomain: "company.com", replyToDomain: "company.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertFalse(features.fromReplyToMismatch)
    }

    func testDisplayNameImpersonation() {
        let email = makeNormalized(fromName: "PayPal Security", fromDomain: "evil-paypal.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.displayNameImpersonation)
    }

    func testDisplayNameLegitimate() {
        let email = makeNormalized(fromName: "PayPal", fromDomain: "paypal.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertFalse(features.displayNameImpersonation)
    }

    // MARK: - Lookalike Domain

    func testLookalikeScore_exact() {
        let score = EmailFeatureExtractor.lookalikeScore(domain: "paypal.com")
        XCTAssertEqual(score, 0.0, "Exact match should not flag as lookalike")
    }

    func testLookalikeScore_similar() {
        let score = EmailFeatureExtractor.lookalikeScore(domain: "paypa1.com")
        XCTAssertGreaterThan(score, 0.75)
    }

    func testLookalikeScore_unrelated() {
        let score = EmailFeatureExtractor.lookalikeScore(domain: "randomsite.com")
        XCTAssertLessThan(score, 0.75)
    }

    // MARK: - Authentication

    func testAllAuthMissing() {
        let email = makeNormalized(spf: .unknown, dkim: .unknown, dmarc: .unknown)
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.allAuthMissing)
    }

    func testDmarcFail() {
        let email = makeNormalized(spf: .pass, dkim: .pass, dmarc: .fail)
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.dmarcFail)
        XCTAssertEqual(features.authFailCount, 1)
    }

    // MARK: - Content Heuristics

    func testUrgentLanguage() {
        let email = makeNormalized(textBody: "URGENT: Your account will be suspended immediately")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsUrgentLanguage)
    }

    func testCredentialRequest() {
        let email = makeNormalized(textBody: "Please verify your account password")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsCredentialRequest)
    }

    func testGenericGreeting() {
        let email = makeNormalized(textBody: "Dear Customer, your order is ready")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsGenericGreeting)
    }

    func testNormalEmail() {
        let email = makeNormalized(textBody: "Hey Jimmy, lunch tomorrow?")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertFalse(features.containsUrgentLanguage)
        XCTAssertFalse(features.containsCredentialRequest)
        XCTAssertFalse(features.containsGenericGreeting)
    }

    // MARK: - Link Features

    func testLoginLink() {
        let url = ExtractedURL(displayText: "Sign in", rawURL: "https://evil.com/login",
                               normalizedURL: "https://evil.com/login", domain: "evil.com",
                               path: "/login", isShortener: false, containsIP: false, isPunycode: false)
        let email = makeNormalized(fromDomain: "bank.com", urls: [url])
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsLoginLink)
        XCTAssertTrue(features.linkDomainUnrelatedToSender)
    }

    func testMismatchedLinkText() {
        let url = ExtractedURL(displayText: "https://paypal.com/verify", rawURL: "https://evil.com/phish",
                               normalizedURL: "https://evil.com/phish", domain: "evil.com",
                               path: "/phish", isShortener: false, containsIP: false, isPunycode: false)
        let email = makeNormalized(urls: [url])
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsMismatchedLinkText)
    }

    // MARK: - Sender History

    func testSenderFrequentlySafe() {
        let contact = EmailContact(emailAddress: "trusted@example.com")
        contact.contactCount = 50
        contact.averageThreatScore = 5.0
        let email = makeNormalized(fromDomain: "example.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: contact)
        XCTAssertTrue(features.senderFrequentlySafe)
        XCTAssertTrue(features.senderKnown)
    }

    func testUserMarkedPhishing() {
        let contact = EmailContact(emailAddress: "scammer@evil.com")
        contact.userTrustLevel = .phishingReported
        let email = makeNormalized(fromDomain: "evil.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: contact)
        XCTAssertTrue(features.userMarkedPhishing)
    }

    // MARK: - Helpers

    private func makeNormalized(
        fromName: String = "Test Sender",
        fromDomain: String = "example.com",
        replyToDomain: String? = nil,
        spf: AuthResult = .pass,
        dkim: AuthResult = .pass,
        dmarc: AuthResult = .pass,
        textBody: String = "",
        urls: [ExtractedURL] = [],
        attachments: [ExtractedAttachment] = []
    ) -> NormalizedEmail {
        NormalizedEmail(
            fromName: fromName,
            fromAddress: "test@\(fromDomain)",
            fromDomain: fromDomain,
            replyToAddress: replyToDomain.map { "reply@\($0)" },
            replyToDomain: replyToDomain,
            returnPathDomain: fromDomain,
            spfResult: spf,
            dkimResult: dkim,
            dmarcResult: dmarc,
            subject: "Test Subject",
            textBody: textBody,
            htmlBody: nil,
            urls: urls,
            attachments: attachments,
            isReply: false,
            threadParticipants: []
        )
    }
}
