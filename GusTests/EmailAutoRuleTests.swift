import XCTest
import SwiftData
@testable import Gus

final class EmailAutoRuleTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([EmailAutoRule.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testDomainRuleMatchesDomain() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .junk)
        context.insert(rule)
        XCTAssertTrue(rule.matches(senderAddress: "noreply@store.com"))
        XCTAssertTrue(rule.matches(senderAddress: "promos@store.com"))
        XCTAssertFalse(rule.matches(senderAddress: "noreply@otherstore.com"))
    }

    func testSenderRuleMatchesExactAddress() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "sender", matchValue: "noreply@store.com", category: .junk)
        context.insert(rule)
        XCTAssertTrue(rule.matches(senderAddress: "noreply@store.com"))
        XCTAssertFalse(rule.matches(senderAddress: "promos@store.com"))
    }

    func testDisabledRuleDoesNotMatch() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .junk)
        rule.isEnabled = false
        context.insert(rule)
        XCTAssertFalse(rule.matches(senderAddress: "noreply@store.com"))
    }

    func testGusCategoryComputedProperty() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .newsletters)
        context.insert(rule)
        XCTAssertEqual(rule.gusCategory, .newsletters)
    }

    func testPromoteToFullyAutonomous() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .junk)
        context.insert(rule)
        XCTAssertFalse(rule.isFullyAutonomous)
        XCTAssertNil(rule.promotedAt)
        rule.promote()
        XCTAssertTrue(rule.isFullyAutonomous)
        XCTAssertNotNil(rule.promotedAt)
    }
}
