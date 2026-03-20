import Foundation
import SwiftData
import os

@Observable
final class EmailFolderService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailFolderService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Folder Name Utilities

    static let wellKnownFolders: Set<String> = [
        "inbox", "junkemail", "deleteditems", "sentitems", "drafts", "archive",
        "outbox", "clutter", "conflicts", "localfailures", "serverfailures",
        "syncissues", "recoverableitemsdeletions"
    ]

    static func isWellKnownFolder(_ name: String) -> Bool {
        wellKnownFolders.contains(name.lowercased())
    }

    static func isGusFolder(_ displayName: String) -> Bool {
        displayName.hasPrefix("GUS - ")
    }

    /// Get the GUS server folder name for a category, or nil if it maps to an Outlook built-in folder
    static func gusFolderName(for category: GusEmailCategory) -> String? {
        switch category {
        case .newsletters: "GUS - Newsletters"
        case .offers: "GUS - Offers"
        case .orders: "GUS - Orders"
        case .junk: "GUS - Junk"
        case .phishing: "GUS - Phishing"
        case .inbox, .archived: nil
        }
    }

    // MARK: - Sync Folders

    /// Sync folder structure from provider. Creates/updates EmailFolder records.
    @MainActor
    func syncFolders(accountID: UUID, folderDTOs: [EmailFolderDTO]) {
        for dto in folderDTOs {
            let folderID = dto.folderID
            let descriptor = FetchDescriptor<EmailFolder>(
                predicate: #Predicate { $0.folderID == folderID }
            )

            if let existing = try? modelContext.fetch(descriptor).first {
                existing.displayName = dto.displayName
                existing.parentFolderID = dto.parentFolderID
                existing.messageCount = dto.totalItemCount
                existing.unreadCount = dto.unreadItemCount
                existing.lastSyncAt = Date()
            } else {
                let folder = EmailFolder(folderID: dto.folderID, accountID: accountID, displayName: dto.displayName)
                folder.parentFolderID = dto.parentFolderID
                folder.messageCount = dto.totalItemCount
                folder.unreadCount = dto.unreadItemCount
                folder.isGusManaged = Self.isGusFolder(dto.displayName)
                folder.lastSyncAt = Date()

                let nameLower = dto.displayName.lowercased()
                if nameLower == "inbox" { folder.wellKnownName = "inbox" }
                else if nameLower == "junk email" || nameLower == "junk" { folder.wellKnownName = "junkemail" }
                else if nameLower == "deleted items" || nameLower == "trash" { folder.wellKnownName = "deleteditems" }
                else if nameLower == "sent items" || nameLower == "sent" { folder.wellKnownName = "sentitems" }
                else if nameLower == "drafts" { folder.wellKnownName = "drafts" }
                else if nameLower == "archive" { folder.wellKnownName = "archive" }

                modelContext.insert(folder)
            }
        }
        try? modelContext.save()
        NotificationCenter.default.post(name: .emailFoldersSynced, object: nil)
    }

    /// Get all folders for an account, sorted by display name
    func foldersForAccount(_ accountID: UUID) -> [EmailFolder] {
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID },
            sortBy: [SortDescriptor(\.displayName)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Find the folder ID for a well-known folder (e.g., "junkemail")
    func wellKnownFolderID(accountID: UUID, wellKnownName: String) -> String? {
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID && $0.wellKnownName == wellKnownName }
        )
        return (try? modelContext.fetch(descriptor).first)?.folderID
    }

    /// Find or create a GUS-managed folder
    func gusFolderID(accountID: UUID, category: GusEmailCategory) -> String? {
        guard let folderName = Self.gusFolderName(for: category) else { return nil }
        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID && $0.displayName == folderName }
        )
        return (try? modelContext.fetch(descriptor).first)?.folderID
    }

    // MARK: - Folder Initialization

    /// Ensure all GUS folders exist on the server. Driven by GUSEmailFilter records with
    /// filterType == "gusCategory" — so adding a new smart folder automatically creates the
    /// corresponding "GUS - <name>" folder on Exchange. Idempotent — skips folders that already exist.
    @MainActor
    func ensureGusFoldersExist(accountID: UUID, accessToken: String, provider: any EmailProviderProtocol) async {
        do {
            let serverFolders = try await provider.listFolders(accessToken: accessToken)
            let existingNames = Set(serverFolders.map(\.displayName))

            // Derive required folder names from GUSEmailFilter records (dynamic, not hardcoded)
            let gusFilters = (try? modelContext.fetch(
                FetchDescriptor<GUSEmailFilter>(
                    predicate: #Predicate { $0.filterType == "gusCategory" }
                )
            )) ?? []

            for filter in gusFilters {
                let folderName = "GUS - \(filter.name)"

                if existingNames.contains(folderName) {
                    logger.info("GUS folder already exists: \(folderName)")
                    continue
                }

                do {
                    let created = try await provider.createFolder(
                        accessToken: accessToken,
                        displayName: folderName,
                        parentFolderID: nil
                    )

                    let folder = EmailFolder(folderID: created.folderID, accountID: accountID, displayName: folderName)
                    folder.isGusManaged = true
                    modelContext.insert(folder)

                    logger.info("Created GUS folder: \(folderName) (ID: \(created.folderID))")
                } catch {
                    logger.warning("Failed to create GUS folder \(folderName): \(error.localizedDescription)")
                }
            }

            try? modelContext.save()
        } catch {
            logger.error("Failed to list folders for GUS folder initialization: \(error.localizedDescription)")
        }
    }
}

extension Notification.Name {
    static let emailFoldersSynced = Notification.Name("gus.emailFoldersSynced")
}
