import SwiftUI
import SwiftData

struct GusEmailDigestView: View {
    @Environment(\.modelContext) private var modelContext
    var confirmationPatternService: ConfirmationPatternService?
    var syncService: EmailSyncService?

    @Query(
        filter: #Predicate<AutoActDigestEntry> { !$0.isReviewed && !$0.isUndone },
        sort: \AutoActDigestEntry.actedAt, order: .reverse
    )
    private var unreviewed: [AutoActDigestEntry]

    var body: some View {
        if unreviewed.isEmpty && (confirmationPatternService == nil || ruleSuggestions.isEmpty) {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Label("GUS Email Actions", systemImage: "envelope.badge.shield.half.filled")
                    .font(.headline)

                // Auto-acted entries grouped by category then domain
                ForEach(categoryGroups, id: \.category) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Moved to \(group.category.label) (\(group.entries.count))")
                            .font(.subheadline.weight(.semibold))

                        ForEach(group.domainGroups, id: \.domain) { domainGroup in
                            HStack {
                                Text("@\(domainGroup.domain)")
                                    .foregroundStyle(.secondary)
                                Text("— \(domainGroup.count) messages")
                                    .foregroundStyle(.tertiary)
                                Spacer()
                            }
                            .font(.caption)
                        }

                        HStack {
                            Spacer()
                            Button("Undo All") {
                                undoGroup(group)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.5))
                    .cornerRadius(8)
                }

                // Rule suggestions
                if !ruleSuggestions.isEmpty {
                    Text("Rule Suggestions")
                        .font(.subheadline.weight(.semibold))

                    ForEach(ruleSuggestions, id: \.domain) { suggestion in
                        HStack {
                            Text("Auto-\(suggestion.category.label.lowercased()) @\(suggestion.domain)?")
                                .font(.caption)
                            Spacer()
                            Button("Accept") {
                                confirmationPatternService?.acceptRuleSuggestion(
                                    accountID: unreviewed.first?.accountID ?? UUID(),
                                    domain: suggestion.domain,
                                    category: suggestion.category
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)

                            Button("Dismiss") {
                                confirmationPatternService?.dismissRuleSuggestion(
                                    accountID: unreviewed.first?.accountID ?? UUID(),
                                    domain: suggestion.domain,
                                    category: suggestion.category
                                )
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
            .padding()
        }
    }

    // MARK: - Computed Grouping

    private var categoryGroups: [CategoryGroup] {
        var groups: [GusEmailCategory: [AutoActDigestEntry]] = [:]
        for entry in unreviewed {
            guard let cat = entry.gusCategory else { continue }
            groups[cat, default: []].append(entry)
        }
        return groups.map { cat, entries in
            CategoryGroup(category: cat, entries: entries)
        }.sorted { $0.entries.count > $1.entries.count }
    }

    private var ruleSuggestions: [(domain: String, category: GusEmailCategory, score: Double)] {
        guard let svc = confirmationPatternService,
              let accountID = unreviewed.first?.accountID else { return [] }
        return svc.pendingRuleSuggestions(accountID: accountID)
    }

    // MARK: - Actions

    private func undoGroup(_ group: CategoryGroup) {
        guard let svc = syncService else { return }
        for entry in group.entries {
            entry.isUndone = true

            // Decrement pattern score (undo the auto-act confirmation)
            if let cat = entry.gusCategory {
                confirmationPatternService?.recordRejection(
                    accountID: entry.accountID,
                    fromAddress: entry.senderAddress,
                    originalCategory: cat,
                    aiConfidence: entry.aiConfidence
                )
            }

            // Move message back to inbox — use pushMove directly, NOT confirmNotJunk
            // (confirmNotJunk would whitelist the sender and double-decrement the score)
            let entryMsgID = entry.messageID
            let msgDesc = FetchDescriptor<EmailMessage>(
                predicate: #Predicate<EmailMessage> { $0.id == entryMsgID }
            )
            if let msg = try? modelContext.fetch(msgDesc).first {
                msg.gusCategory = .inbox
                msg.userConfirmedCategory = false
                // Move on server via pushMove (no whitelisting, no score changes)
                Task { await svc.pushMoveToInbox(message: msg) }
            }
        }
        try? modelContext.save()
    }
}

// MARK: - Supporting Types

private struct CategoryGroup {
    let category: GusEmailCategory
    let entries: [AutoActDigestEntry]

    var domainGroups: [DomainGroup] {
        var groups: [String: Int] = [:]
        for entry in entries {
            groups[entry.senderDomain, default: 0] += 1
        }
        return groups.map { DomainGroup(domain: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
    }
}

private struct DomainGroup: Identifiable {
    let domain: String
    let count: Int
    var id: String { domain }
}
