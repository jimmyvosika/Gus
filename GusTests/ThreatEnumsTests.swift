import XCTest
@testable import Gus

final class ThreatEnumsTests: XCTestCase {
    func testThreatCategoryRoundTrip() {
        for c in ThreatCategory.allCases {
            let encoded = c.rawValue
            XCTAssertEqual(ThreatCategory(rawValue: encoded), c)
        }
    }

    func testThreatActionRoundTrip() {
        for a in ThreatAction.allCases {
            let encoded = a.rawValue
            XCTAssertEqual(ThreatAction(rawValue: encoded), a)
        }
    }

    func testEmailIntentRoundTrip() {
        for i in EmailIntent.allCases {
            let encoded = i.rawValue
            XCTAssertEqual(EmailIntent(rawValue: encoded), i)
        }
    }

    func testAuthResultRoundTrip() {
        for r in AuthResult.allCases {
            let encoded = r.rawValue
            XCTAssertEqual(AuthResult(rawValue: encoded), r)
        }
    }

    func testTrustLevelRoundTrip() {
        for t in TrustLevel.allCases {
            let encoded = t.rawValue
            XCTAssertEqual(TrustLevel(rawValue: encoded), t)
        }
    }

    func testThreatFeedbackRoundTrip() {
        for f in ThreatFeedback.allCases {
            let encoded = f.rawValue
            XCTAssertEqual(ThreatFeedback(rawValue: encoded), f)
        }
    }

    func testRuleCategoryRoundTrip() {
        for c in RuleCategory.allCases {
            let encoded = c.rawValue
            XCTAssertEqual(RuleCategory(rawValue: encoded), c)
        }
    }

    func testSenderBaselineCodable() throws {
        let baseline = SenderBaseline(
            typicalSubjectPatterns: ["Invoice from"],
            typicalLinkDomains: ["example.com"],
            typicalAttachmentTypes: [".pdf"],
            typicalRequestTypes: ["informational"],
            messageCount: 10
        )
        let data = try JSONEncoder().encode(baseline)
        let decoded = try JSONDecoder().decode(SenderBaseline.self, from: data)
        XCTAssertEqual(decoded.messageCount, 10)
        XCTAssertEqual(decoded.typicalLinkDomains, ["example.com"])
    }
}
