import Foundation
import SwiftData

@MainActor
final class UnifiedInboxQueryService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func fetchUnifiedInboxMessages(searchQuery: String) -> [EmailMessage] {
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
        var messages = (try? modelContext.fetch(messagesDescriptor)) ?? []

        messages = messages.filter { message in
            if let inboxFolderID = inboxIDsByAccount[message.accountID] {
                return message.serverFolderID == inboxFolderID
            }
            return message.gusCategoryRaw == "inbox"
        }

        if !searchQuery.isEmpty {
            let query = searchQuery.lowercased()
            messages = messages.filter {
                $0.subject.lowercased().contains(query) ||
                $0.fromAddress.lowercased().contains(query) ||
                $0.fromName.lowercased().contains(query) ||
                $0.snippet.lowercased().contains(query)
            }
        }

        return messages.sorted {
            if $0.receivedAt == $1.receivedAt {
                return "\($0.accountID.uuidString)-\($0.providerMessageID)" >
                "\($1.accountID.uuidString)-\($1.providerMessageID)"
            }
            return $0.receivedAt > $1.receivedAt
        }
    }
}
