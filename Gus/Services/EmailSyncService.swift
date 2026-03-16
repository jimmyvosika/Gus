import Foundation
import SwiftData
import Combine
import os

extension Notification.Name {
    static let emailSyncDidComplete = Notification.Name("EmailSyncDidComplete")
}

/// Background email sync engine. Polls connected accounts every 90 seconds.
@Observable
final class EmailSyncService: @unchecked Sendable {
    private(set) var isSyncing: Bool = false
    private(set) var lastSyncAt: Date? = nil
    private(set) var lastError: String? = nil
    private(set) var lastSyncNewCount: Int = 0
    private(set) var syncProgress: String = ""

    private let modelContext: ModelContext
    private let oauthService: OAuthService
    private let logger = Logger(subsystem: "com.gus", category: "EmailSyncService")
    private var timer: AnyCancellable?

    /// Threat filter pipeline — injected after construction
    var threatPipeline: ThreatFilterPipeline?

    /// Folder service for syncing server folders
    var folderService: EmailFolderService?

    /// Sync interval in seconds
    static let syncInterval: TimeInterval = 90

    /// Max consecutive errors before marking account as error
    static let maxConsecutiveErrors = 3

    init(modelContext: ModelContext, oauthService: OAuthService) {
        self.modelContext = modelContext
        self.oauthService = oauthService
    }

    /// Start the background sync timer.
    func startPolling() {
        timer = Timer.publish(every: Self.syncInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                Task { await self.syncAllAccounts() }
            }
        // Immediate first sync
        Task { await syncAllAccounts() }
    }

    /// Stop the background sync timer.
    func stopPolling() {
        timer?.cancel()
        timer = nil
    }

    /// Sync all active accounts.
    @MainActor
    func syncAllAccounts() async {
        guard !isSyncing else { return }
        isSyncing = true
        lastSyncNewCount = 0
        syncProgress = "Connecting..."
        defer {
            isSyncing = false
            syncProgress = ""
            NotificationCenter.default.post(name: .emailSyncDidComplete, object: nil)
        }

        let accounts = fetchActiveAccounts()
        for (i, account) in accounts.enumerated() {
            syncProgress = accounts.count > 1
                ? "Syncing \(account.emailAddress) (\(i + 1)/\(accounts.count))..."
                : "Syncing \(account.emailAddress)..."
            await syncAccount(account)
        }
        lastSyncAt = Date()
    }

    /// Sync a single account.
    @MainActor
    func syncAccount(_ account: EmailAccount) async {
        guard let accessToken = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            logger.warning("No access token for account \(account.emailAddress)")
            return
        }

        // Extract values needed for async calls before crossing isolation boundaries
        let providerType = account.provider
        let lastSync = account.lastSyncAt
        let tokenExpiry = account.tokenExpiresAt
        let refreshData = account.refreshTokenData.flatMap({ String(data: $0, encoding: .utf8) })
        let accountID = account.id

        account.syncStatus = .syncing
        try? modelContext.save()

        let provider: any EmailProviderProtocol = switch providerType {
        case .gmail: GmailProvider()
        case .outlook: OutlookProvider()
        }

