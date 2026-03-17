import XCTest
import SwiftData
@testable import Gus

final class ConfirmationPatternServiceTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            ConfirmationPattern.self,
            EmailAutoRule.self,
            AutoActDigestEntry.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    // MARK: - recordConfirmation

    func testRecordConfirmationCreatesNewPattern() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.9)
        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns[0].senderAddress, "spam@evil.com")
        XCTAssertEqual(patterns[0].senderDomain, "evil.com")
        XCTAssertEqual(patterns[0].confirmationCount, 1)
        XCTAssertEqual(patterns[0].weightedScore, 0.9, accuracy: 0.001)
    }

    func testRecordConfirmationUpdatesExistingPattern() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.9)
        service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.8)
        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns[0].confirmationCount, 2)
        XCTAssertEqual(patterns[0].weightedScore, 1.7, accuracy: 0.001)
    }

    func testRecordConfirmationDifferentCategoriesCreatesSeparatePatterns() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        service.recordConfirmation(accountID: accountID, fromAddress: "news@store.com", category: .newsletters, aiConfidence: 0.8)
        service.recordConfirmation(accountID: accountID, fromAddress: "news@store.com", category: .junk, aiConfidence: 0.7)
        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 2)
    }

    // MARK: - recordRejection

    func testRecordRejectionDecrementsOriginalCategory() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        service.recordConfirmation(accountID: accountID, fromAddress: "legit@store.com", category: .junk, aiConfidence: 0.8)
        service.recordConfirmation(accountID: accountID, fromAddress: "legit@store.com", category: .junk, aiConfidence: 0.7)
        service.recordRejection(accountID: accountID, fromAddress: "legit@store.com", originalCategory: .junk, aiConfidence: 0.7)
        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns[0].confirmationCount, 1)
        XCTAssertEqual(patterns[0].weightedScore, 0.8, accuracy: 0.001)
    }

    func testRecordRejectionWithNoExistingPatternIsNoOp() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        service.recordRejection(accountID: UUID(), fromAddress: "new@example.com", originalCategory: .junk, aiConfidence: 0.5)
        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 0)
    }

    // MARK: - autonomyTier

    func testAutonomyTierDefaultIsSuggest() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let tier = service.autonomyTier(for: "unknown@example.com", category: .junk, accountID: UUID())
        XCTAssertEqual(tier, .suggest)
    }

    func testAutonomyTierAutoActWhenScoreReachesThreshold() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        for _ in 0..<4 {
            service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.8)
        }
        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .autoAct)
    }

    func testAutonomyTierRuleOverridesPattern() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: "evil.com", category: .junk)
        context.insert(rule)
        try context.save()
        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .autoAct)
    }

    func testAutonomyTierFullyAutonomousWhenRulePromoted() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: "evil.com", category: .junk)
        rule.promote()
        context.insert(rule)
        try context.save()
        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .fullyAutonomous)
    }

    func testAutonomyTierDisabledRuleIgnored() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: "evil.com", category: .junk)
        rule.isEnabled = false
        context.insert(rule)
        try context.save()
        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .suggest)
    }

    // MARK: - Rule Suggestions

    func testPendingRuleSuggestionsDomainAggregation() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        service.recordConfirmation(accountID: accountID, fromAddress: "noreply@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "noreply@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "noreply@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "promos@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "promos@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "promos@store.com", category: .junk, aiConfidence: 0.5)
        let suggestions = service.pendingRuleSuggestions(accountID: accountID)
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions[0].domain, "store.com")
        XCTAssertEqual(suggestions[0].category, .junk)
        XCTAssertEqual(suggestions[0].score, 5.5, accuracy: 0.01)
    }

    func testPendingRuleSuggestionsExcludesExistingRules() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        for _ in 0..<6 {
            service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 1.0)
        }
        service.acceptRuleSuggestion(accountID: accountID, domain: "evil.com", category: .junk)
        let suggestions = service.pendingRuleSuggestions(accountID: accountID)
        XCTAssertEqual(suggestions.count, 0)
    }

    func testDismissRuleSuggestionPreventsResurface() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        for _ in 0..<6 {
            service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 1.0)
        }
        service.dismissRuleSuggestion(accountID: accountID, domain: "evil.com", category: .junk)
        let suggestions = service.pendingRuleSuggestions(accountID: accountID)
        XCTAssertEqual(suggestions.count, 0)
    }

    func testAcceptRuleSuggestionCreatesRule() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()
        service.acceptRuleSuggestion(accountID: accountID, domain: "evil.com", category: .junk)
        let desc = FetchDescriptor<EmailAutoRule>()
        let rules = try context.fetch(desc)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0].matchType, "domain")
        XCTAssertEqual(rules[0].matchValue, "evil.com")
        XCTAssertFalse(rules[0].isFullyAutonomous)
    }
}
