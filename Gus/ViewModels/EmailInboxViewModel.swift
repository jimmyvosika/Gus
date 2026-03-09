import Foundation
import SwiftData

enum EmailInboxFilter: String, CaseIterable {
    case all = "All"
    case personal = "Personal"
    case business = "Business"
    case newsletters = "Newsletters"
    case orders = "Orders"
    case spam = "Spam"
    case unread = "Unread"
    case starred = "Starred"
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
        var predicates: [Predicate<EmailMessage>] = []

        if let accountID = selectedAccountID {
            predicates.append(#Predicate { $0.accountID == accountID })
        }

        switch selectedFilter {
        case .all:
            predicates.append(#Predicate { !$0.isArchived })
        case .personal:
            predicates.append(#Predicate { $0.emailTypeRaw == "personal" && !$0.isArchived })
        case .business:
            predicates.append(#Predicate { $0.emailTypeRaw == "business" && !$0.isArchived })
        case .newsletters:
            predicates.append(#Predicate { $0.emailTypeRaw == "newsletter" && !$0.isArchived })
        case .orders:
            predicates.append(#Predicate { $0.isOrderConfirmation && !$0.isArchived })
        case .spam:
            predicates.append(#Predicate { $0.isSpam })
        case .unread:
            predicates.append(#Predicate { !$0.isRead && !$0.isArchived })
        case .starred:
            predicates.append(#Predicate { $0.isStarred && !$0.isArchived })
        }

        // SwiftData doesn't support combining predicates easily,
        // so we fetch with the filter predicate and do search in-memory.
        let predicate: Predicate<EmailMessage>
        switch selectedFilter {
        case .all:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isArchived }
            }
        case .personal:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.emailTypeRaw == "personal" && !$0.isArchived }
            } else {
                predicate = #Predicate { $0.emailTypeRaw == "personal" && !$0.isArchived }
            }
        case .business:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.emailTypeRaw == "business" && !$0.isArchived }
            } else {
                predicate = #Predicate { $0.emailTypeRaw == "business" && !$0.isArchived }
            }
        case .newsletters:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.emailTypeRaw == "newsletter" && !$0.isArchived }
            } else {
                predicate = #Predicate { $0.emailTypeRaw == "newsletter" && !$0.isArchived }
            }
        case .orders:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.isOrderConfirmation && !$0.isArchived }
            } else {
                predicate = #Predicate { $0.isOrderConfirmation && !$0.isArchived }
            }
        case .spam:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.isSpam }
            } else {
                predicate = #Predicate { $0.isSpam }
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

    func markAsRead(_ message: EmailMessage) {
        message.isRead = true
        try? modelContext.save()
    }

    func toggleStar(_ message: EmailMessage) {
        message.isStarred.toggle()
        try? modelContext.save()
    }

    func archive(_ message: EmailMessage) {
        message.isArchived = true
        if selectedMessageID == message.id {
            selectedMessageID = nil
        }
        try? modelContext.save()
        refresh()
    }

    func delete(_ message: EmailMessage) {
        modelContext.delete(message)
        if selectedMessageID == message.id {
            selectedMessageID = nil
        }
        try? modelContext.save()
        refresh()
    }

    func unreadCountFor(filter: EmailInboxFilter) -> Int {
        // Quick count without full fetch
        let predicate: Predicate<EmailMessage>
        switch filter {
        case .all: predicate = #Predicate { !$0.isRead && !$0.isArchived }
        case .personal: predicate = #Predicate { !$0.isRead && $0.emailTypeRaw == "personal" && !$0.isArchived }
        case .business: predicate = #Predicate { !$0.isRead && $0.emailTypeRaw == "business" && !$0.isArchived }
        case .newsletters: predicate = #Predicate { !$0.isRead && $0.emailTypeRaw == "newsletter" && !$0.isArchived }
        case .orders: predicate = #Predicate { !$0.isRead && $0.isOrderConfirmation && !$0.isArchived }
        case .spam: predicate = #Predicate { !$0.isRead && $0.isSpam }
        case .unread: predicate = #Predicate { !$0.isRead && !$0.isArchived }
        case .starred: predicate = #Predicate { !$0.isRead && $0.isStarred && !$0.isArchived }
        }
        let descriptor = FetchDescriptor<EmailMessage>(predicate: predicate)
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }
}
