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

struct SenderGroup: Identifiable {
    let id: String  // domain
    let domain: String
    let senderAddresses: [String]
    let messages: [EmailMessage]
    var count: Int { messages.count }
}

@Observable
final class EmailInboxViewModel {
    private let modelContext: ModelContext
    let syncService: EmailSyncService

    var selectedAccountID: UUID?
    var selectedFilter: EmailInboxFilter = .all
    var selectedFolder: EmailFolder? = nil
    var searchQuery: String = ""
    var selectedMessageIDs: Set<UUID> = []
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
        // Folder-based selection takes priority over GUS filter
        if let folder = selectedFolder {
            let folderID = folder.folderID
            let predicate: Predicate<EmailMessage>
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && $0.serverFolderID == folderID }
            } else {
                predicate = #Predicate { $0.serverFolderID == folderID }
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
            return
        }

        let predicate: Predicate<EmailMessage>

        switch selectedFilter {
        case .all:
            if let accountID = selectedAccountID {
                predicate = #Predicate { $0.accountID == accountID && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isArchived }
            }
        case .inbox:
            if selectedAccountID == nil {
                messages = fetchUnifiedInboxMessages(searchQuery: searchQuery)
                return
            }
            if let folderID = inboxFolderID(accountID: selectedAccountID) {
                if let accountID = selectedAccountID {
                    let acctID = accountID
                    predicate = #Predicate { $0.accountID == acctID && $0.serverFolderID == folderID && !$0.isArchived }
                } else {
                    predicate = #Predicate { $0.serverFolderID == folderID && !$0.isArchived }
                }
            } else {
                if let accountID = selectedAccountID {
                    predicate = #Predicate { $0.accountID == accountID && $0.gusCategoryRaw == "inbox" && !$0.isArchived }
                } else {
                    predicate = #Predicate { $0.gusCategoryRaw == "inbox" && !$0.isArchived }
                }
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

    private func fetchUnifiedInboxMessages(searchQuery: String) -> [EmailMessage] {
        let inboxDescriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.wellKnownName == "inbox" }
        )
        let folders = (try? modelContext.fetch(inboxDescriptor)) ?? []
        let inboxIDsByAccount = Dictionary(grouping: folders, by: \.accountID)
            .compactMapValues { $0.first?.folderID }

        let messagesDescriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { !$0.isArchived },
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        var results = (try? modelContext.fetch(messagesDescriptor)) ?? []

        results = results.filter { message in
            if let inboxFolderID = inboxIDsByAccount[message.accountID] {
                return message.serverFolderID == inboxFolderID
            }
            return message.gusCategoryRaw == "inbox"
        }

        if !searchQuery.isEmpty {
            let query = searchQuery.lowercased()
            results = results.filter {
                $0.subject.lowercased().contains(query) ||
                $0.fromAddress.lowercased().contains(query) ||
                $0.fromName.lowercased().contains(query) ||
                $0.snippet.lowercased().contains(query)
            }
        }

        return results.sorted {
            if $0.receivedAt == $1.receivedAt {
                return "\($0.accountID.uuidString)-\($0.providerMessageID)" >
                "\($1.accountID.uuidString)-\($1.providerMessageID)"
            }
            return $0.receivedAt > $1.receivedAt
        }
    }

    var selectedMessage: EmailMessage? {
        guard selectedMessageIDs.count == 1, let id = selectedMessageIDs.first else { return nil }
        return messages.first(where: { $0.id == id })
    }

    func selectAll() {
        selectedMessageIDs = Set(messages.map(\.id))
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
        selectedMessageIDs.remove(message.id)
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
        selectedMessageIDs.remove(message.id)
        try? modelContext.save()
        refresh()
    }

    @MainActor
    func moveToFolder(_ message: EmailMessage, folder: EmailFolder) {
        let destID = folder.folderID
        let svc = syncService
        Task { await svc.pushMove(message: message, destinationFolderID: destID) }
        refresh()
    }

    @MainActor
    func applyGUSFilter(_ filter: GUSEmailFilter, to message: EmailMessage, in context: ModelContext) {
        switch filter.filterType {
        case "gusCategory":
            message.gusCategoryRaw = filter.categoryRaw
        case "starred":
            message.isStarred = true
        default:
            break
        }
        try? context.save()
        refresh()
    }

    // MARK: - Quick Actions

    @MainActor
    func confirmJunk(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.confirmJunk(message: message) }
        selectedMessageIDs.remove(message.id)
        refresh()
    }

    @MainActor
    func confirmNotJunk(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.confirmNotJunk(message: message) }
        refresh()
    }

    @MainActor
    func confirmPhishing(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.confirmPhishing(message: message) }
        selectedMessageIDs.remove(message.id)
        refresh()
    }

    @MainActor
    func blockSender(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.blockSender(message: message) }
        selectedMessageIDs.remove(message.id)
        refresh()
    }

    @MainActor
    func confirmCategory(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.confirmCategory(message: message) }
        refresh()
    }

    // MARK: - Batch Confirmation

    /// Categories eligible for batch confirmation. Phishing is excluded (too destructive).
    static let batchEligibleCategories: Set<GusEmailCategory> = [.junk, .newsletters, .orders, .offers]

    /// Group unconfirmed messages in a category by sender domain.
    func senderGroups(for category: GusEmailCategory) -> [SenderGroup] {
        let categoryRaw = category.rawValue
        let desc: FetchDescriptor<EmailMessage>
        if let selectedAccountID {
            desc = FetchDescriptor<EmailMessage>(
                predicate: #Predicate<EmailMessage> {
                    $0.accountID == selectedAccountID &&
                    $0.gusCategoryRaw == categoryRaw &&
                    $0.userConfirmedCategory == false
                },
                sortBy: [SortDescriptor(\.fromAddress)]
            )
        } else {
            desc = FetchDescriptor<EmailMessage>(
                predicate: #Predicate<EmailMessage> {
                    $0.gusCategoryRaw == categoryRaw &&
                    $0.userConfirmedCategory == false
                },
                sortBy: [SortDescriptor(\.fromAddress)]
            )
        }
        guard let messages = try? modelContext.fetch(desc) else { return [] }

        var grouped: [String: (addresses: Set<String>, messages: [EmailMessage])] = [:]
        for msg in messages {
            let domain = msg.fromAddress.lowercased().components(separatedBy: "@").last ?? ""
            if var existing = grouped[domain] {
                existing.addresses.insert(msg.fromAddress.lowercased())
                existing.messages.append(msg)
                grouped[domain] = existing
            } else {
                grouped[domain] = (addresses: [msg.fromAddress.lowercased()], messages: [msg])
            }
        }

        return grouped.map { domain, value in
            SenderGroup(
                id: domain,
                domain: domain,
                senderAddresses: Array(value.addresses).sorted(),
                messages: value.messages
            )
        }.sorted { $0.count > $1.count }
    }

    /// Confirm all messages in a sender group.
    @MainActor
    func confirmSenderGroup(group: SenderGroup, category: GusEmailCategory) {
        let svc = syncService
        for message in group.messages {
            if category == .junk {
                Task { await svc.confirmJunk(message: message) }
            } else {
                Task { await svc.confirmCategory(message: message) }
            }
        }
        refresh()
    }

    /// Confirm all unconfirmed messages in a folder (batch).
    @MainActor
    func confirmAllInFolder(category: GusEmailCategory) {
        guard Self.batchEligibleCategories.contains(category) else { return }
        let groups = senderGroups(for: category)
        for group in groups {
            confirmSenderGroup(group: group, category: category)
        }
    }

    // MARK: - Inbox Folder Helpers

    /// Resolves the Exchange folder ID for the "inbox" well-known folder.
    /// Used to scope the Inbox Smart Folder count to messages physically in the Inbox,
    /// rather than all unclassified messages from any folder (deleted, junk, etc.).
    private func inboxFolderID(accountID: UUID?) -> String? {
        var descriptor: FetchDescriptor<EmailFolder>
        if let accountID {
            descriptor = FetchDescriptor<EmailFolder>(
                predicate: #Predicate { $0.accountID == accountID && $0.wellKnownName == "inbox" }
            )
        } else {
            descriptor = FetchDescriptor<EmailFolder>(
                predicate: #Predicate { $0.wellKnownName == "inbox" }
            )
        }
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first?.folderID
    }

    func unreadCountFor(filter: EmailInboxFilter) -> Int {
        let predicate: Predicate<EmailMessage>
        switch filter {
        case .all:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isRead && !$0.isArchived }
            }
        case .inbox:
            if let folderID = inboxFolderID(accountID: selectedAccountID) {
                if let selectedAccountID {
                    predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.serverFolderID == folderID && !$0.isArchived }
                } else {
                    predicate = #Predicate { !$0.isRead && $0.serverFolderID == folderID && !$0.isArchived }
                }
            } else {
                if let selectedAccountID {
                    predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.gusCategoryRaw == "inbox" && !$0.isArchived }
                } else {
                    predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "inbox" && !$0.isArchived }
                }
            }
        case .newsletters:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.gusCategoryRaw == "newsletters" }
            } else {
                predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "newsletters" }
            }
        case .orders:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.gusCategoryRaw == "orders" }
            } else {
                predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "orders" }
            }
        case .offers:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.gusCategoryRaw == "offers" }
            } else {
                predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "offers" }
            }
        case .junk:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && ($0.gusCategoryRaw == "junk" || $0.isSpam) }
            } else {
                predicate = #Predicate { !$0.isRead && ($0.gusCategoryRaw == "junk" || $0.isSpam) }
            }
        case .phishing:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.gusCategoryRaw == "phishing" }
            } else {
                predicate = #Predicate { !$0.isRead && $0.gusCategoryRaw == "phishing" }
            }
        case .unread:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isRead && !$0.isArchived }
            }
        case .starred:
            if let selectedAccountID {
                predicate = #Predicate { $0.accountID == selectedAccountID && !$0.isRead && $0.isStarred && !$0.isArchived }
            } else {
                predicate = #Predicate { !$0.isRead && $0.isStarred && !$0.isArchived }
            }
        }
        let descriptor = FetchDescriptor<EmailMessage>(predicate: predicate)
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }

    /// Total message count (read + unread) for the Inbox smart folder dual-count display
    func totalCountFor(filter: EmailInboxFilter) -> Int {
        let predicate: Predicate<EmailMessage>
        switch filter {
        case .inbox:
            if let folderID = inboxFolderID(accountID: selectedAccountID) {
                if let selectedAccountID {
                    predicate = #Predicate { $0.accountID == selectedAccountID && $0.serverFolderID == folderID && !$0.isArchived }
                } else {
                    predicate = #Predicate { $0.serverFolderID == folderID && !$0.isArchived }
                }
            } else {
                if let selectedAccountID {
                    predicate = #Predicate { $0.accountID == selectedAccountID && $0.gusCategoryRaw == "inbox" && !$0.isArchived }
                } else {
                    predicate = #Predicate { $0.gusCategoryRaw == "inbox" && !$0.isArchived }
                }
            }
        default:
            return 0 // only used for inbox
        }
        let descriptor = FetchDescriptor<EmailMessage>(predicate: predicate)
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }
}
