import Foundation
import SwiftData

@Model
final class EmailFolder {
    var id: UUID = UUID()
    /// Server-provided folder ID (e.g., Outlook AAMk...)
    var folderID: String = ""
    /// Account this folder belongs to
    var accountID: UUID = UUID()
    /// Display name (e.g., "Inbox", "Junk Email", "GUS-Newsletters")
    var displayName: String = ""
    /// Parent folder ID for nested folders (empty = top-level)
    var parentFolderID: String = ""
    /// Well-known folder name: inbox, junkemail, deleteditems, archive, sentitems, drafts
    var wellKnownName: String = ""
    /// Whether GUS created this folder
    var isGusManaged: Bool = false
    /// Total messages in this folder (from server)
    var messageCount: Int = 0
    /// Unread messages in this folder (from server)
    var unreadCount: Int = 0
    /// Last time this folder was synced
    var lastSyncAt: Date? = nil
    /// Delta sync token URL for incremental sync
    var deltaLink: String = ""

    /// Whether this is a well-known system folder
    var isWellKnown: Bool { !wellKnownName.isEmpty }

    init() {
        self.id = UUID()
    }

    init(folderID: String, accountID: UUID, displayName: String) {
        self.id = UUID()
        self.folderID = folderID
        self.accountID = accountID
        self.displayName = displayName
    }
}
