import Foundation
import SwiftData
import os

/// Evaluates EmailFilterRules against incoming emails.
/// Rules are priority-ordered (lowest number first), first match wins.
/// Whitelist contacts bypass all filters. Blacklist contacts are auto-handled.
struct EmailFilterEngine: Sendable {
    private static let logger = Logger(subsystem: "com.gus", category: "EmailFilterEngine")

    /// Apply filter rules to a single email message.
    /// Returns the action to take, or nil if no rule matched.
    static func evaluate(
        message: EmailMessage,
        rules: [EmailFilterRule],
        contacts: [EmailContact]
    ) -> EmailFilterAction? {
        let fromAddr = message.fromAddress.lowercased()

        // Whitelist bypass: whitelisted contacts skip all filters
        if contacts.contains(where: { $0.emailAddress == fromAddr && $0.isWhitelisted }) {
            return nil
        }

        // Blacklist: auto-archive blacklisted senders
        if contacts.contains(where: { $0.emailAddress == fromAddr && $0.isBlacklisted }) {
            return .archive
        }

        // Evaluate rules in priority order (already sorted)
        let activeRules = rules.filter(\.isActive).sorted(by: { $0.priority < $1.priority })
        for rule in activeRules {
            if rule.matches(from: message.fromAddress, subject: message.subject, body: message.bodyText) {
                return rule.action
            }
        }

        return nil
    }

    /// Apply filter rules to a batch of new emails. Returns count of emails acted upon.
    @MainActor
    static func applyFilters(
        messages: [EmailMessage],
        modelContext: ModelContext
    ) -> Int {
        let rules = fetchActiveRules(modelContext: modelContext)
        let contacts = fetchContacts(modelContext: modelContext)
        var actedCount = 0

        for message in messages {
            if let action = evaluate(message: message, rules: rules, contacts: contacts) {
                apply(action: action, to: message)
                actedCount += 1
            }
        }

        if actedCount > 0 {
            try? modelContext.save()
            logger.info("Applied filters to \(actedCount) message(s)")
        }

        return actedCount
    }

    // MARK: - Private

    private static func apply(action: EmailFilterAction, to message: EmailMessage) {
        switch action {
        case .archive:
            message.isArchived = true
        case .delete:
            message.isArchived = true // Soft delete via archive
        case .markRead:
            message.isRead = true
        case .label:
            // Labels not yet supported in the model - just mark as read
            message.isRead = true
        case .move:
            message.isArchived = true
        case .star:
            message.isStarred = true
        }
    }

    private static func fetchActiveRules(modelContext: ModelContext) -> [EmailFilterRule] {
        let descriptor = FetchDescriptor<EmailFilterRule>(
            predicate: #Predicate { $0.isActive },
            sortBy: [SortDescriptor(\.priority)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private static func fetchContacts(modelContext: ModelContext) -> [EmailContact] {
        let descriptor = FetchDescriptor<EmailContact>()
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}
