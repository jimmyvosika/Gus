import Foundation

/// Data transfer object for email messages from providers.
struct EmailMessageDTO: Sendable {
    let id: String
    let threadID: String
    let fromAddress: String
    let fromName: String
    let toAddresses: [String]
    let ccAddresses: [String]
    let subject: String
    let bodyText: String
    let bodyHTML: String
    let snippet: String
    let isRead: Bool
    let isStarred: Bool
    let receivedAt: Date
    let hasUnsubscribeLink: Bool
    let unsubscribeURL: String?
    let parentFolderID: String
    var hasAttachments: Bool = false
}

struct AttachmentDTO: Sendable {
    let id: String
    let filename: String
    let contentType: String
    let fileSize: Int
    let isInline: Bool
}

/// Data for composing/sending an email.
struct EmailComposeData: Sendable {
    let toAddresses: [String]
    let ccAddresses: [String]
    let bccAddresses: [String]
    let subject: String
    let bodyText: String
    let bodyHTML: String
    var attachments: [ComposeAttachment] = []
    var inlineImages: [ComposeInlineImage] = []

    /// Total size of all regular attachments in bytes.
    var totalAttachmentSize: Int {
        attachments.reduce(0) { $0 + $1.fileSize }
    }
}

/// User profile returned after authentication.
struct EmailUserProfile: Sendable {
    let emailAddress: String
    let displayName: String
}

/// Fetch result with pagination support.
struct EmailFetchResult: Sendable {
    let messages: [EmailMessageDTO]
    let nextPageToken: String?
}

/// DTO for email folder metadata.
struct EmailFolderDTO: Sendable {
    let folderID: String
    let displayName: String
    let parentFolderID: String
    let totalItemCount: Int
    let unreadItemCount: Int
}

/// Result from a delta sync query. Contains new/modified messages, removed message IDs, and the next delta token.
struct DeltaSyncResult: Sendable {
    /// New or modified messages in this delta batch
    let messages: [EmailMessageDTO]
    /// Provider message IDs that were removed from this folder (moved or deleted)
    let removedIDs: [String]
    /// The delta token URL for the next incremental sync. Store this per-folder.
    let deltaLink: String
    /// If non-nil, there are more pages — call fetchDelta with this as the deltaLink to get the next page.
    let nextPageLink: String?
}

/// Abstraction over email providers (Gmail, Outlook).
protocol EmailProviderProtocol: Sendable {
    // MARK: - Capabilities

    /// Whether provider supports server-side read/unread state mutation.
    var supportsMarkRead: Bool { get }
    /// Whether provider supports server-side star/flag mutation.
    var supportsFlagging: Bool { get }
    /// Whether provider supports moving between server folders.
    var supportsFolderMove: Bool { get }
    /// Whether provider supports permanent delete.
    var supportsPermanentDelete: Bool { get }

    /// Fetch messages, optionally since a given date or using a page token.
    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult

    /// Fetch full detail for a single message.
    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO

    /// Mark a message as read or unread.
    func markRead(accessToken: String, messageID: String, isRead: Bool) async throws

    /// Set or clear the flag (star) on a message.
    func setFlag(accessToken: String, messageID: String, flagged: Bool) async throws

    /// Whether this provider supports delta sync. If false, the sync service uses fetchMessages instead.
    var supportsDeltaSync: Bool { get }

    /// Fetch changes since the last delta token. If deltaLink is nil, performs initial full fetch for the folder.
    /// Use $select to limit fields. Follow nextPageLink until deltaLink is returned.
    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult

    /// Archive a message.
    func archive(accessToken: String, messageID: String) async throws

    /// Delete a message (move to trash).
    func delete(accessToken: String, messageID: String) async throws

    /// Star/flag a message.
    func star(accessToken: String, messageID: String) async throws

    /// Send a new email.
    func send(accessToken: String, data: EmailComposeData) async throws

    /// Reply to an existing email thread.
    func reply(accessToken: String, messageID: String, data: EmailComposeData) async throws

    /// Get the authenticated user's profile.
    func getUserProfile(accessToken: String) async throws -> EmailUserProfile

    /// Fetch authentication and security-related headers for a message.
    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String]

    /// List all mail folders for the account.
    func listFolders(accessToken: String) async throws -> [EmailFolderDTO]

    /// Move a message to a different folder. Returns the new message ID (may change on move).
    func moveMessage(accessToken: String, messageID: String, destinationFolderID: String) async throws -> String

    /// Report a message as junk/phishing and optionally move to junk folder.
    func markAsJunk(accessToken: String, messageID: String, moveToJunk: Bool) async throws

    /// Permanently delete a message (not recoverable).
    func permanentDelete(accessToken: String, messageID: String) async throws

    /// Create a new mail folder. Returns the created folder.
    func createFolder(accessToken: String, displayName: String, parentFolderID: String?) async throws -> EmailFolderDTO

    /// Fetch attachment metadata for a message.
    func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO]

    /// Download attachment bytes.
    func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data
}

extension EmailProviderProtocol {
    var supportsMarkRead: Bool { true }
    var supportsFlagging: Bool { true }
    var supportsFolderMove: Bool { true }
    var supportsPermanentDelete: Bool { true }

    var supportsDeltaSync: Bool { false }

    func fetchDelta(accessToken: String, folderID: String, deltaLink: String?) async throws -> DeltaSyncResult {
        throw EmailProviderError.apiError(501, "Delta sync not supported by this provider")
    }

    func fetchAttachmentMetadata(accessToken: String, messageID: String) async throws -> [AttachmentDTO] { [] }

    func downloadAttachment(accessToken: String, messageID: String, attachmentID: String) async throws -> Data {
        throw EmailProviderError.apiError(501, "Attachment download not supported")
    }
}
