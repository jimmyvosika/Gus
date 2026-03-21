import XCTest
@testable import Gus

final class EmailSmartFolderTests: XCTestCase {

    // MARK: - Threat-Driven Categorization

    func testPhishingThreatGoesToPhishing() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .phishing, emailType: .personal, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testHighRiskGoesToPhishing() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .highRisk, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testSuspiciousStaysInInboxForManualReview() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .suspicious, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    func testSpamThreatGoesToJunk() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .spam, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    func testSafeThreatFallsToEmailType() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .safe, emailType: .newsletter, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .newsletters)
    }

    func testBulkThreatFallsToEmailType() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .bulk, emailType: .business, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    // MARK: - Email Type Categorization

    func testNewsletterGoesToNewsletters() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .newsletter, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .newsletters)
    }

    func testMarketingGoesToNewsletters() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .marketing, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .newsletters)
    }

    func testOrderGoesToOrders() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .order, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .orders)
    }

    func testOrderConfirmationFlagGoesToOrders() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: nil, isSpam: false, isOrderConfirmation: true
        )
        XCTAssertEqual(cat, .orders)
    }

    func testSpamFlagGoesToJunk() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: nil, isSpam: true, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    func testSpamEmailTypeGoesToJunk() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .spam, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    func testPersonalGoesToInbox() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .personal, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    func testBusinessGoesToInbox() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: .business, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    func testUnclassifiedGoesToInbox() {
        let cat = GusEmailCategory.categorize(
            threatCategory: nil, emailType: nil, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .inbox)
    }

    // MARK: - Priority Order

    func testThreatOverridesEmailType() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .phishing, emailType: .personal, isSpam: false, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .phishing)
    }

    func testSpamFlagOverridesEmailType() {
        let cat = GusEmailCategory.categorize(
            threatCategory: .safe, emailType: .newsletter, isSpam: true, isOrderConfirmation: false
        )
        XCTAssertEqual(cat, .junk)
    }

    // MARK: - AssignGusCategory on EmailMessage

    func testAssignGusCategoryFromThreat() {
        let msg = EmailMessage(providerMessageID: "test", accountID: UUID())
        msg.threatCategoryRaw = ThreatCategory.spam.rawValue
        msg.assignGusCategory()
        XCTAssertEqual(msg.gusCategory, .junk)
    }

    func testAssignGusCategoryFromEmailType() {
        let msg = EmailMessage(providerMessageID: "test", accountID: UUID())
        msg.threatCategoryRaw = ThreatCategory.safe.rawValue
        msg.emailTypeRaw = EmailType.newsletter.rawValue
        msg.assignGusCategory()
        XCTAssertEqual(msg.gusCategory, .newsletters)
    }

    // MARK: - GusEmailCategory Properties

    func testAllCasesHaveLabels() {
        for category in GusEmailCategory.allCases {
            XCTAssertFalse(category.label.isEmpty, "\(category) has no label")
        }
    }

    func testAllCasesHaveIcons() {
        for category in GusEmailCategory.allCases {
            XCTAssertFalse(category.icon.isEmpty, "\(category) has no icon")
        }
    }

    func testAllCasesHaveColors() {
        for category in GusEmailCategory.allCases {
            XCTAssertTrue(category.color.hasPrefix("#"), "\(category) color should be hex")
        }
    }
}
