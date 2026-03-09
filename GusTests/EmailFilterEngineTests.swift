import XCTest
import SwiftData
@testable import Gus

final class EmailFilterEngineTests: XCTestCase {

    // MARK: - Helpers

    private func makeMessage(from: String = "test@example.com", subject: String = "Hello", body: String = "Body text") -> EmailMessage {
        let msg = EmailMessage(providerMessageID: UUID().uuidString, accountID: UUID())
        msg.fromAddress = from
        msg.subject = subject
        msg.bodyText = body
        return msg
    }

    private func makeRule(
        from: String = "",
        subject: String = "",
        body: String = "",
        domain: String = "",
        action: EmailFilterAction = .archive,
        priority: Int = 0,
        active: Bool = true
    ) -> EmailFilterRule {
        let rule = EmailFilterRule(name: "Test Rule")
        rule.fromPattern = from
        rule.subjectPattern = subject
        rule.bodyPattern = body
        rule.senderDomain = domain
        rule.action = action
        rule.priority = priority
        rule.isActive = active
        return rule
    }

    private func makeContact(
        email: String,
        whitelisted: Bool = false,
        blacklisted: Bool = false
    ) -> EmailContact {
        let contact = EmailContact(emailAddress: email)
        contact.isWhitelisted = whitelisted
        contact.isBlacklisted = blacklisted
        return contact
    }

    // MARK: - Basic Rule Matching

    func testNoRulesReturnsNil() {
        let msg = makeMessage()
        let result = EmailFilterEngine.evaluate(message: msg, rules: [], contacts: [])
        XCTAssertNil(result)
    }

    func testMatchingFromPatternReturnsAction() {
        let msg = makeMessage(from: "newsletter@shop.com")
        let rule = makeRule(from: "%@shop.com", action: .archive)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .archive)
    }

    func testMatchingSubjectPatternReturnsAction() {
        let msg = makeMessage(subject: "Weekly Newsletter #42")
        let rule = makeRule(subject: "%Newsletter%", action: .markRead)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .markRead)
    }

    func testMatchingBodyPatternReturnsAction() {
        let msg = makeMessage(body: "Click here to unsubscribe from our mailing list")
        let rule = makeRule(body: "%unsubscribe%", action: .delete)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .delete)
    }

    func testNonMatchingRuleReturnsNil() {
        let msg = makeMessage(from: "friend@personal.com")
        let rule = makeRule(from: "%@shop.com", action: .archive)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertNil(result)
    }

    // MARK: - AND Logic

    func testANDLogicAllPatternsMustMatch() {
        let msg = makeMessage(from: "deals@shop.com", subject: "Sale!", body: "50% off")
        let rule = makeRule(from: "%@shop.com", subject: "%Sale%", body: "%off%", action: .archive)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .archive)
    }

    func testANDLogicPartialMatchReturnsNil() {
        let msg = makeMessage(from: "deals@shop.com", subject: "Update", body: "50% off")
        // Subject doesn't match "Sale"
        let rule = makeRule(from: "%@shop.com", subject: "%Sale%", body: "%off%", action: .archive)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertNil(result)
    }

    // MARK: - Priority Ordering

    func testPriorityOrderingFirstMatchWins() {
        let msg = makeMessage(from: "test@example.com", subject: "Important Update")
        let lowPriority = makeRule(subject: "%Update%", action: .archive, priority: 10)
        let highPriority = makeRule(subject: "%Important%", action: .star, priority: 1)

        // Pass in wrong order to verify sorting
        let result = EmailFilterEngine.evaluate(message: msg, rules: [lowPriority, highPriority], contacts: [])
        XCTAssertEqual(result, .star) // High priority rule wins
    }

    func testInactiveRulesSkipped() {
        let msg = makeMessage(subject: "Test")
        let rule = makeRule(subject: "%Test%", action: .archive, active: false)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertNil(result)
    }

    // MARK: - Whitelist / Blacklist

    func testWhitelistedContactBypassesAllRules() {
        let msg = makeMessage(from: "vip@important.com", subject: "Newsletter")
        let rule = makeRule(subject: "%Newsletter%", action: .archive)
        let contact = makeContact(email: "vip@important.com", whitelisted: true)

        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [contact])
        XCTAssertNil(result) // Whitelist bypass
    }

    func testBlacklistedContactAutoArchives() {
        let msg = makeMessage(from: "spammer@bad.com")
        let contact = makeContact(email: "spammer@bad.com", blacklisted: true)

        let result = EmailFilterEngine.evaluate(message: msg, rules: [], contacts: [contact])
        XCTAssertEqual(result, .archive)
    }

    func testBlacklistTakesPriorityOverRules() {
        let msg = makeMessage(from: "spammer@bad.com", subject: "Important")
        let rule = makeRule(subject: "%Important%", action: .star)
        let contact = makeContact(email: "spammer@bad.com", blacklisted: true)

        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [contact])
        XCTAssertEqual(result, .archive) // Blacklist wins over rule
    }

    // MARK: - Action Application

    func testApplyArchiveAction() {
        let msg = makeMessage(from: "test@shop.com")
        let rule = makeRule(from: "%@shop.com", action: .archive)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .archive)
    }

    func testApplyStarAction() {
        let msg = makeMessage(subject: "Urgent: Action Required")
        let rule = makeRule(subject: "%Urgent%", action: .star)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .star)
    }

    func testApplyMarkReadAction() {
        let msg = makeMessage(subject: "Notification")
        let rule = makeRule(subject: "%Notification%", action: .markRead)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        XCTAssertEqual(result, .markRead)
    }

    // MARK: - Case Sensitivity (via likeMatch)

    func testFromMatchIsCaseInsensitive() {
        let msg = makeMessage(from: "USER@EXAMPLE.COM")
        let rule = makeRule(from: "%@example.com", action: .archive)
        let result = EmailFilterEngine.evaluate(message: msg, rules: [rule], contacts: [])
        // likeMatch is case-insensitive, but the rule.matches uses the original fromAddress
        // The actual behavior depends on the EmailFilterRule.matches implementation
        // This tests the real integration
        XCTAssertEqual(result, .archive)
    }
}