        do {
            // Check token expiry and refresh if needed
            var token = accessToken
            if let expiry = tokenExpiry, expiry < Date() {
                guard let refresh = refreshData else {
                    throw EmailProviderError.unauthorized
                }
                let tokenResponse = try await oauthService.refreshToken(provider: providerType, refreshToken: refresh)
                token = tokenResponse.accessToken
                account.accessTokenData = tokenResponse.accessToken.data(using: .utf8)
                if let newRefresh = tokenResponse.refreshToken {
                    account.refreshTokenData = newRefresh.data(using: .utf8)
                }
                account.tokenExpiresAt = Date().addingTimeInterval(Double(tokenResponse.expiresIn))
                try? modelContext.save()
            }

            // Sync folder structure
            if let folderSvc = folderService {
                do {
                    let folderDTOs = try await provider.listFolders(accessToken: token)
                    await folderSvc.syncFolders(accountID: account.id, folderDTOs: folderDTOs)
                } catch {
                    logger.warning("Failed to sync folders for \(account.emailAddress): \(error.localizedDescription)")
                }
            }

            // Fetch new messages
            let result = try await provider.fetchMessages(
                accessToken: token,
                since: lastSync,
                pageToken: nil
            )

            // Deduplicate and save
            var newCount = 0
            for dto in result.messages {
                if !messageExists(providerMessageID: dto.id, accountID: account.id) {
                    let msg = EmailMessage(providerMessageID: dto.id, accountID: account.id)
                    msg.threadID = dto.threadID
                    msg.fromAddress = dto.fromAddress
                    msg.fromName = dto.fromName
                    msg.toAddresses = dto.toAddresses
                    msg.ccAddresses = dto.ccAddresses
                    msg.subject = dto.subject
                    msg.bodyText = dto.bodyText
                    msg.bodyHTML = dto.bodyHTML
                    msg.snippet = dto.snippet
                    msg.isRead = dto.isRead
                    msg.isStarred = dto.isStarred
                    msg.receivedAt = dto.receivedAt
                    msg.hasUnsubscribeLink = dto.hasUnsubscribeLink
                    msg.unsubscribeURL = dto.unsubscribeURL ?? ""
                    msg.serverFolderID = dto.parentFolderID
                    modelContext.insert(msg)
                    newCount += 1

                    // Update or create contact
                    updateContact(emailAddress: dto.fromAddress, displayName: dto.fromName)

                    // Threat assessment
                    syncProgress = "Assessing message \(newCount) from \(dto.fromName.isEmpty ? dto.fromAddress : dto.fromName)..."
                    if let pipeline = threatPipeline {
                        var rawHeaders: [String: String] = [:]
                        do {
                            rawHeaders = try await provider.fetchRawHeaders(accessToken: token, messageID: dto.id)
                        } catch {
                            logger.warning("Failed to fetch headers for \(dto.id): \(error.localizedDescription)")
                        }

                        let addr = dto.fromAddress.lowercased()
                        let contactDescriptor = FetchDescriptor<EmailContact>(
                            predicate: #Predicate { $0.emailAddress == addr }
                        )
                        let contact = try? modelContext.fetch(contactDescriptor).first

                        let _ = await pipeline.assess(
                            message: msg,
                            rawHeaders: rawHeaders,
                            contact: contact,
                            modelContext: modelContext
                        )
                    }

                    // Auto-assign smart folder category
                    msg.assignGusCategory()
                }
            }

            // Update account sync cursor
            account.syncCursor = result.nextPageToken
            account.lastSyncAt = Date()
            account.syncStatus = .idle
            account.consecutiveErrors = 0
            try? modelContext.save()

            lastSyncNewCount += newCount
            if newCount > 0 {
                logger.info("Synced \(newCount) new messages for \(account.emailAddress)")
            }
            lastError = nil

        } catch let error as EmailProviderError where error.localizedDescription.contains("Authentication") {
            logger.error("Auth error syncing \(account.emailAddress): \(error)")
            account.consecutiveErrors += 1
            if account.consecutiveErrors >= Self.maxConsecutiveErrors {
                account.syncStatus = .error
            } else {
                account.syncStatus = .idle
            }
            try? modelContext.save()
            lastError = error.localizedDescription
        } catch {
            logger.error("Sync error for \(account.emailAddress): \(error)")
            account.consecutiveErrors += 1
            if account.consecutiveErrors >= Self.maxConsecutiveErrors {
                account.syncStatus = .error
            } else {
                account.syncStatus = .idle
            }
            try? modelContext.save()
            lastError = error.localizedDescription
        }
    }

    /// Get the user's email address from the provider for a newly connected account.
    @MainActor
    func fetchUserProfile(for account: EmailAccount) async {
        guard let accessToken = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else { return }
        let providerType = account.provider
        let provider: any EmailProviderProtocol = switch providerType {
        case .gmail: GmailProvider()
        case .outlook: OutlookProvider()
        }
        do {
            let profile = try await provider.getUserProfile(accessToken: accessToken)
            account.emailAddress = profile.emailAddress
            account.displayName = profile.displayName
            try? modelContext.save()
        } catch {
            logger.error("Failed to fetch profile for account: \(error)")
        }
    }

    // MARK: - Helpers

    func providerFor(_ account: EmailAccount) -> any EmailProviderProtocol {
        switch account.provider {
        case .gmail: GmailProvider()
        case .outlook: OutlookProvider()
        }
    }

    private func fetchActiveAccounts() -> [EmailAccount] {
        let descriptor = FetchDescriptor<EmailAccount>(
            predicate: #Predicate { $0.isActive }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func messageExists(providerMessageID: String, accountID: UUID) -> Bool {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.providerMessageID == providerMessageID && $0.accountID == accountID
            }
        )
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    private func updateContact(emailAddress: String, displayName: String) {
        let addr = emailAddress.lowercased()
        let descriptor = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.contactCount += 1
            existing.lastContactedAt = Date()
            if !displayName.isEmpty { existing.displayName = displayName }
        } else {
            let contact = EmailContact(emailAddress: addr)
            contact.displayName = displayName
            contact.contactCount = 1
            contact.lastContactedAt = Date()
            modelContext.insert(contact)
        }
    }
}
