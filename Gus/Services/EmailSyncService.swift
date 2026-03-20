import Foundation
import SwiftData
import Combine
import os

extension Notification.Name {
    static let emailSyncDidComplete = Notification.Name("EmailSyncDidComplete")
    static let junkFolderNotFound = Notification.Name("com.gus.email.junkFolderNotFound")
    static let emailCommandDidExecute = Notification.Name("com.gus.email.commandDidExecute")
    static let automationRunsDidChange = Notification.Name("com.gus.email.automationRunsDidChange")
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

    /// Confirmation pattern service for progressive autonomy
    var confirmationPatternService: ConfirmationPatternService?

    nonisolated(unsafe) private var _automationTriggerService: AutomationTriggerService?
    @MainActor private var automationTriggerService: AutomationTriggerService {
        if let svc = _automationTriggerService { return svc }
        let svc = AutomationTriggerService(modelContext: modelContext)
        _automationTriggerService = svc
        return svc
    }

    /// Attachment service for downloading and managing email attachments
    nonisolated(unsafe) private var _attachmentService: EmailAttachmentService?
    @MainActor private var attachmentService: EmailAttachmentService {
        if let svc = _attachmentService { return svc }
        let svc = EmailAttachmentService(modelContext: modelContext)
        _attachmentService = svc
        return svc
    }

    nonisolated(unsafe) private var _mutationPipeline: EmailMutationPipeline?
    @MainActor private var mutationPipeline: EmailMutationPipeline {
        if let pipeline = _mutationPipeline { return pipeline }
        let pipeline = EmailMutationPipeline(
            modelContext: modelContext,
            folderService: folderService
        ) { [weak self] accountID in
            guard let self else { return nil }
            let descriptor = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
            guard let account = try? self.modelContext.fetch(descriptor).first,
                  let token = self.accessToken(for: account) else {
                return nil
            }
            return EmailMutationProviderContext(
                provider: self.providerFor(account),
                accessToken: token,
                failureFallback: { [weak self] action in
                    self?.queueAction(action)
                }
            )
        }
        _mutationPipeline = pipeline
        return pipeline
    }

    /// Queue of failed server actions awaiting retry
    private var pendingActions: [PendingEmailAction] = []
    /// Provider message IDs of messages GUS just moved — suppress @removed events for these
    private var pendingMoveIDs: Set<String> = []
    /// Tracks how many cycles each pending move ID has survived without being consumed
    private var pendingMoveIDAge: [String: Int] = [:]
    /// How many pending actions are queued (for UI indicator)
    var pendingActionCount: Int { pendingActions.count }
    /// Sync cycle counter for tiered folder sync frequency
    private var syncCycleCount: Int = 0

