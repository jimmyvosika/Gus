import XCTest
import SwiftData
@testable import Gus

final class EmailModelTests: XCTestCase {

    // MARK: - Enum Round-Trip Tests

    func testEmailProviderRawValues() {
        for provider in EmailProvider.allCases {
            XCTAssertEqual(EmailProvider(rawValue: provider.rawValue), provider)
            XCTAssertFalse(provider.label.isEmpty)
            XCTAssertFalse(provider.icon.isEmpty)
        }
    }

    func testEmailTypeRawValues() {
        for type in EmailType.allCases {
            XCTAssertEqual(EmailType(rawValue: type.rawValue), type)
            XCTAssertFalse(type.label.isEmpty)
            XCTAssertFalse(type.icon.isEmpty)
        }
    }

    func testEmailToneRawValues() {
        for tone in EmailTone.allCases {
            XCTAssertEqual(EmailTone(rawValue: tone.rawValue), tone)
            XCTAssertFalse(tone.label.isEmpty)
            XCTAssertFalse(tone.icon.isEmpty)
        }
    }

    func testEmailUrgencyRawValues() {
        for urgency in EmailUrgency.allCases {
            XCTAssertEqual(EmailUrgency(rawValue: urgency.rawValue), urgency)
            XCTAssertFalse(urgency.label.isEmpty)
            XCTAssertFalse(urgency.icon.isEmpty)
        }
    }

    func testEmailSyncStatusRawValues() {
        for status in EmailSyncStatus.allCases {
            XCTAssertEqual(EmailSyncStatus(rawValue: status.rawValue), status)
            XCTAssertFalse(status.label.isEmpty)
            XCTAssertFalse(status.icon.isEmpty)
        }
    }

    func testEmailFilterActionRawValues() {
        for action in EmailFilterAction.allCases {
            XCTAssertEqual(EmailFilterAction(rawValue: action.rawValue), action)
            XCTAssertFalse(action.label.isEmpty)
            XCTAssertFalse(action.icon.isEmpty)
        }
    }

    // MARK: - Model Init Tests

    func testEmailAccountDefaults() {
        let account = EmailAccount(emailAddress: "test@example.com", provider: .gmail)
        XCTAssertEqual(account.emailAddress, "test@example.com")
        XCTAssertEqual(account.provider, .gmail)
        XCTAssertEqual(account.syncStatus, .idle)
        XCTAssertTrue(account.isActive)
        XCTAssertNil(account.accessTokenData)
        XCTAssertNil(account.refreshTokenData)
        XCTAssertEqual(account.consecutiveErrors, 0)
    }

    func testEmailAccountProviderComputed() {
        let account = EmailAccount(emailAddress: "test@outlook.com", provider: .outlook)
        XCTAssertEqual(account.provider, .outlook)
        XCTAssertEqual(account.providerRaw, "outlook")

        account.provider = .gmail
        XCTAssertEqual(account.providerRaw, "gmail")
    }

    func testEmailMessageDefaults() {
        let msg = EmailMessage(providerMessageID: "msg-123", accountID: UUID())
        XCTAssertEqual(msg.providerMessageID, "msg-123")
        XCTAssertFalse(msg.isRead)
        XCTAssertFalse(msg.isStarred)
        XCTAssertFalse(msg.isArchived)
        XCTAssertFalse(msg.isSpam)
        XCTAssertFalse(msg.isOrderConfirmation)
        XCTAssertFalse(msg.hasUnsubscribeLink)
        XCTAssertNil(msg.emailType)
        XCTAssertNil(msg.tone)
        XCTAssertNil(msg.urgency)
        XCTAssertFalse(msg.isClassified)
    }

    func testEmailMessageAddressEncoding() {
        let msg = EmailMessage(providerMessageID: "msg-456", accountID: UUID())
        msg.toAddresses = ["a@b.com", "c@d.com"]
        msg.ccAddresses = ["e@f.com"]

        XCTAssertEqual(msg.toAddresses, ["a@b.com", "c@d.com"])
        XCTAssertEqual(msg.ccAddresses, ["e@f.com"])
    }

