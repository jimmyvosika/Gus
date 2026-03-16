import Foundation
import SwiftData

enum EmailInboxFilter: String, CaseIterable {
    case all = "All"
    case inbox = "Inbox"
    case newsletters = "Newsletters"
    case orders = "Orders"
    case offers = "Offers"
    case junk = "Junk"
    case phishing = "Phishing"
    case unread = "Unread"
    case starred = "Starred"

    /// Map to GusEmailCategory for predicate building
    var gusCategory: GusEmailCategory? {
        switch self {
        case .inbox: .inbox
        case .newsletters: .newsletters
        case .orders: .orders
        case .offers: .offers
        case .junk: .junk
        case .phishing: .phishing
        case .all, .unread, .starred: nil
        }
    }
}

@Observable
final class EmailInboxViewModel {
    private let modelContext: ModelContext
    let syncService: EmailSyncService

    var selectedAccountID: UUID?
    var selectedFilter: EmailInboxFilter = .all
    var searchQuery: String = ""
    var selectedMessageID: UUID?
    var messages: [EmailMessage] = []

    var unreadCount: Int {
        messages.filter { !$0.isRead }.count
    }

    var accounts: [EmailAccount] {
        let descriptor = FetchDescriptor<EmailAccount>(
            sortBy: [SortDescriptor(\.emailAddress)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    init(modelContext: ModelContext, syncService: EmailSyncService) {
        self.modelContext = modelContext
        self.syncService = syncService
    }

    func refresh() {
        let predicate: Predicate<EmailMessage>

        switch selectedFilter {
        case .all:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isArchived }
            }
        case .inbox:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "inbox" && !$0.isArchived }
            } else {
                predicate = #Predicate { ($0.gusCategoryRaw == "inbox" || $0.gusCategoryRaw == "") && !$0.isArchived }
            }
        case .newsletters:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "newsletters" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "newsletters" }
            }
        case .orders:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "orders" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "orders" }
            }
        case .offers:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "offers" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "offers" }
            }
        case .junk:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && ($0.gusCategoryRaw == "junk" || $0.isSpam) }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "junk" || $0.isSpam }
            }
        case .phishing:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "phishing" }
            } else {
                predicate = #Predicate { $0.gusCategoryRaw == "phishing" }
            }
        case .unread:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && !$0.isRead && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isRead && !$0.isArchived }
            }
        case .starred:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.isStarred && !$0.isArchived }
            } else {
                predicate = #Predicate { $0.isStarred && !$0.isArchived }
            }
        }

        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        var results = (try? modelContext.fetch(descriptor)) ?? []

        if !searchQuery.isEmpty {
            let query = searchQuery.lowercased()
            results = results.filter {
                $0.subject.lowercased().contains(query) ||
                $0.fromAddress.lowercased().contains(query) ||
                $0.fromName.lowercased().contains(query) ||
                $0.snippet.lowercased().contains(query)
            }
        }

        messages = results
    }

    var selectedMessage: EmailMessage? {
        guard let id = selectedMessageID else { return nil }
        return messages.first(where: { $0.id == id })
    }

    // MARK: - Actions

    @MainActor
    func markAsRead(_ message: EmailMessage) {
        message.isRead = true
        try? modelContext.save()
        let svc = syncService
        Task { await svc.pushMarkRead(message: message, isRead: true) }
    }

    @MainActor
    func toggleStar(_ message: EmailMessage) {
        message.isStarred.toggle()
        try? modelContext.save()
        let flagged = message.isStarred
        let svc = syncService
        Task { await svc.pushSetFlag(message: message, flagged: flagged) }
    }

    @MainActor
    func archive(_ message: EmailMessage) {
        message.isArchived = true
        if selectedMessageID == message.id {
            selectedMessageID = nil
        }
        try? modelContext.save()
        let svc = syncService
        Task { await svc.pushArchive(message: message) }
        refresh()
    }

    @MainActor
    func delete(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.pushDelete(message: message) }
        modelContext.delete(message)
        if selectedMessageID == message.id {
            selectedMessageID = nil
        }
        try? modelContext.save()
        refresh()
    }

    // MARK: - Quick Actions

    func confirmJunk(_ message: EmailMessage) {
        message.gusCategory = .junk
        message.userConfirmedCategory = true
        message.isSpam = true
        try? modelContext.save()
        refresh()
    }

    func confirmNotJunk(_ message: EmailMessage) {
        message.gusCategory = .inbox
        message.userConfirmedCategory = true
        message.isSpam = false
        try? modelContext.save()
        refresh()
    }

    func confirmPhishing(_ message: EmailMessage) {
        message.gusCategory = .phishing
        message.userConfirmedCategory = true
        try? modelContext.save()
        refresh()
    }

    func blockSender(_ message: EmailMessage) {
        confirmPhishing(message)

        let addr = message.fromAddress.lowercased()
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let contact = try? modelContext.fetch(descriptor).first {
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
        } else {
            let contact = EmailContact(emailAddress: addr)
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
            contact.displayName = message.fromName
            modelContext.insert(contact)
        }
        try? modelContext.save()
    }

    func unreadCountFor(filter: EmailInboxFilter) -> Int {
        let predicate: Predicate<EmailMessage>
        switch filter {
        case .all: predicate = #Predicate { !$0.isRead && !$0.isArchived }
        case .inbox: predicate = #Predicate { !$0.isRead && ($0.gusCategoryRaw == "inbox" || $0.gusCategoryRaw == "") && !$0.isArchived }
        case .newsletters: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "newsletters" }
        case .orders: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "orders" }
        case .offers: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "offers" }
        case .junk: predicate = #Predicate { !$0.isRead && ($0.gusCategoryRaw == "junk" || $0.isSpam) }
        case .phishing: predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "phishing" }
        case .unread: predicate = #Predicate { !$0.isRead && !$0.isArchived }
        case .starred: predicate = #Predicate { !$0.isRead && $0.isStarred && !$0.isArchived }
        }
        let descriptor = FetchDescriptor<EmailMessage>(predicate: predicate)
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }
}
