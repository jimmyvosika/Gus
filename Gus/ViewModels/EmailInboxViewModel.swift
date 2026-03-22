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
    nonisolated private var _mutationPipeline: EmailMutationPipeline?
    @MainActor private var mutationPipeline: EmailMutationPipeline {
        if let pipeline = _mutationPipeline { return pipeline }
        let pipeline = EmailMutationPipeline(
            modelContext: modelContext,
            folderService: syncService.folderService
        ) { [weak self, weak syncService] accountID in
            guard let self, let syncService else { return nil }
            let descriptor = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
            guard let account = try? self.modelContext.fetch(descriptor).first,
                  let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
                return nil
            }
            return EmailMutationProviderContext(
                provider: syncService.providerFor(account),
                accessToken: token,
                failureFallback: { pending in
                    syncService.queueAction(pending)
                }
            )
        }
        _mutationPipeline = pipeline
        return pipeline
    }

    var selectedAccountID: UUID?
    var selectedFilter: EmailInboxFilter = .all
    var selectedFolder: EmailFolder? = nil
    var searchQuery: String = ""
    var selectedMessageIDs: Set<UUID> = []
    var messages: [EmailMessage] = []

    /// Caps how many rows we load from SwiftData for the list (large-mailbox performance). Use `loadMoreInboxMessages()` to raise it.
    var inboxListFetchLimit: Int = 2000
    /// True when the last refresh hit the fetch cap (more matching rows may exist locally).
    private(set) var inboxListMayHaveMore: Bool = false

    /// Shown when a pipeline mutation fails after optimistic UI (read/star/archive/delete/move).
    var lastMutationBanner: String?
    /// Shown for successful/transparent action updates (user, automation, AI).
    var lastActionBanner: String?
    private var mutationBannerClearTask: Task<Void, Never>?
    private var actionBannerClearTask: Task<Void, Never>?
    private var lastAutomationFeedbackKey: String?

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

    func loadMoreInboxMessages() {
        inboxListFetchLimit += 2000
        refresh()
    }

    @MainActor
    private func scheduleMutationBannerClear() {
        mutationBannerClearTask?.cancel()
        mutationBannerClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            lastMutationBanner = nil
        }
    }

    @MainActor
    private func scheduleActionBannerClear() {
        actionBannerClearTask?.cancel()
        actionBannerClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            lastActionBanner = nil
        }
    }

    @MainActor
    private func presentMutationFailure(_ outcome: EmailMutationOutcome) {
        guard !outcome.succeeded else { return }
        if !outcome.errorDetail.isEmpty {
            lastMutationBanner = outcome.errorDetail
        } else if !outcome.validationSummary.isEmpty {
            lastMutationBanner = outcome.validationSummary
        } else {
            lastMutationBanner = "That action couldn't be completed. Try syncing, then try again."
        }
        scheduleMutationBannerClear()
    }

    @MainActor
    private func presentActionFeedback(_ message: String) {
        guard !message.isEmpty else { return }
        lastActionBanner = message
        scheduleActionBannerClear()
    }

    private func accountLabel(_ accountID: UUID) -> String {
        let descriptor = FetchDescriptor<EmailAccount>(predicate: #Predicate { $0.id == accountID })
        if let account = try? modelContext.fetch(descriptor).first {
            return account.emailAddress
        }
        return String(accountID.uuidString.prefix(6))
    }

    @MainActor
    func refreshAutomationFeedbackIfNeeded() {
        var descriptor = FetchDescriptor<AutomationRun>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 15
        let runs = (try? modelContext.fetch(descriptor)) ?? []
        guard let latest = runs.first(where: { run in
            if let selectedAccountID, run.accountID != selectedAccountID { return false }
            return run.status == .completed || run.status == .failed || run.status == .rolledBack || run.status == .rejected
        }) else { return }

        let key = "\(latest.id.uuidString)-\(latest.status.rawValue)-\(latest.updatedAt.timeIntervalSince1970)"
        guard key != lastAutomationFeedbackKey else { return }
        lastAutomationFeedbackKey = key

        let source = "Automation"
        let account = accountLabel(latest.accountID)
        switch latest.status {
        case .completed:
            presentActionFeedback("\(source): \(latest.ruleName.isEmpty ? "Run completed" : latest.ruleName) on \(account).")
        case .rolledBack:
            presentActionFeedback("\(source): rollback completed on \(account).")
        case .failed:
            presentActionFeedback("\(source): run failed on \(account).")
        case .rejected:
            presentActionFeedback("\(source): run rejected on \(account).")
        default:
            break
        }
    }

    /// Applies DB cap, optional in-memory search filter, and optional post-search trim. Updates `inboxListMayHaveMore`.
    private func finalizeMessageList(_ rows: [EmailMessage], hitDatabaseCap: Bool) -> [EmailMessage] {
        var results = rows
        if !searchQuery.isEmpty {
            let query = searchQuery.lowercased()
            results = results.filter {
                $0.subject.lowercased().contains(query) ||
                $0.fromAddress.lowercased().contains(query) ||
                $0.fromName.lowercased().contains(query) ||
                $0.snippet.lowercased().contains(query)
            }
        }
        var mayHaveMore = hitDatabaseCap
        if results.count > inboxListFetchLimit {
            results = Array(results.prefix(inboxListFetchLimit))
            mayHaveMore = true
        }
        inboxListMayHaveMore = mayHaveMore
        return results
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
            var descriptor = FetchDescriptor<EmailMessage>(
                predicate: predicate,
                sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
            )
            descriptor.fetchLimit = inboxListFetchLimit + 1
            var results = (try? modelContext.fetch(descriptor)) ?? []
            let hitCap = results.count > inboxListFetchLimit
            if hitCap { results.removeLast() }
            messages = finalizeMessageList(results, hitDatabaseCap: hitCap)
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
                messages = fetchUnifiedInboxMessages()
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

        var descriptor = FetchDescriptor<EmailMessage>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        descriptor.fetchLimit = inboxListFetchLimit + 1
        var results = (try? modelContext.fetch(descriptor)) ?? []
        let hitCap = results.count > inboxListFetchLimit
        if hitCap { results.removeLast() }
        messages = finalizeMessageList(results, hitDatabaseCap: hitCap)
    }

    private func fetchUnifiedInboxMessages() -> [EmailMessage] {
        let inboxDescriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.wellKnownName == "inbox" }
        )
        let folders = (try? modelContext.fetch(inboxDescriptor)) ?? []
        let inboxIDsByAccount = Dictionary(grouping: folders, by: \.accountID)
            .compactMapValues { $0.first?.folderID }

        var messagesDescriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { !$0.isArchived },
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        messagesDescriptor.fetchLimit = inboxListFetchLimit + 1
        var results = (try? modelContext.fetch(messagesDescriptor)) ?? []
        let hitCap = results.count > inboxListFetchLimit
        if hitCap { results.removeLast() }

        results = results.filter { message in
            if let inboxFolderID = inboxIDsByAccount[message.accountID] {
                return message.serverFolderID == inboxFolderID
            }
            return message.gusCategoryRaw == "inbox"
        }

        let sorted = results.sorted {
            if $0.receivedAt == $1.receivedAt {
                return "\($0.accountID.uuidString)-\($0.providerMessageID)" >
                "\($1.accountID.uuidString)-\($1.providerMessageID)"
            }
            return $0.receivedAt > $1.receivedAt
        }
        return finalizeMessageList(sorted, hitDatabaseCap: hitCap)
    }

    var selectedMessage: EmailMessage? {
        guard selectedMessageIDs.count == 1, let id = selectedMessageIDs.first else { return nil }
        return messages.first(where: { $0.id == id })
    }

    func selectAll() {
        selectedMessageIDs = Set(messages.map(\.id))
    }

    /// Selected messages in current list order (stable for multi-select triage).
    func selectedMessagesInListOrder() -> [EmailMessage] {
        messages.filter { selectedMessageIDs.contains($0.id) }
    }

    /// Whether any account or the sync service has completed at least one sync (for empty-state copy).
    var hasSyncedMailBefore: Bool {
        syncService.lastSyncAt != nil || accounts.contains { $0.lastSyncAt != nil }
    }

    // MARK: - Triage Target (single vs multi-select)

    /// The effective message set for direct triage actions.
    /// Returns selected messages in list order when multi-selecting,
    /// a single-element array for single selection, or empty when nothing is selected.
    var triageTargetMessages: [EmailMessage] {
        if selectedMessageIDs.count > 1 {
            return selectedMessagesInListOrder()
        } else if let msg = selectedMessage {
            return [msg]
        }
        return []
    }

    /// Whether the read/unread toggle should present "Mark Read" (true, when any
    /// target is unread) or "Mark Unread" (false, when every target is already read).
    var triageReadActionIsMarkRead: Bool {
        let targets = triageTargetMessages
        guard !targets.isEmpty else { return false }
        return targets.contains { !$0.isRead }
    }

    var triageReadActionLabel: String {
        triageReadActionIsMarkRead ? "Mark read" : "Mark unread"
    }

    // MARK: - Triage State Clarity Helpers

    var triageSelectionCount: Int {
        triageTargetMessages.count
    }

    var triageUnreadCount: Int {
        triageTargetMessages.filter { !$0.isRead }.count
    }

    var triageActionsAvailable: Bool {
        !triageTargetMessages.isEmpty
    }

    var triageSummary: String {
        let targets = triageTargetMessages
        guard !targets.isEmpty else { return "No selection" }
        let total = targets.count
        let unread = targets.filter { !$0.isRead }.count
        if total == 1 {
            let msg = targets[0]
            let sender = msg.fromName.isEmpty ? msg.fromAddress : msg.fromName
            let state = msg.isRead ? "read" : "unread"
            return "\(sender) · \(state)"
        }
        if unread == 0 {
            return "\(total) selected · all read"
        } else if unread == total {
            return "\(total) selected · all unread"
        }
        return "\(total) selected · \(unread) unread"
    }

    /// Execute the read/unread toggle on the current triage target set.
    /// M2b guarantee: after this method returns, every affected row still visible
    /// in `messages` has the correct `isRead` value and the triage label reflects
    /// the new state — no external reload required. A defensive consistency pass
    /// catches any stale rows that survived the optimistic mutation and refresh.
    @MainActor
    func toggleTriageReadState() {
        let shouldMarkRead = triageReadActionIsMarkRead
        let targetIDs = Set(triageTargetMessages.map(\.id))

        if selectedMessageIDs.count > 1 {
            markSelectedMessagesRead(shouldMarkRead)
        } else if let msg = selectedMessage {
            if shouldMarkRead {
                markAsRead(msg)
            } else {
                markAsUnread(msg)
            }
        }

        var corrected = false
        for msg in messages where targetIDs.contains(msg.id) {
            if msg.isRead != shouldMarkRead {
                msg.isRead = shouldMarkRead
                corrected = true
            }
        }
        if corrected {
            try? modelContext.save()
            refresh()
        }
    }

    // MARK: - Post-Action Focus Policy

    /// Deterministic focus advancement after triage actions that remove rows from the visible list.
    /// Call *after* `refresh()` so `messages` reflects the updated list.
    ///
    /// Policy:
    ///  - If the removed message was at index `i`, select the row now at `i` (next message).
    ///  - If `i` is past the end, select the last row (previous).
    ///  - If no rows remain, clear selection entirely (intentional empty state).
    ///  - Auto-read uses `refreshList: false` to prevent cascading removals in
    ///    filtered views (e.g. Unread filter where marking read would re-remove the row).
    @MainActor
    func advanceFocusAfterRemoval(of removedIDs: Set<UUID>, priorList: [EmailMessage]) {
        let removedOrdered = priorList.filter { removedIDs.contains($0.id) }
        guard let firstRemoved = removedOrdered.first,
              let removedIndex = priorList.firstIndex(where: { $0.id == firstRemoved.id }) else {
            if messages.isEmpty {
                selectedMessageIDs = []
            }
            return
        }

        if messages.isEmpty {
            selectedMessageIDs = []
            return
        }

        let targetIndex = min(removedIndex, messages.count - 1)
        let nextMessage = messages[targetIndex]
        selectedMessageIDs = [nextMessage.id]

        if !nextMessage.isRead {
            markAsRead(nextMessage, refreshList: false)
        }
    }

    // MARK: - Post-Command Reading Continuity

    /// Preserves reading continuity after command mutations by advancing focus when
    /// acted-on rows disappear from the list after a refresh.
    ///
    /// Call after `refresh()` when command-bar actions have removed messages.
    /// Reuses `advanceFocusAfterRemoval` semantics so the user's reading flow
    /// continues at the next natural row rather than dead-ending.
    @MainActor
    func preserveReadingContinuity(affectedProviderMessageIDs: [String], priorMessages: [EmailMessage]) {
        guard !affectedProviderMessageIDs.isEmpty else { return }
        let affectedSet = Set(affectedProviderMessageIDs)
        let removedIDs = Set(
            priorMessages
                .filter { affectedSet.contains($0.providerMessageID) }
                .filter { msg in !messages.contains(where: { $0.id == msg.id }) }
                .map(\.id)
        )
        guard !removedIDs.isEmpty else { return }

        for id in removedIDs {
            selectedMessageIDs.remove(id)
        }
        advanceFocusAfterRemoval(of: removedIDs, priorList: priorMessages)
    }

    // MARK: - Actions

    /// - Parameter refreshList: When `true` (default), re-queries the database so
    ///   the `messages` array drops rows that no longer match the active filter
    ///   (e.g. a message marked read while viewing the Unread filter). Pass `false`
    ///   for the auto-read-on-select path where yanking the row would be disorienting.
    @MainActor
    func markAsRead(_ message: EmailMessage, refreshList: Bool = true) {
        let prior = message.isRead
        message.isRead = true
        try? modelContext.save()
        if refreshList {
            let priorList = messages
            refresh()
            if !messages.contains(where: { $0.id == message.id }) {
                advanceFocusAfterRemoval(of: [message.id], priorList: priorList)
            }
        }
        Task { @MainActor in
            let outcome = await mutationPipeline.execute(
                EmailMutationRequest(
                    accountID: message.accountID,
                    providerMessageIDs: [message.providerMessageID],
                    action: .markRead(true),
                    initiator: .ui,
                    routeType: .manual,
                    sourceTag: "inbox_mark_read",
                    automationRunID: nil,
                    automationStepID: nil
                )
            )
            if !outcome.succeeded {
                message.isRead = prior
                try? modelContext.save()
                if refreshList { refresh() }
                presentMutationFailure(outcome)
            } else {
                presentActionFeedback("User action: marked as read on \(accountLabel(message.accountID)).")
            }
        }
    }

    /// - Parameter refreshList: When `true` (default), re-queries the database so
    ///   the `messages` array reflects the new read state against the active filter.
    @MainActor
    func markAsUnread(_ message: EmailMessage, refreshList: Bool = true) {
        let prior = message.isRead
        message.isRead = false
        try? modelContext.save()
        if refreshList {
            let priorList = messages
            refresh()
            if !messages.contains(where: { $0.id == message.id }) {
                advanceFocusAfterRemoval(of: [message.id], priorList: priorList)
            }
        }
        Task { @MainActor in
            let outcome = await mutationPipeline.execute(
                EmailMutationRequest(
                    accountID: message.accountID,
                    providerMessageIDs: [message.providerMessageID],
                    action: .markRead(false),
                    initiator: .ui,
                    routeType: .manual,
                    sourceTag: "inbox_mark_unread",
                    automationRunID: nil,
                    automationStepID: nil
                )
            )
            if !outcome.succeeded {
                message.isRead = prior
                try? modelContext.save()
                if refreshList { refresh() }
                presentMutationFailure(outcome)
            } else {
                presentActionFeedback("User action: marked as unread on \(accountLabel(message.accountID)).")
            }
        }
    }

    @MainActor
    func toggleStar(_ message: EmailMessage) {
        let prior = message.isStarred
        message.isStarred.toggle()
        try? modelContext.save()
        let flagged = message.isStarred
        Task { @MainActor in
            let outcome = await mutationPipeline.execute(
                EmailMutationRequest(
                    accountID: message.accountID,
                    providerMessageIDs: [message.providerMessageID],
                    action: .setFlag(flagged),
                    initiator: .ui,
                    routeType: .manual,
                    sourceTag: "inbox_set_flag",
                    automationRunID: nil,
                    automationStepID: nil
                )
            )
            if !outcome.succeeded {
                message.isStarred = prior
                try? modelContext.save()
                presentMutationFailure(outcome)
            } else {
                presentActionFeedback("User action: \(flagged ? "starred" : "unstarred") on \(accountLabel(message.accountID)).")
            }
        }
    }

    @MainActor
    func archive(_ message: EmailMessage) {
        let priorArchived = message.isArchived
        let priorList = messages
        let removedID = message.id
        message.isArchived = true
        selectedMessageIDs.remove(message.id)
        try? modelContext.save()
        refresh()
        advanceFocusAfterRemoval(of: [removedID], priorList: priorList)
        Task { @MainActor in
            let outcome = await mutationPipeline.execute(
                EmailMutationRequest(
                    accountID: message.accountID,
                    providerMessageIDs: [message.providerMessageID],
                    action: .archive,
                    initiator: .ui,
                    routeType: .manual,
                    sourceTag: "inbox_archive",
                    automationRunID: nil,
                    automationStepID: nil
                )
            )
            if !outcome.succeeded {
                message.isArchived = priorArchived
                try? modelContext.save()
                presentMutationFailure(outcome)
            } else {
                presentActionFeedback("User action: archived via pipeline on \(accountLabel(message.accountID)).")
            }
            refresh()
        }
    }

    @MainActor
    func delete(_ message: EmailMessage) {
        let priorList = messages
        let removedID = message.id

        // M3b: optimistic visual removal + immediate deterministic focus advance
        selectedMessageIDs.remove(removedID)
        messages.removeAll { $0.id == removedID }
        advanceFocusAfterRemoval(of: [removedID], priorList: priorList)

        Task { @MainActor in
            let outcome = await mutationPipeline.execute(
                EmailMutationRequest(
                    accountID: message.accountID,
                    providerMessageIDs: [message.providerMessageID],
                    action: .delete,
                    initiator: .ui,
                    routeType: .manual,
                    sourceTag: "inbox_delete",
                    automationRunID: nil,
                    automationStepID: nil
                )
            )
            if outcome.succeeded {
                modelContext.delete(message)
                try? modelContext.save()
                presentActionFeedback("User action: deleted via pipeline on \(accountLabel(message.accountID)).")
            } else {
                presentMutationFailure(outcome)
            }
            refresh()
        }
    }

    // MARK: - Multi-select triage (same mutation pipeline as single-message actions)

    @MainActor
    func archiveSelectedMessages() {
        let msgs = selectedMessagesInListOrder()
        guard !msgs.isEmpty else { return }
        let priorList = messages
        let removedIDs = Set(msgs.map(\.id))
        var priorArchived: [UUID: Bool] = [:]
        for m in msgs {
            priorArchived[m.id] = m.isArchived
            m.isArchived = true
            selectedMessageIDs.remove(m.id)
        }
        try? modelContext.save()
        refresh()
        advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)
        Task { @MainActor in
            var anyFail = false
            var combinedError = ""
            for group in Dictionary(grouping: msgs, by: \.accountID) {
                let outcome = await mutationPipeline.execute(
                    EmailMutationRequest(
                        accountID: group.key,
                        providerMessageIDs: group.value.map(\.providerMessageID),
                        action: .archive,
                        initiator: .ui,
                        routeType: .manual,
                        sourceTag: "inbox_archive_bulk",
                        automationRunID: nil,
                        automationStepID: nil
                    )
                )
                if !outcome.succeeded {
                    anyFail = true
                    for pid in outcome.failedMessageIDs {
                        if let m = group.value.first(where: { $0.providerMessageID == pid }) {
                            m.isArchived = priorArchived[m.id] ?? false
                            selectedMessageIDs.insert(m.id)
                        }
                    }
                    if !outcome.errorDetail.isEmpty {
                        combinedError = outcome.errorDetail
                    }
                }
            }
            try? modelContext.save()
            if anyFail {
                lastMutationBanner = combinedError.isEmpty
                    ? "Some messages could not be archived. Try syncing, then try again."
                    : combinedError
                scheduleMutationBannerClear()
            } else {
                presentActionFeedback("Archived \(msgs.count) message\(msgs.count == 1 ? "" : "s").")
            }
            refresh()
        }
    }

    @MainActor
    func deleteSelectedMessages() {
        let msgs = selectedMessagesInListOrder()
        guard !msgs.isEmpty else { return }
        let priorList = messages
        let removedIDs = Set(msgs.map(\.id))

        // M3b: optimistic visual removal + immediate deterministic focus advance
        for m in msgs { selectedMessageIDs.remove(m.id) }
        messages.removeAll { removedIDs.contains($0.id) }
        advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)

        Task { @MainActor in
            var deleted = 0
            var anyFail = false
            var combinedError = ""
            for group in Dictionary(grouping: msgs, by: \.accountID) {
                let batch = group.value
                let outcome = await mutationPipeline.execute(
                    EmailMutationRequest(
                        accountID: group.key,
                        providerMessageIDs: batch.map(\.providerMessageID),
                        action: .delete,
                        initiator: .ui,
                        routeType: .manual,
                        sourceTag: "inbox_delete_bulk",
                        automationRunID: nil,
                        automationStepID: nil
                    )
                )
                for pid in outcome.affectedMessageIDs {
                    if let m = batch.first(where: { $0.providerMessageID == pid }) {
                        modelContext.delete(m)
                        deleted += 1
                    }
                }
                if !outcome.succeeded {
                    anyFail = true
                    if !outcome.errorDetail.isEmpty { combinedError = outcome.errorDetail }
                }
                try? modelContext.save()
            }
            if deleted > 0 {
                let suffix = anyFail ? " Some messages could not be deleted." : ""
                presentActionFeedback("Moved \(deleted) to trash.\(suffix)")
            }
            if anyFail {
                if deleted == 0 {
                    lastMutationBanner = combinedError.isEmpty
                        ? "Could not delete selected messages. Try syncing, then try again."
                        : combinedError
                } else if !combinedError.isEmpty {
                    lastMutationBanner = combinedError
                } else {
                    lastMutationBanner = "Some messages could not be deleted."
                }
                scheduleMutationBannerClear()
            }
            refresh()
        }
    }

    @MainActor
    func markSelectedMessagesRead(_ read: Bool) {
        let msgs = selectedMessagesInListOrder()
        guard !msgs.isEmpty else { return }
        var priorRead: [UUID: Bool] = [:]
        for m in msgs {
            priorRead[m.id] = m.isRead
            m.isRead = read
        }
        try? modelContext.save()
        let priorList = messages
        refresh()
        let removedIDs = Set(msgs.map(\.id)).subtracting(messages.map(\.id))
        if !removedIDs.isEmpty {
            advanceFocusAfterRemoval(of: removedIDs, priorList: priorList)
        }
        Task { @MainActor in
            var anyFail = false
            var combinedError = ""
            for group in Dictionary(grouping: msgs, by: \.accountID) {
                let outcome = await mutationPipeline.execute(
                    EmailMutationRequest(
                        accountID: group.key,
                        providerMessageIDs: group.value.map(\.providerMessageID),
                        action: .markRead(read),
                        initiator: .ui,
                        routeType: .manual,
                        sourceTag: read ? "inbox_mark_read_bulk" : "inbox_mark_unread_bulk",
                        automationRunID: nil,
                        automationStepID: nil
                    )
                )
                if !outcome.succeeded {
                    anyFail = true
                    for pid in outcome.failedMessageIDs {
                        if let m = group.value.first(where: { $0.providerMessageID == pid }),
                           let previousRead = priorRead[m.id] {
                            m.isRead = previousRead
                        }
                    }
                    if !outcome.errorDetail.isEmpty { combinedError = outcome.errorDetail }
                }
            }
            try? modelContext.save()
            if anyFail {
                lastMutationBanner = combinedError.isEmpty
                    ? "Read state could not be updated for every message. Try syncing, then try again."
                    : combinedError
                scheduleMutationBannerClear()
            } else {
                let verb = read ? "read" : "unread"
                presentActionFeedback("Marked \(msgs.count) message\(msgs.count == 1 ? "" : "s") as \(verb).")
            }
            refresh()
        }
    }

    @MainActor
    func moveToFolder(_ message: EmailMessage, folder: EmailFolder) {
        Task { @MainActor in
            let outcome = await mutationPipeline.execute(
                EmailMutationRequest(
                    accountID: message.accountID,
                    providerMessageIDs: [message.providerMessageID],
                    action: .move(.folderID(folder.folderID)),
                    initiator: .ui,
                    routeType: .manual,
                    sourceTag: "inbox_move",
                    automationRunID: nil,
                    automationStepID: nil
                )
            )
            if !outcome.succeeded {
                presentMutationFailure(outcome)
            } else {
                presentActionFeedback("User action: moved to \(folder.displayName) on \(accountLabel(message.accountID)).")
            }
            refresh()
        }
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
        let priorList = messages
        let removedID = message.id
        let svc = syncService
        Task { await svc.confirmJunk(message: message) }
        selectedMessageIDs.remove(message.id)
        refresh()
        advanceFocusAfterRemoval(of: [removedID], priorList: priorList)
    }

    @MainActor
    func confirmNotJunk(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.confirmNotJunk(message: message) }
        refresh()
    }

    @MainActor
    func confirmPhishing(_ message: EmailMessage) {
        let priorList = messages
        let removedID = message.id
        let svc = syncService
        Task { await svc.confirmPhishing(message: message) }
        selectedMessageIDs.remove(message.id)
        refresh()
        advanceFocusAfterRemoval(of: [removedID], priorList: priorList)
    }

    @MainActor
    func blockSender(_ message: EmailMessage) {
        let priorList = messages
        let removedID = message.id
        let svc = syncService
        Task { await svc.blockSender(message: message) }
        selectedMessageIDs.remove(message.id)
        refresh()
        advanceFocusAfterRemoval(of: [removedID], priorList: priorList)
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