    func testEmailMessageClassifiedState() {
        let msg = EmailMessage(providerMessageID: "msg-789", accountID: UUID())
        XCTAssertFalse(msg.isClassified)

        msg.classifiedAt = Date()
        XCTAssertTrue(msg.isClassified)
    }

    func testEmailContactDefaults() {
        let contact = EmailContact(emailAddress: "user@example.com")
        XCTAssertEqual(contact.emailAddress, "user@example.com")
        XCTAssertFalse(contact.isWhitelisted)
        XCTAssertFalse(contact.isBlacklisted)
        XCTAssertEqual(contact.contactCount, 0)
    }

    // MARK: - Filter Rule Tests

    func testFilterRuleDefaults() {
        let rule = EmailFilterRule(name: "Test Rule", action: .archive)
        XCTAssertEqual(rule.name, "Test Rule")
        XCTAssertEqual(rule.action, .archive)
        XCTAssertTrue(rule.isActive)
        XCTAssertEqual(rule.priority, 100)
        XCTAssertTrue(rule.fromPattern.isEmpty)
    }

    func testLikeMatchExact() {
        XCTAssertTrue(likeMatch("hello", pattern: "hello"))
        XCTAssertFalse(likeMatch("hello", pattern: "world"))
    }

    func testLikeMatchPercent() {
        XCTAssertTrue(likeMatch("hello world", pattern: "%world"))
        XCTAssertTrue(likeMatch("hello world", pattern: "hello%"))
        XCTAssertTrue(likeMatch("hello world", pattern: "%lo wo%"))
        XCTAssertTrue(likeMatch("anything", pattern: "%"))
        XCTAssertTrue(likeMatch("", pattern: "%"))
    }

    func testLikeMatchUnderscore() {
        XCTAssertTrue(likeMatch("cat", pattern: "c_t"))
        XCTAssertFalse(likeMatch("cart", pattern: "c_t"))
        XCTAssertTrue(likeMatch("a", pattern: "_"))
        XCTAssertFalse(likeMatch("ab", pattern: "_"))
    }

    func testLikeMatchCombined() {
        XCTAssertTrue(likeMatch("newsletter@example.com", pattern: "%@example.com"))
        XCTAssertTrue(likeMatch("no-reply@shop.com", pattern: "no-reply@%"))
        XCTAssertTrue(likeMatch("user123@test.org", pattern: "user___@%.org"))
    }

    func testFilterRuleMatchesAND() {
        let rule = EmailFilterRule(name: "Newsletters from example.com")
        rule.fromPattern = "%@example.com"
        rule.subjectPattern = "%newsletter%"

        // Both match
        XCTAssertTrue(rule.matches(from: "news@example.com", subject: "Weekly Newsletter", body: ""))
        // From doesn't match
        XCTAssertFalse(rule.matches(from: "news@other.com", subject: "Weekly Newsletter", body: ""))
        // Subject doesn't match
        XCTAssertFalse(rule.matches(from: "news@example.com", subject: "Important Update", body: ""))
    }

    func testFilterRuleSenderDomain() {
        let rule = EmailFilterRule(name: "Block spam.com")
        rule.senderDomain = "spam.com"

        XCTAssertTrue(rule.matches(from: "user@spam.com", subject: "Buy now", body: ""))
        XCTAssertFalse(rule.matches(from: "user@legit.com", subject: "Buy now", body: ""))
    }

    func testFilterRuleCaseInsensitive() {
        let rule = EmailFilterRule(name: "Case test")
        rule.fromPattern = "%@EXAMPLE.COM"

        XCTAssertTrue(rule.matches(from: "user@example.com", subject: "", body: ""))
    }

    func testFilterRuleEmptyPatternsMatchAll() {
        let rule = EmailFilterRule(name: "No patterns")
        // All patterns empty = matches everything
        XCTAssertTrue(rule.matches(from: "anyone@anywhere.com", subject: "anything", body: "some body"))
    }
}
