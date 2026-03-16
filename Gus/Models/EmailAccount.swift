import Foundation
import SwiftData

@Model
final class EmailAccount {
    var id: UUID = UUID()
    var emailAddress: String = ""
    var displayName: String = ""
    var providerRaw: String = EmailProvider.gmail.rawValue
    /// Encrypted access token data
    var accessTokenData: Data? = nil
    /// Encrypted refresh token data
    var refreshTokenData: Data? = nil
    var tokenExpiresAt: Date? = nil
    var syncStatusRaw: String = EmailSyncStatus.idle.rawValue
    var lastSyncAt: Date? = nil
    var isActive: Bool = true
    /// Opaque sync cursor for incremental fetches (provider-specific)
    var syncCursor: String? = nil
    var consecutiveErrors: Int = 0
    /// When initial full sync completed — messages after this are "new" and eligible for auto-classification
    var initialSyncCompletedAt: Date? = nil
    var createdAt: Date = Date()

    var provider: EmailProvider {
        get { EmailProvider(rawValue: providerRaw) ?? .gmail }
        set { providerRaw = newValue.rawValue }
    }

    var syncStatus: EmailSyncStatus {
        get { EmailSyncStatus(rawValue: syncStatusRaw) ?? .idle }
        set { syncStatusRaw = newValue.rawValue }
    }

    init(emailAddress: String, provider: EmailProvider) {
        self.id = UUID()
        self.emailAddress = emailAddress
        self.providerRaw = provider.rawValue
        self.createdAt = Date()
    }
}
