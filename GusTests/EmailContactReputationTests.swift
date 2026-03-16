import XCTest
import SwiftData
@testable import Gus

final class EmailContactReputationTests: XCTestCase {
    func testDefaultReputationFields() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailContact.self, configurations: config)
        let context = ModelContext(container)

        let contact = EmailContact(emailAddress: "test@example.com")
        context.insert(contact)
        try context.save()

        XCTAssertEqual(contact.senderDomainSeenCount, 0)
        XCTAssertEqual(contact.averageThreatScore, 0.0)
        XCTAssertEqual(contact.lastThreatCategory, "")
        XCTAssertEqual(contact.userTrustLevelRaw, "")
        XCTAssertNil(contact.behavioralBaselineData)
    }

    func testTrustLevelComputed() {
        let contact = EmailContact(emailAddress: "test@example.com")
        XCTAssertNil(contact.userTrustLevel)

        contact.userTrustLevel = .trusted
        XCTAssertEqual(contact.userTrustLevelRaw, "trusted")

        contact.userTrustLevel = .phishingReported
        XCTAssertEqual(contact.userTrustLevelRaw, "phishing_reported")
    }

    func testBehavioralBaseline() throws {
        let contact = EmailContact(emailAddress: "test@example.com")
        XCTAssertNil(contact.senderBaseline)

        var baseline = SenderBaseline()
        baseline.typicalLinkDomains = ["example.com"]
        baseline.messageCount = 5
        contact.senderBaseline = baseline

        let retrieved = contact.senderBaseline
        XCTAssertEqual(retrieved?.messageCount, 5)
        XCTAssertTrue(retrieved?.typicalLinkDomains.contains("example.com") == true)
    }
}
