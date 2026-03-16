import XCTest
import SwiftData
@testable import Gus

final class EmailMessageThreatTests: XCTestCase {
    func testDefaultThreatFieldValues() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailMessage.self, configurations: config)
        let context = ModelContext(container)

        let msg = EmailMessage(providerMessageID: "test-1", accountID: UUID())
        context.insert(msg)
        try context.save()

        XCTAssertEqual(msg.threatCategoryRaw, "")
        XCTAssertEqual(msg.riskScore, 0)
        XCTAssertEqual(msg.threatConfidence, 0.0)
        XCTAssertNil(msg.threatReasonsData)
        XCTAssertNil(msg.ruleHitsData)
        XCTAssertEqual(msg.hardFloor, 0)
        XCTAssertEqual(msg.recommendedActionRaw, "")
        XCTAssertEqual(msg.aiIntentRaw, "")
        XCTAssertNil(msg.aiSocialSignalsData)
        XCTAssertEqual(msg.aiConfidenceMalicious, 0.0)
        XCTAssertEqual(msg.aiConfidenceBulk, 0.0)
        XCTAssertEqual(msg.aiConfidencePersonal, 0.0)
        XCTAssertNil(msg.threatAssessedAt)
        XCTAssertEqual(msg.threatVersion, 0)
    }

    func testThreatCategoryComputed() {
        let msg = EmailMessage(providerMessageID: "test-2", accountID: UUID())
        XCTAssertNil(msg.threatCategory)

        msg.threatCategoryRaw = "phishing"
        XCTAssertEqual(msg.threatCategory, .phishing)

        msg.threatCategory = .safe
        XCTAssertEqual(msg.threatCategoryRaw, "safe")
    }

    func testThreatReasonsComputed() throws {
        let msg = EmailMessage(providerMessageID: "test-3", accountID: UUID())
        XCTAssertTrue(msg.threatReasons.isEmpty)

        msg.threatReasons = ["DMARC fail", "Lookalike domain"]
        XCTAssertEqual(msg.threatReasons.count, 2)
        XCTAssertEqual(msg.threatReasons.first, "DMARC fail")
    }

    func testIsThreatAssessed() {
        let msg = EmailMessage(providerMessageID: "test-4", accountID: UUID())
        XCTAssertFalse(msg.isThreatAssessed)
        msg.threatAssessedAt = Date()
        XCTAssertTrue(msg.isThreatAssessed)
    }
}