    private static let pendingActionsPath: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appending(path: "GUS/pending-email-actions.json")
    }()

    /// Sync interval in seconds
    static let syncInterval: TimeInterval = 90

    /// Max consecutive errors before marking account as error
    static let maxConsecutiveErrors = 3

    init(modelContext: ModelContext, oauthService: OAuthService) {
        self.modelContext = modelContext
        self.oauthService = oauthService
        loadPendingActions()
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
        // Prune old digest entries (30-day retention)
        pruneOldDigestEntries()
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

            // Resolve placeholder email/display-name set during OAuth — uses the live (possibly refreshed) token
            if account.emailAddress == "Fetching..." || account.emailAddress.isEmpty {
                do {
                    let profile = try await provider.getUserProfile(accessToken: token)
                    account.emailAddress = profile.emailAddress
                    account.displayName = profile.displayName
                    try? modelContext.save()
                } catch {
                    logger.error("Failed to resolve account email: \(error.localizedDescription)")
                }
            }

            // Ensure GUS folders exist on every sync (idempotent — skips already-existing folders).
            // Running every cycle lets newly added Smart Folders get created on Exchange promptly.
            if let folderSvc = folderService, provider.supportsDeltaSync {
                await folderSvc.ensureGusFoldersExist(
                    accountID: account.id,
                    accessToken: token,
                    provider: provider
                )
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

            // Track new messages for UI reporting
            var newCount = 0

            // Delta sync for delta-capable providers
            if provider.supportsDeltaSync {
                // Flush pending action queue
                await flushPendingActions(provider: provider, accessToken: token, accountID: account.id)

                let isInitialSync = account.initialSyncCompletedAt == nil
                syncCycleCount += 1

                // Get all folders for this account
                let acctID = account.id
                let folderDescriptor = FetchDescriptor<EmailFolder>(
                    predicate: #Predicate { $0.accountID == acctID }
                )
                let folders = (try? modelContext.fetch(folderDescriptor)) ?? []

                for folder in folders {
                    // Priority folders (inbox + GUS) sync every cycle
                    // Other folders sync every 5th cycle
                    let isPriority = folder.wellKnownName == "inbox" || folder.isGusManaged
                    if !isPriority && !isInitialSync && syncCycleCount % 5 != 0 {
                        continue
                    }

                    newCount += await syncFolderDelta(
                        folder: folder,
                        provider: provider,
                        accessToken: token,
                        accountID: account.id,
                        isInitialSync: isInitialSync
                    )
                }

                if isInitialSync {
                    account.initialSyncCompletedAt = Date()
                    logger.info("Initial sync complete for \(account.emailAddress)")
                }

                // Age and prune stale pending move IDs (not consumed within 10 cycles)
                for id in pendingMoveIDs {
                    pendingMoveIDAge[id, default: 0] += 1
                    if pendingMoveIDAge[id, default: 0] > 10 {
                        pendingMoveIDs.remove(id)
                        pendingMoveIDAge.removeValue(forKey: id)
                    }
                }
            } else {
                // Legacy sync for non-delta providers (Gmail)
                let result = try await provider.fetchMessages(
                    accessToken: token,
                    since: lastSync,
                    pageToken: nil
                )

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

                        updateContact(emailAddress: dto.fromAddress, displayName: dto.fromName)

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

                        msg.assignGusCategory()
                        if lastSync != nil {
                            _ = automationTriggerService.evaluateNewMessage(msg, triggerPhase: "legacy_sync")
                        }

                        // Attachment sync: fetch metadata and apply download policy
                        if dto.hasAttachments {
                            msg.hasAttachments = true
                            let msgID = msg.id
                            let msgProviderID = dto.id
                            let senderAddr = dto.fromAddress.lowercased()
                            let msgThreatCategory = msg.threatCategory
                            let capturedToken = token
                            let capturedAccountID = account.id
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                do {
                                    let attachmentMeta = try await provider.fetchAttachmentMetadata(
                                        accessToken: capturedToken,
                                        messageID: msgProviderID
                                    )
                                    guard !attachmentMeta.isEmpty else { return }

                                    let contactDescriptor = FetchDescriptor<EmailContact>(
                                        predicate: #Predicate { $0.emailAddress == senderAddr }
                                    )
                                    let senderContact = try? self.modelContext.fetch(contactDescriptor).first
                                    let trust = senderContact?.userTrustLevel ?? .neutral
                                    let hasAutoRule = self.findFullyAutonomousRule(senderAddress: senderAddr, accountID: capturedAccountID)

                                    let msgDesc = FetchDescriptor<EmailMessage>(
                                        predicate: #Predicate { $0.id == msgID }
                                    )
                                    guard let currentMsg = try? self.modelContext.fetch(msgDesc).first else { return }

                                    await self.attachmentService.processNewAttachments(
                                        message: currentMsg,
                                        metadataList: attachmentMeta,
                                        threatCategory: msgThreatCategory,
                                        senderTrust: trust,
                                        hasAutomationRule: hasAutoRule,
                                        provider: provider,
                                        accessToken: capturedToken,
                                        accountID: capturedAccountID
                                    )
                                } catch {
                                    self.logger.warning("Failed to fetch attachment metadata for \(msgProviderID): \(error.localizedDescription)")
                                }
                            }
                        }
                    }
                }

                account.syncCursor = result.nextPageToken
            }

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

    // MARK: - Pending Action Queue

    private func loadPendingActions() {
        guard FileManager.default.fileExists(atPath: Self.pendingActionsPath.path) else { return }
        do {
            let data = try Data(contentsOf: Self.pendingActionsPath)
            pendingActions = try JSONDecoder().decode([PendingEmailAction].self, from: data)
        } catch {
            logger.warning("Failed to load pending actions: \(error.localizedDescription)")
            pendingActions = []
        }
    }

    private func savePendingActions() {
        do {
            let dir = Self.pendingActionsPath.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(pendingActions)
            try data.write(to: Self.pendingActionsPath, options: .atomic)
        } catch {
            logger.warning("Failed to save pending actions: \(error.localizedDescription)")
        }
    }

    func queueAction(_ action: PendingEmailAction) {
        pendingActions.append(action)
        savePendingActions()
    }

    @MainActor
    private func flushPendingActions(provider: any EmailProviderProtocol, accessToken: String, accountID: UUID) async {
        guard !pendingActions.isEmpty else { return }

        var remaining: [PendingEmailAction] = []
        for var action in pendingActions {
            if action.accountID != accountID {
                remaining.append(action)
                continue
            }
            guard let request = action.toMutationRequest() else {
                logger.warning("Skipping pending action \(action.action.rawValue) — invalid conversion")
                remaining.append(action)
                continue
            }
            let outcome = await mutationPipeline.execute(request)
            if !outcome.succeeded {
                action.retryCount += 1
                if action.retryCount < 5 {
                    remaining.append(action)
                    logger.debug("Pending action \(action.action.rawValue) failed, will retry (attempt \(action.retryCount)): \(outcome.errorDetail)")
                } else {
                    logger.warning("Dropping pending action \(action.action.rawValue) for \(action.providerMessageID) after 5 retries. Last error: \(outcome.errorDetail)")
                }
            } else {
                logger.debug("Replayed pending action \(action.action.rawValue) for \(action.providerMessageID) successfully")
            }
        }
        pendingActions = remaining
        savePendingActions()
    }

    // MARK: - Delta Sync

    @MainActor
    @discardableResult
    private func syncFolderDelta(folder: EmailFolder, provider: any EmailProviderProtocol, accessToken: String, accountID: UUID, isInitialSync: Bool) async -> Int {
        let folderID = folder.folderID
        var currentDeltaLink: String? = folder.deltaLink.isEmpty ? nil : folder.deltaLink
        var totalNew = 0
        var totalRemoved = 0
        var totalUpdated = 0

        do {
            // Follow pages until we get a deltaLink (not a nextPageLink)
            var hasMorePages = true
            while hasMorePages {
                let result = try await provider.fetchDelta(
                    accessToken: accessToken,
                    folderID: folderID,
                    deltaLink: currentDeltaLink
                )

                // Process new/modified messages
                for dto in result.messages {
                    let msgID = dto.id
                    let descriptor = FetchDescriptor<EmailMessage>(
                        predicate: #Predicate { $0.providerMessageID == msgID }
                    )
                    if let existing = try? modelContext.fetch(descriptor).first {
                        // Update existing message properties (bidirectional sync)
                        existing.isRead = dto.isRead
                        existing.isStarred = dto.isStarred
                        existing.serverFolderID = dto.parentFolderID
                        totalUpdated += 1
                    } else {
                        // New message
                        let msg = EmailMessage(providerMessageID: dto.id, accountID: accountID)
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

                        // Update or create contact record for sender
                        updateContact(emailAddress: dto.fromAddress, displayName: dto.fromName)

                        // Only threat-assess + classify NEW messages in Inbox, and only after initial sync
                        if !isInitialSync && folder.wellKnownName == "inbox" {
                            if let pipeline = threatPipeline {
                                let _ = await pipeline.assess(
                                    message: msg,
                                    rawHeaders: [:],
                                    contact: nil,
                                    modelContext: modelContext
                                )
                            }
                            msg.assignGusCategory()
                            _ = automationTriggerService.evaluateNewMessage(msg, triggerPhase: "delta_inbox_new")

                            // Attachment sync: fetch metadata and apply download policy
                            if dto.hasAttachments {
                                msg.hasAttachments = true
                                let msgID = msg.id
                                let msgProviderID = dto.id
                                let senderAddr = dto.fromAddress.lowercased()
                                let msgThreatCategory = msg.threatCategory
                                Task { @MainActor [weak self] in
                                    guard let self else { return }
                                    do {
                                        let attachmentMeta = try await provider.fetchAttachmentMetadata(
                                            accessToken: accessToken,
                                            messageID: msgProviderID
                                        )
                                        guard !attachmentMeta.isEmpty else { return }

                                        let contactDescriptor = FetchDescriptor<EmailContact>(
                                            predicate: #Predicate { $0.emailAddress == senderAddr }
                                        )
                                        let senderContact = try? self.modelContext.fetch(contactDescriptor).first
                                        let trust = senderContact?.userTrustLevel ?? .neutral
                                        let hasAutoRule = self.findFullyAutonomousRule(senderAddress: senderAddr, accountID: accountID)

                                        let msgDesc = FetchDescriptor<EmailMessage>(
                                            predicate: #Predicate { $0.id == msgID }
                                        )
                                        guard let currentMsg = try? self.modelContext.fetch(msgDesc).first else { return }

                                        await self.attachmentService.processNewAttachments(
                                            message: currentMsg,
                                            metadataList: attachmentMeta,
                                            threatCategory: msgThreatCategory,
                                            senderTrust: trust,
                                            hasAutomationRule: hasAutoRule,
                                            provider: provider,
                                            accessToken: accessToken,
                                            accountID: accountID
                                        )
                                    } catch {
                                        self.logger.warning("Failed to fetch attachment metadata for \(msgProviderID): \(error.localizedDescription)")
                                    }
                                }
                            }

                            // Auto-move: check trusted sender override, then move to GUS folder
                            if let folderSvc = folderService, var category = msg.gusCategory {

                                // Trusted sender override — force to inbox
                                let senderAddr = dto.fromAddress.lowercased()
                                let contactDesc = FetchDescriptor<EmailContact>(
                                    predicate: #Predicate { $0.emailAddress == senderAddr }
                                )
                                if let senderContact = try? modelContext.fetch(contactDesc).first,
                                   senderContact.userTrustLevel == .trusted {
                                    category = .inbox
                                    msg.gusCategory = .inbox
                                }

                                // EmailAutoRule override — if not trusted, check explicit rules
                                if category != .inbox, confirmationPatternService != nil {
                                    let ruleCategory = findAutoRuleCategory(senderAddress: dto.fromAddress, accountID: accountID)
                                    if let ruleCategory {
                                        category = ruleCategory
                                        msg.gusCategory = ruleCategory
                                    }
                                }

                                // Check autonomy tier BEFORE moving — suggest tier does NOT auto-move
                                let tier: AutonomyTier = confirmationPatternService?.autonomyTier(
                                    for: dto.fromAddress, category: category, accountID: accountID
                                ) ?? .suggest

                                if tier == .suggest {
                                    // Default tier: tag only, do NOT move the email.
                                    // The user hasn't confirmed this pattern yet.
                                    logger.info("Suggest-only: tagged \(dto.fromAddress) as \(category.label) — left in inbox (no auto-move)")
                                } else if let targetFolderID = folderSvc.gusFolderID(accountID: accountID, category: category) {
                                    // autoAct or fullyAutonomous — user has confirmed this pattern, OK to move
                                    let oldID = msg.providerMessageID
                                    let outcome = await mutationPipeline.execute(
                                        EmailMutationRequest(
                                            accountID: accountID,
                                            providerMessageIDs: [oldID],
                                            action: .move(.folderID(targetFolderID)),
                                            initiator: .automationEngine,
                                            routeType: .rule,
                                            sourceTag: "delta_sync_auto_move_\(category.rawValue)_\(tier == .autoAct ? "autoact" : "autonomous")",
                                            automationRunID: nil,
                                            automationStepID: nil
                                        )
                                    )
                                    if outcome.succeeded {
                                        pendingMoveIDs.insert(oldID)
                                        pendingMoveIDAge[oldID] = 0
                                        // Pipeline updates msg.serverFolderID and providerMessageID if changed
                                        if tier == .autoAct {
                                            let entry = AutoActDigestEntry(
                                                accountID: accountID,
                                                messageID: msg.id,
                                                providerMessageID: msg.providerMessageID,
                                                senderAddress: dto.fromAddress,
                                                senderDomain: dto.fromAddress.components(separatedBy: "@").last ?? "",
                                                subject: dto.subject,
                                                category: category,
                                                aiConfidence: msg.threatConfidence
                                                )
                                            modelContext.insert(entry)
                                            logger.info("Auto-acted: moved \(dto.fromAddress) to \(category.label) (tier: autoAct)")
                                        } else {
                                            logger.debug("Fully autonomous: moved \(dto.fromAddress) to \(category.label)")
                                        }
                                    } else {
                                        logger.warning("Auto-move failed for \(oldID): \(outcome.errorDetail)")

                                        // Self-healing: recreate missing GUS folders and retry once
                                        await folderSvc.ensureGusFoldersExist(
                                            accountID: accountID,
                                            accessToken: accessToken,
                                            provider: provider
                                        )
                                        if let newFolderID = folderSvc.gusFolderID(accountID: accountID, category: category) {
                                            let retryOutcome = await mutationPipeline.execute(
                                                EmailMutationRequest(
                                                    accountID: accountID,
                                                    providerMessageIDs: [oldID],
                                                    action: .move(.folderID(newFolderID)),
                                                    initiator: .automationEngine,
                                                    routeType: .rule,
                                                    sourceTag: "delta_sync_auto_move_retry_\(category.rawValue)",
                                                    automationRunID: nil,
                                                    automationStepID: nil
                                                )
                                            )
                                            if retryOutcome.succeeded {
                                                pendingMoveIDs.insert(oldID)
                                                pendingMoveIDAge[oldID] = 0
                                                logger.info("Self-healed: auto-moved \(oldID) after folder recreation")
                                            } else {
                                                // Final fallback: queue for later retry (pipeline's failureFallback also queues, but explicit here for clarity)
                                                queueAction(PendingEmailAction(
                                                    providerMessageID: oldID,
                                                    accountID: accountID,
                                                    action: .move,
                                                    parameters: ["destinationFolderID": newFolderID]
                                                ))
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        totalNew += 1
                    }
                }

                // Process removals
                for removedID in result.removedIDs {
                    // Check if this is a GUS-initiated move — if so, skip the deletion
                    if pendingMoveIDs.remove(removedID) != nil {
                        pendingMoveIDAge.removeValue(forKey: removedID)
                        continue
                    }
                    let descriptor = FetchDescriptor<EmailMessage>(
                        predicate: #Predicate { $0.providerMessageID == removedID }
                    )
                    if let existing = try? modelContext.fetch(descriptor).first {
                        modelContext.delete(existing)
                        totalRemoved += 1
                    }
                }

                // Check for more pages vs final delta link
                if let nextPage = result.nextPageLink {
                    currentDeltaLink = nextPage
                } else {
                    // Got the final deltaLink — store it and stop paging
                    if !result.deltaLink.isEmpty {
                        folder.deltaLink = result.deltaLink
                    }
                    hasMorePages = false
                }
            }

            folder.lastSyncAt = Date()
            try? modelContext.save()

            if totalNew > 0 || totalRemoved > 0 || totalUpdated > 0 {
                logger.info("Delta sync \(folder.displayName): +\(totalNew) new, ~\(totalUpdated) updated, -\(totalRemoved) removed")
            }
        } catch {
            // Handle 410 Gone — delta token expired
            if let providerError = error as? EmailProviderError,
               case .apiError(let code, _) = providerError, code == 410 {
                logger.warning("Delta token expired for \(folder.displayName), resetting for full re-sync")
                folder.deltaLink = ""
                try? modelContext.save()
            } else {
                logger.warning("Delta sync failed for \(folder.displayName): \(error.localizedDescription)")
            }
        }
        return totalNew
    }

    // MARK: - Server Push Actions

    /// Push a read/unread state change to the server. Falls back to pending queue on failure.
    @MainActor
    func pushMarkRead(message: EmailMessage, isRead: Bool) async {
        _ = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [message.providerMessageID],
                action: .markRead(isRead),
                initiator: .ui,
                routeType: .manual,
                sourceTag: "sync_push_mark_read",
                automationRunID: nil,
                automationStepID: nil
            )
        )
    }

    /// Push a star/unstar change to the server.
    @MainActor
    func pushSetFlag(message: EmailMessage, flagged: Bool) async {
        _ = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [message.providerMessageID],
                action: .setFlag(flagged),
                initiator: .ui,
                routeType: .manual,
                sourceTag: "sync_push_set_flag",
                automationRunID: nil,
                automationStepID: nil
            )
        )
    }

    /// Delete a message on the server (move to Deleted Items).
    @MainActor
    func pushDelete(message: EmailMessage) async {
        _ = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [message.providerMessageID],
                action: .delete,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "sync_push_delete",
                automationRunID: nil,
                automationStepID: nil
            )
        )
    }

    /// Archive a message on the server (move to Archive folder).
    @MainActor
    func pushArchive(message: EmailMessage) async {
        _ = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [message.providerMessageID],
                action: .archive,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "sync_push_archive",
                automationRunID: nil,
                automationStepID: nil
            )
        )
    }

    /// Move a message to a specific folder on the server.
    @MainActor
    func pushMove(message: EmailMessage, destinationFolderID: String) async {
        let oldID = message.providerMessageID
        let outcome = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [oldID],
                action: .move(.folderID(destinationFolderID)),
                initiator: .ui,
                routeType: .manual,
                sourceTag: "sync_push_move",
                automationRunID: nil,
                automationStepID: nil
            )
        )
        if outcome.succeeded {
            pendingMoveIDs.insert(oldID)
            pendingMoveIDAge[oldID] = 0
            try? modelContext.save()
        }
    }

    // MARK: - Confirmation Actions

    /// Confirm a message as junk: move to Outlook's Junk Email folder + bump sender threat score.
    @MainActor
    func confirmJunk(message: EmailMessage) async {
        message.userConfirmedCategory = true
        message.gusCategory = .junk
        message.isSpam = true

        // Bump sender threat score
        let addr = message.fromAddress.lowercased()
        let contactDesc = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let contact = try? modelContext.fetch(contactDesc).first {
            contact.averageThreatScore = max(contact.averageThreatScore, 0.8)
        }
        try? modelContext.save()

        // Move to Outlook's built-in Junk Email folder
        guard let account = accountFor(message),
              providerFor(account).supportsFolderMove,
              let folderSvc = folderService,
              let junkFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "junkemail") else {
            logger.warning("Could not find Junk Email folder for confirmJunk")
            NotificationCenter.default.post(name: .junkFolderNotFound, object: nil)
            return
        }
        await pushMove(message: message, destinationFolderID: junkFolderID)
        confirmationPatternService?.recordConfirmation(
            accountID: message.accountID,
            fromAddress: message.fromAddress,
            category: .junk,
            aiConfidence: message.threatConfidence
        )
    }

    /// Confirm a message as phishing: permanent delete + blacklist sender.
    @MainActor
    func confirmPhishing(message: EmailMessage) async {
        message.userConfirmedCategory = true
        message.gusCategory = .phishing

        // Blacklist sender
        let addr = message.fromAddress.lowercased()
        let contactDesc = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let contact = try? modelContext.fetch(contactDesc).first {
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
            contact.averageThreatScore = 1.0
        } else {
            let contact = EmailContact(emailAddress: addr)
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
            contact.displayName = message.fromName
            contact.averageThreatScore = 1.0
            modelContext.insert(contact)
        }
        try? modelContext.save()

        // Record confirmation BEFORE delete — message may be removed from context
        let phishAddr = message.fromAddress
        let phishConfidence = message.threatConfidence
        let phishAccountID = message.accountID
        confirmationPatternService?.recordConfirmation(
            accountID: phishAccountID,
            fromAddress: phishAddr,
            category: .phishing,
            aiConfidence: phishConfidence
        )

        // Permanent delete via pipeline
        let outcome = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [message.providerMessageID],
                action: .permanentDelete,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "confirm_phishing_permanent_delete",
                automationRunID: nil,
                automationStepID: nil
            )
        )
        if outcome.succeeded {
            modelContext.delete(message)
            try? modelContext.save()
        } else {
            logger.warning("Failed to permanently delete phishing message: \(outcome.errorDetail)")
            // Fallback to regular delete (pipeline's failureFallback also queues, but explicit here)
            await pushDelete(message: message)
        }
    }

    /// Confirm a message is NOT junk (GUS was wrong): move to Inbox + whitelist sender.
    @MainActor
    func confirmNotJunk(message: EmailMessage) async {
        // Capture original category BEFORE overwriting to .inbox
        let originalCategory = message.gusCategory ?? .junk
        message.userConfirmedCategory = true
        message.gusCategory = .inbox
        message.isSpam = false

        // Whitelist sender
        let addr = message.fromAddress.lowercased()
        let contactDesc = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let contact = try? modelContext.fetch(contactDesc).first {
            contact.userTrustLevel = .trusted
            contact.isWhitelisted = true
            contact.isBlacklisted = false
        } else {
            let contact = EmailContact(emailAddress: addr)
            contact.userTrustLevel = .trusted
            contact.isWhitelisted = true
            contact.displayName = message.fromName
            modelContext.insert(contact)
        }
        try? modelContext.save()

        // Move back to Inbox
        guard let folderSvc = folderService,
              let inboxFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "inbox") else {
            logger.warning("Could not find Inbox folder for confirmNotJunk")
            return
        }
        await pushMove(message: message, destinationFolderID: inboxFolderID)
        confirmationPatternService?.recordRejection(
            accountID: message.accountID,
            fromAddress: message.fromAddress,
            originalCategory: originalCategory,
            aiConfidence: message.threatConfidence
        )
    }

    /// Block a sender: permanent delete + blacklist + flag all their messages.
    @MainActor
    func blockSender(message: EmailMessage) async {
        // Blacklist sender first
        let addr = message.fromAddress.lowercased()
        let contactDesc = FetchDescriptor<EmailContact>(
            predicate: #Predicate { $0.emailAddress == addr }
        )
        if let contact = try? modelContext.fetch(contactDesc).first {
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
            contact.averageThreatScore = 1.0
        } else {
            let contact = EmailContact(emailAddress: addr)
            contact.isBlacklisted = true
            contact.userTrustLevel = .blocked
            contact.displayName = message.fromName
            contact.averageThreatScore = 1.0
            modelContext.insert(contact)
        }

        // Record confirmation BEFORE delete
        let blockAddr = message.fromAddress
        let blockConfidence = message.threatConfidence
        let blockAccountID = message.accountID
        confirmationPatternService?.recordConfirmation(
            accountID: blockAccountID,
            fromAddress: blockAddr,
            category: .phishing,
            aiConfidence: blockConfidence
        )

        // Flag all existing messages from this sender
        let senderDesc = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { $0.fromAddress == addr }
        )
        if let senderMessages = try? modelContext.fetch(senderDesc) {
            for msg in senderMessages {
                msg.gusCategory = .phishing
                msg.userConfirmedCategory = true
                confirmationPatternService?.recordConfirmation(
                    accountID: blockAccountID,
                    fromAddress: blockAddr,
                    category: .phishing,
                    aiConfidence: msg.threatConfidence
                )
            }
        }
        try? modelContext.save()

        // Permanent delete the current message via pipeline
        let outcome = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: message.accountID,
                providerMessageIDs: [message.providerMessageID],
                action: .permanentDelete,
                initiator: .ui,
                routeType: .manual,
                sourceTag: "block_sender_permanent_delete",
                automationRunID: nil,
                automationStepID: nil
            )
        )
        if outcome.succeeded {
            modelContext.delete(message)
            try? modelContext.save()
        } else {
            logger.warning("Failed to permanently delete blocked sender message: \(outcome.errorDetail)")
            // Fallback to regular delete (pipeline's failureFallback also queues, but explicit here)
            await pushDelete(message: message)
        }
    }

    /// Confirm a non-threat category (newsletters, orders, offers).
    /// No server-side move needed — message is already in the correct GUS folder.
    @MainActor
    func confirmCategory(message: EmailMessage) async {
        message.userConfirmedCategory = true
        try? modelContext.save()

        confirmationPatternService?.recordConfirmation(
            accountID: message.accountID,
            fromAddress: message.fromAddress,
            category: message.gusCategory ?? .inbox,
            aiConfidence: message.threatConfidence
        )
    }

    /// Move a message back to Inbox on the server. Used by digest undo.
    /// Does NOT whitelist the sender or change trust levels (undo ≠ endorsement).
    @MainActor
    func pushMoveToInbox(message: EmailMessage) async {
        guard let folderSvc = folderService,
              let inboxFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "inbox") else {
            logger.warning("Could not find Inbox folder for pushMoveToInbox")
            return
        }
        await pushMove(message: message, destinationFolderID: inboxFolderID)
    }

    // MARK: - Auto Rule Lookup

    @MainActor
    private func findAutoRuleCategory(senderAddress: String, accountID: UUID) -> GusEmailCategory? {
        let addr = senderAddress.lowercased()
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> { $0.accountID == accountID && $0.isEnabled == true }
        )
        guard let rules = try? modelContext.fetch(desc) else { return nil }
        return rules.first(where: { $0.matches(senderAddress: addr) })?.gusCategory
    }

    @MainActor
    private func findFullyAutonomousRule(senderAddress: String, accountID: UUID) -> Bool {
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> { $0.accountID == accountID && $0.isEnabled == true && $0.isFullyAutonomous == true }
        )
        guard let rules = try? modelContext.fetch(desc) else { return false }
        return rules.contains { (rule: EmailAutoRule) in
            rule.matches(senderAddress: senderAddress)
        }
    }

    // MARK: - Private Push Helpers

    @MainActor
    private func accountFor(_ message: EmailMessage) -> EmailAccount? {
        let accountID = message.accountID
        let descriptor = FetchDescriptor<EmailAccount>(
            predicate: #Predicate { $0.id == accountID }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func accessToken(for account: EmailAccount) -> String? {
        account.accessTokenData.flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: - Digest Pruning

    @MainActor
    private func pruneOldDigestEntries() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let desc = FetchDescriptor<AutoActDigestEntry>(
            predicate: #Predicate<AutoActDigestEntry> { $0.actedAt < cutoff }
        )
        guard let old = try? modelContext.fetch(desc) else { return }
        for entry in old {
            modelContext.delete(entry)
        }
        if !old.isEmpty {
            try? modelContext.save()
            logger.info("Pruned \(old.count) old digest entries")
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
