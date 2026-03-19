// GusTests/AttachmentDownloadPolicyTests.swift
import XCTest
@testable import Gus

final class AttachmentDownloadPolicyTests: XCTestCase {

    func testPhishingAlwaysQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .phishing, senderTrust: .trusted, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testHighRiskAlwaysQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .highRisk, senderTrust: .neutral, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testSpamQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .spam, senderTrust: .neutral, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testBlockedSenderQuarantines() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .blocked, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testSuspiciousTrustedDownloads() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .suspicious, senderTrust: .trusted, fileSize: 10_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testSuspiciousNeutralDefers() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .suspicious, senderTrust: .neutral, fileSize: 100, hasAutomationRule: false
        )
        XCTAssertEqual(result, .notDownloaded)
    }

    func testSafeTrustedDownloadsEagerly() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .trusted, fileSize: 50_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testSafeNeutralSmallFileDownloads() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .neutral, fileSize: 1_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testSafeNeutralLargeFileDefers() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .neutral, fileSize: 3_000_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .notDownloaded)
    }

    func testAutomationRuleOverridesSize() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .safe, senderTrust: .neutral, fileSize: 50_000_000, hasAutomationRule: true
        )
        XCTAssertEqual(result, .downloaded)
    }

    func testAutomationRuleDoesNotOverridePhishing() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: .phishing, senderTrust: .neutral, fileSize: 100, hasAutomationRule: true
        )
        XCTAssertEqual(result, .quarantined)
    }

    func testNilThreatCategoryTreatedAsSafe() {
        let result = AttachmentDownloadPolicy.decide(
            threatCategory: nil, senderTrust: .neutral, fileSize: 500_000, hasAutomationRule: false
        )
        XCTAssertEqual(result, .downloaded)
    }
}
