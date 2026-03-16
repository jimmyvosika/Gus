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
}

/// Data for composing/sending an email.
struct EmailComposeData: Sendable {
    let toAddresses: [String]
    let ccAddresses: [String]
    let bccAddresses: [String]
    let subject: String
    let bodyText: String
    let bodyHTML: String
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

/// Abstraction over email providers (Gmail, Outlook).
protocol EmailProviderProtocol: Sendable {
    /// Fetch messages, optionally since a given date or using a page token.
    func fetchMessages(accessToken: String, since: Date?, pageToken: String?) async throws -> EmailFetchResult

    /// Fetch full detail for a single message.
    func fetchMessageDetail(accessToken: String, messageID: String) async throws -> EmailMessageDTO

    /// Mark a message as read.
    func markAsRead(accessToken: String, messageID: String) async throws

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
}
