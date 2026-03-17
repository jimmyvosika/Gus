import Foundation
import SwiftData
import os

@Observable
final class ConfirmationPatternService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "ConfirmationPatternService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Record Confirmation

    func recordConfirmation(accountID: UUID, fromAddress: String, category: GusEmailCategory, aiConfidence: Double) {
        let addr = fromAddress.lowercased()
        let domain = addr.components(separatedBy: "@").last ?? ""
        let pattern = findOrCreatePattern(accountID: accountID, senderAddress: addr, senderDomain: domain, category: category)
        pattern.recordConfirmation(aiConfidence: aiConfidence)
        try? modelContext.save()
        logger.info("Recorded confirmation for \(addr) → \(category.rawValue) (score: \(pattern.weightedScore))")
    }

    func recordRejection(accountID: UUID, fromAddress: String, originalCategory: GusEmailCategory, aiConfidence: Double) {
        let addr = fromAddress.lowercased()
        guard let pattern = findPattern(accountID: accountID, senderAddress: addr, category: originalCategory) else {
            return
        }
        pattern.undoConfirmation(aiConfidence: aiConfidence)
        try? modelContext.save()
        logger.info("Recorded rejection for \(addr) → \(originalCategory.rawValue) (score: \(pattern.weightedScore))")
    }

    // MARK: - Autonomy Tier

    func autonomyTier(for senderAddress: String, category: GusEmailCategory, accountID: UUID) -> AutonomyTier {
        let addr = senderAddress.lowercased()
        if let rule = findMatchingRule(accountID: accountID, senderAddress: addr, category: category) {
            return rule.isFullyAutonomous ? .fullyAutonomous : .autoAct
        }
        if let pattern = findPattern(accountID: accountID, senderAddress: addr, category: category) {
            return pattern.autonomyTier
        }
        return .suggest
    }

    // MARK: - Rule Suggestions

    func pendingRuleSuggestions(accountID: UUID) -> [(domain: String, category: GusEmailCategory, score: Double)] {
        let desc = FetchDescriptor<ConfirmationPattern>(
            predicate: #Predicate<ConfirmationPattern> { $0.accountID == accountID && $0.suggestionDismissedAt == nil }
        )
        guard let patterns = try? modelContext.fetch(desc) else { return [] }

        var domainScores: [String: (category: GusEmailCategory, score: Double, count: Int)] = [:]
        for pattern in patterns {
            guard let cat = pattern.gusCategory else { continue }
            let key = "\(pattern.senderDomain)|\(cat.rawValue)"
            if var existing = domainScores[key] {
                existing.score += pattern.weightedScore
                existing.count += pattern.confirmationCount
                domainScores[key] = existing
            } else {
                domainScores[key] = (category: cat, score: pattern.weightedScore, count: pattern.confirmationCount)
            }
        }

        var suggestions: [(domain: String, category: GusEmailCategory, score: Double)] = []
        for (key, value) in domainScores {
            let domain = key.components(separatedBy: "|").first ?? ""
            guard value.score >= 5.0 || value.count >= 6 else { continue }
            if findMatchingDomainRule(accountID: accountID, domain: domain, category: value.category) != nil {
                continue
            }
            suggestions.append((domain: domain, category: value.category, score: value.score))
        }
        return suggestions.sorted { $0.score > $1.score }
    }

    func acceptRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory) {
        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: domain, category: category)
        modelContext.insert(rule)
        try? modelContext.save()
        logger.info("Accepted rule suggestion: \(domain) → \(category.rawValue)")
    }

    func dismissRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory) {
        let domainLower = domain.lowercased()
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<ConfirmationPattern>(
            predicate: #Predicate<ConfirmationPattern> {
                $0.accountID == accountID &&
                $0.senderDomain == domainLower &&
                $0.gusCategoryRaw == categoryRaw
            }
        )
        guard let patterns = try? modelContext.fetch(desc) else { return }
        for pattern in patterns {
            pattern.suggestionDismissedAt = Date()
        }
        try? modelContext.save()
    }

    func promoteRule(rule: EmailAutoRule) {
        rule.promote()
        try? modelContext.save()
    }

    // MARK: - Private Helpers

    private func findOrCreatePattern(accountID: UUID, senderAddress: String, senderDomain: String, category: GusEmailCategory) -> ConfirmationPattern {
        if let existing = findPattern(accountID: accountID, senderAddress: senderAddress, category: category) {
            return existing
        }
        let pattern = ConfirmationPattern(accountID: accountID, senderAddress: senderAddress, senderDomain: senderDomain, category: category)
        modelContext.insert(pattern)
        return pattern
    }

    private func findPattern(accountID: UUID, senderAddress: String, category: GusEmailCategory) -> ConfirmationPattern? {
        let addr = senderAddress.lowercased()
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<ConfirmationPattern>(
            predicate: #Predicate<ConfirmationPattern> {
                $0.accountID == accountID &&
                $0.senderAddress == addr &&
                $0.gusCategoryRaw == categoryRaw
            }
        )
        return try? modelContext.fetch(desc).first
    }

    private func findMatchingRule(accountID: UUID, senderAddress: String, category: GusEmailCategory) -> EmailAutoRule? {
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> {
                $0.accountID == accountID &&
                $0.gusCategoryRaw == categoryRaw &&
                $0.isEnabled == true
            }
        )
        guard let rules = try? modelContext.fetch(desc) else { return nil }
        return rules.first { $0.matches(senderAddress: senderAddress) }
    }

    private func findMatchingDomainRule(accountID: UUID, domain: String, category: GusEmailCategory) -> EmailAutoRule? {
        let categoryRaw = category.rawValue
        let domainLower = domain.lowercased()
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> {
                $0.accountID == accountID &&
                $0.gusCategoryRaw == categoryRaw &&
                $0.matchType == "domain" &&
                $0.matchValue == domainLower
            }
        )
        return try? modelContext.fetch(desc).first
    }
}
