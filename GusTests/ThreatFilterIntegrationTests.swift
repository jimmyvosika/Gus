// GusTests/ThreatFilterIntegrationTests.swift
import XCTest
@testable import Gus

/// Tests the full pipeline: normalize → extract → rules → decision
/// (AI classifier is excluded — these are deterministic-only integration tests)
final class ThreatFilterIntegrationTests: XCTestCase {

    func testCleanPersonalEmail() {
        let msg = makeMessage(from: "friend@gmail.com", fromName: "Jimmy",
                              subject: "Lunch tomorrow?", body: "Hey, want to grab lunch?")
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")
        let contact = makeContact(email: "friend@gmail.com", count: 50, avgScore: 3.0)

        let (_, ruleResult) = runPipeline(message: msg, headers: headers, contact: contact)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: contact)

        XCTAssertEqual(decision.category, .safe)
        XCTAssertLessThanOrEqual(decision.riskScore, 15)
    }

    func testPhishingEmail() {
        let msg = makeMessage(
            from: "security@paypa1-verify.com", fromName: "PayPal Security",
            subject: "URGENT: Verify your account immediately",
            body: "Dear Customer, your account has been suspended. Click below to verify your password.",
            html: "<a href=\"https://evil.com/login\">https://paypal.com/verify</a>"
        )
        let headers = authHeaders(spf: "fail", dkim: "fail", dmarc: "fail")

        let (_, ruleResult) = runPipeline(message: msg, headers: headers, contact: nil)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: nil)

        XCTAssertGreaterThanOrEqual(decision.riskScore, 70)
        XCTAssertTrue(decision.category == .phishing || decision.category == .highRisk)
    }

    func testExecutableAttachment_hardFloor() {
        // Test hard floor by manually creating a NormalizedEmail with an executable attachment
        let normalized = NormalizedEmail(
            fromName: "Someone", fromAddress: "unknown@random.com",
            fromDomain: "random.com", replyToAddress: nil, replyToDomain: nil,
            returnPathDomain: "random.com",
            spfResult: .pass, dkimResult: .pass, dmarcResult: .pass,
            subject: "Invoice attached", textBody: "Please see attached invoice", htmlBody: nil,
            urls: [],
            attachments: [ExtractedAttachment(filename: "invoice.exe", mimeType: "application/x-msdownload", sizeBytes: 1024)],
            isReply: false, threadParticipants: []
        )
        let features = EmailFeatureExtractor.extract(from: normalized, contact: nil)
        let ruleResult = ThreatRuleEngine().evaluate(features)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: nil)

        XCTAssertGreaterThanOrEqual(decision.riskScore, 85)
        XCTAssertEqual(decision.category, .highRisk)
    }

    func testNewsletterWithUnsubscribe() {
        let msg = makeMessage(from: "news@company.com", fromName: "Company Newsletter",
                              subject: "Weekly Update", body: "Here's this week's update. Unsubscribe anytime.")
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")
        let contact = makeContact(email: "news@company.com", count: 20, avgScore: 10.0)

        let (_, ruleResult) = runPipeline(message: msg, headers: headers, contact: contact)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: contact)

        XCTAssertTrue(decision.category == .safe || decision.category == .bulk)
        XCTAssertLessThanOrEqual(decision.riskScore, 30)
    }

    func testAllAuthFailed_genericGreeting_credentialRequest() {
        let msg = makeMessage(
            from: "security@fakebank.com", fromName: "Bank Security",
            subject: "Account verification required",
            body: "Dear Customer, please verify your password immediately to avoid account suspension."
        )
        let headers = authHeaders(spf: "fail", dkim: "fail", dmarc: "fail")

        let (_, ruleResult) = runPipeline(message: msg, headers: headers, contact: nil)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: nil)

        // Auth failures + credential request + urgency + generic greeting = suspicious or higher
        XCTAssertGreaterThanOrEqual(decision.riskScore, 51)
        XCTAssertTrue(decision.category == .suspicious || decision.category == .phishing || decision.category == .highRisk)
    }

    func testTrustedSenderWireTransfer() {
        let msg = makeMessage(
            from: "vendor@trusted.com", fromName: "Trusted Vendor",
            subject: "Updated banking details",
            body: "Please send payment via wire transfer to our new bank account"
        )
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")
        let contact = makeContact(email: "vendor@trusted.com", count: 100, avgScore: 5.0, trustLevel: .trusted)

        let (features, ruleResult) = runPipeline(message: msg, headers: headers, contact: contact)

        // Payment request rules should fire even for trusted sender
        XCTAssertTrue(features.containsPaymentRequest, "Wire transfer should trigger payment request detection")
        // Trust signals offset the score, which is correct behavior — trusted senders get benefit of doubt
        XCTAssertTrue(ruleResult.ruleHits.contains(where: { $0.contains("R182") || $0.contains("payment") }),
                      "Payment rule should fire in rule hits")
    }

    // MARK: - Helpers

    private func makeMessage(from: String, fromName: String, subject: String,
                             body: String, html: String? = nil) -> EmailMessage {
        let msg = EmailMessage(providerMessageID: UUID().uuidString, accountID: UUID())
        msg.fromAddress = from
        msg.fromName = fromName
        msg.subject = subject
        msg.bodyText = body
        msg.bodyHTML = html ?? ""
        return msg
    }

    private func authHeaders(spf: String, dkim: String, dmarc: String) -> [String: String] {
        ["Authentication-Results": "server; spf=\(spf); dkim=\(dkim); dmarc=\(dmarc)"]
    }

    private func makeContact(email: String, count: Int, avgScore: Double,
                             trustLevel: TrustLevel? = nil) -> EmailContact {
        let contact = EmailContact(emailAddress: email.lowercased())
        contact.contactCount = count
        contact.averageThreatScore = avgScore
        contact.senderDomainSeenCount = count
        if let trust = trustLevel {
            contact.userTrustLevel = trust
        }
        return contact
    }

    private func runPipeline(message: EmailMessage, headers: [String: String],
                             contact: EmailContact?) -> (ThreatFeatures, RuleEngineResult) {
        let normalized = EmailNormalizer.normalize(message: message, rawHeaders: headers)
        let features = EmailFeatureExtractor.extract(from: normalized, contact: contact)
        let ruleResult = ThreatRuleEngine().evaluate(features)
        return (features, ruleResult)
    }
}
