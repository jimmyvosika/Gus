// Gus/Services/Email/EmailActionExecutor.swift
import Foundation
import SwiftData
import OSLog

struct EmailExecutionScope {
    let accountIDs: Set<UUID>
    let selectedProviderMessageID: String?
    let visibleProviderMessageIDs: Set<String>
    let folderName: String
}

private final class EmailActionPreflightValidator {
    private let modelContext: ModelContext
    private let provider: any EmailProviderProtocol
    private let executionScope: EmailExecutionScope

    init(modelContext: ModelContext, provider: any EmailProviderProtocol, executionScope: EmailExecutionScope) {
        self.modelContext = modelContext
        self.provider = provider
        self.executionScope = executionScope
    }

    func validate(intent: EmailCommandIntent) -> (Bool, String, String, Set<UUID>) {
        switch intent {
        case .bulkAction(let ids, let action, let exclude):
            let targetIDs = Set(ids).subtracting(exclude)
            let accountIDs = accountIDs(forProviderMessageIDs: Array(targetIDs))
            if !accountIDs.isSubset(of: executionScope.accountIDs) {
                return (false, "Cross-account action blocked.", "This action targets messages outside the active account scope.", accountIDs)
            }
            if case .moveToFolder = action, !provider.supportsFolderMove {
                return (false, "Move is unsupported by this provider.", "Provider does not support moving messages between folders.", accountIDs)
            }
            if case .markRead = action, !provider.supportsMarkRead {
                return (false, "Mark read is unsupported by this provider.", "Provider does not support read/unread mutation.", accountIDs)
            }
            if case .permanentDelete = action, !provider.supportsPermanentDelete {
                return (false, "Permanent delete is unsupported.", "Provider does not support permanent delete.", accountIDs)
            }
            return (true, "", "", accountIDs)
        case .unsubscribe(let ids):
            let accountIDs = accountIDs(forProviderMessageIDs: ids)
            if !accountIDs.isSubset(of: executionScope.accountIDs) {
                return (false, "Cross-account unsubscribe blocked.", "Unsubscribe targets emails from a different account scope.", accountIDs)
            }
            return (true, "", "", accountIDs)
        default:
            return (true, "", "", executionScope.accountIDs)
        }
    }

    private func accountIDs(forProviderMessageIDs ids: [String]) -> Set<UUID> {
        guard !ids.isEmpty else { return [] }
        let all = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
        return Set(all.filter { ids.contains($0.providerMessageID) }.map(\.accountID))
    }
}

final class EmailActionExecutor: @unchecked Sendable {
    private let modelContext: ModelContext
    private let provider: any EmailProviderProtocol
    private let accessToken: String
    private let accountID: UUID
    private let folderService: EmailFolderService?
    private let executionScope: EmailExecutionScope?
    private let logger = Logger(subsystem: "com.gus", category: "EmailActionExecutor")

    init(modelContext: ModelContext, provider: any EmailProviderProtocol, accessToken: String, accountID: UUID, folderService: EmailFolderService?, executionScope: EmailExecutionScope? = nil) {
        self.modelContext = modelContext
        self.provider = provider
        self.accessToken = accessToken
        self.accountID = accountID
        self.folderService = folderService
        self.executionScope = executionScope
    }

    func execute(_ intent: EmailCommandIntent, folderContext: String) async -> EmailActionResult {
        if let executionScope {
            let validator = EmailActionPreflightValidator(modelContext: modelContext, provider: provider, executionScope: executionScope)
            let preflight = validator.validate(intent: intent)
            if !preflight.0 {
                var blocked = EmailActionResult(
                    actionType: "preflightBlocked",
                    affectedEmailIDs: [],
                    originalFolderID: "",
                    summary: preflight.1.isEmpty ? "Action blocked by safety checks." : preflight.1,
                    canUndo: false,
                    ruleID: nil,
                    taskID: nil,
                    succeeded: false,
                    errorDetail: preflight.2.isEmpty ? "Preflight failed." : preflight.2
                )
                blocked.accountID = preflight.3.first ?? accountID
                blocked.actorType = .user
                blocked.routeType = .manual
                blocked.validationSummary = preflight.1.isEmpty ? "Preflight blocked" : preflight.1
                return blocked
            }
        }
        switch intent {
        case .bulkAction(let emailIDs, let action, let excludeIDs):
            return await executeBulkAction(emailIDs: emailIDs, action: action, excludeIDs: excludeIDs)
        case .unsubscribe(let emailIDs):
            return await executeUnsubscribe(emailIDs: emailIDs)
        case .createRule(let spec):
            return await executeCreateRule(spec: spec)
        case .search(naturalLanguageQuery: let query):
            return executeSearch(query: query)
        case .historyQuery(filter: _):
            return EmailActionResult(actionType: "historyQuery", affectedEmailIDs: [], originalFolderID: "", summary: "", canUndo: false, ruleID: nil, taskID: nil)
        case .createTask(let emailID, let title):
            return await executeCreateTask(emailID: emailID, suggestedTitle: title)
        case .keepEmail(let emailID, let preference):
            return executeKeepEmail(emailID: emailID, preference: preference)
        case .clarify(question: _, options: _):
            return EmailActionResult(actionType: "clarify", affectedEmailIDs: [], originalFolderID: "", summary: "", canUndo: false, ruleID: nil, taskID: nil)
        }
    }

    // MARK: - Lookup Helper

    /// Look up email message details from provider message IDs.
    private func lookupEmails(_ ids: [String]) -> [EmailMessage] {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.accountID == accountID
            }
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        return ids.compactMap { id in all.first(where: { $0.providerMessageID == id }) }
    }

    /// Enrich an EmailActionResult with sender/subject/snippet from the first affected email.
    private func enrich(_ result: EmailActionResult, emails: [EmailMessage] = [], destination: String = "") -> EmailActionResult {
        var r = result
        if let first = emails.first {
            r.senderName = first.fromName
            r.senderAddress = first.fromAddress
            r.emailSubject = first.subject
            r.emailSnippet = String(first.snippet.prefix(120))
        }
        if !destination.isEmpty {
            r.destinationFolder = destination
        }
        if r.accountID == nil {
            r.accountID = emails.first?.accountID ?? accountID
        }
        return r
    }

    // MARK: - Bulk Actions

    private func executeBulkAction(emailIDs: [String], action: BulkEmailAction, excludeIDs: [String]) async -> EmailActionResult {
        let targets = emailIDs.filter { !excludeIDs.contains($0) }
        let emails = lookupEmails(targets)
        if !targets.isEmpty, emails.isEmpty {
            return EmailActionResult(
                actionType: "invalidScope",
                affectedEmailIDs: [],
                originalFolderID: "",
                summary: "Selected emails are not available for the active account context.",
                canUndo: false,
                ruleID: nil,
                taskID: nil,
                succeeded: false,
                errorDetail: "No target emails matched active account scope."
            )
        }
        let actionType: String
        let canUndo: Bool
        var originalFolderID: String = ""
        var destinationFolder: String = ""
        var errorDetail: String = ""
        var succeeded = true

        switch action {
        case .moveToFolder(let name):
            guard provider.supportsFolderMove else {
                return EmailActionResult(
                    actionType: "bulkMove",
                    affectedEmailIDs: [],
                    originalFolderID: "",
                    summary: "Moving emails is not supported for this provider yet.",
                    canUndo: false,
                    ruleID: nil,
                    taskID: nil,
                    succeeded: false,
                    errorDetail: "Provider does not support folder move actions."
                )
            }
            actionType = "bulkMove"
            canUndo = true
            destinationFolder = name
            if let firstMsg = emails.first {
                originalFolderID = firstMsg.serverFolderID
            }
            guard let folderID = resolveFolderID(name: name) else {
                logger.warning("Executor: could not resolve folder '\(name)'")
                var result = EmailActionResult(actionType: actionType, affectedEmailIDs: [], originalFolderID: "", summary: "Unknown folder: \(name)", canUndo: false, ruleID: nil, taskID: nil, succeeded: false, errorDetail: "Could not resolve folder '\(name)'")
                return enrich(result, emails: emails, destination: name)
            }
            for id in targets {
                do {
                    try await provider.moveMessage(accessToken: accessToken, messageID: id, destinationFolderID: folderID)
                } catch {
                    errorDetail += "Move \(id) failed: \(error.localizedDescription); "
                    succeeded = false
                }
            }
        case .delete:
            actionType = "delete"
            canUndo = true
            destinationFolder = "Deleted Items"
            for id in targets {
                do {
                    try await provider.delete(accessToken: accessToken, messageID: id)
                } catch {
                    errorDetail += "Delete \(id) failed: \(error.localizedDescription); "
                    succeeded = false
                }
            }
        case .permanentDelete:
            guard provider.supportsPermanentDelete else {
                return EmailActionResult(
                    actionType: "permanentDelete",
                    affectedEmailIDs: [],
                    originalFolderID: "",
                    summary: "Permanent delete is not supported for this provider.",
                    canUndo: false,
                    ruleID: nil,
                    taskID: nil,
                    succeeded: false,
                    errorDetail: "Provider does not support permanent delete."
                )
            }
            actionType = "permanentDelete"
            canUndo = false
            destinationFolder = "[permanently deleted]"
            for id in targets {
                do {
                    try await provider.permanentDelete(accessToken: accessToken, messageID: id)
                } catch {
                    errorDetail += "PermanentDelete \(id) failed: \(error.localizedDescription); "
                    succeeded = false
                }
            }
        case .archive:
            actionType = "archive"
            canUndo = true
            destinationFolder = "Archive"
            if let firstMsg = emails.first {
                originalFolderID = firstMsg.serverFolderID
            }
            for id in targets {
                do {
                    try await provider.archive(accessToken: accessToken, messageID: id)
                } catch {
                    errorDetail += "Archive \(id) failed: \(error.localizedDescription); "
                    succeeded = false
                }
            }
        case .markRead:
            guard provider.supportsMarkRead else {
                return EmailActionResult(
                    actionType: "markRead",
                    affectedEmailIDs: [],
                    originalFolderID: "",
                    summary: "Mark as read is not supported for this provider.",
                    canUndo: false,
                    ruleID: nil,
                    taskID: nil,
                    succeeded: false,
                    errorDetail: "Provider does not support mark read."
                )
            }
            actionType = "markRead"
            canUndo = false
            for id in targets {
                try? await provider.markRead(accessToken: accessToken, messageID: id, isRead: true)
            }
        }

        let summary = "\(actionType.capitalized) \(targets.count) email(s)"
        var result = EmailActionResult(actionType: actionType, affectedEmailIDs: targets, originalFolderID: originalFolderID, summary: summary, canUndo: canUndo, ruleID: nil, taskID: nil, succeeded: succeeded, errorDetail: errorDetail)
        return enrich(result, emails: emails, destination: destinationFolder)
    }

    // MARK: - Unsubscribe

    private func executeUnsubscribe(emailIDs: [String]) async -> EmailActionResult {
        var processed = [String]()
        var details = [String]()
        let emails = lookupEmails(emailIDs)
        for emailID in emailIDs {
            if let message = emails.first(where: { $0.providerMessageID == emailID }),
               !message.unsubscribeURL.isEmpty {
                let result = await sendUnsubscribeRequest(url: message.unsubscribeURL, sender: message.fromAddress)
                processed.append(emailID)
                details.append(result)
            } else {
                let sender = emails.first(where: { $0.providerMessageID == emailID })?.fromAddress ?? emailID
                details.append("⚠ \(sender): no unsubscribe link found")
                logger.warning("Executor: no unsubscribeURL for email \(emailID)")
            }
        }
        let summary = "Unsubscribed from \(processed.count) sender(s). \(details.joined(separator: "; "))"
        var result = EmailActionResult(actionType: "unsubscribe", affectedEmailIDs: processed, originalFolderID: "", summary: summary, canUndo: false, ruleID: nil, taskID: nil)
        return enrich(result, emails: emails)
    }

    /// Returns a human-readable description of what happened.
    private func sendUnsubscribeRequest(url: String, sender: String) async -> String {
        guard let requestURL = URL(string: url) else {
            logger.warning("Executor: invalid unsubscribe URL: \(url)")
            return "⚠ \(sender): invalid URL"
        }
        if url.hasPrefix("https://") || url.hasPrefix("http://") {
            var request = URLRequest(url: requestURL)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = "List-Unsubscribe=One-Click".data(using: .utf8)
            request.timeoutInterval = 10
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<400).contains(code) {
                    logger.info("Executor: One-Click unsubscribe succeeded for \(sender) (HTTP \(code))")
                    return "✓ \(sender): One-Click unsubscribe (HTTP \(code))"
                } else {
                    logger.warning("Executor: One-Click unsubscribe returned HTTP \(code) for \(sender)")
                    return "⚠ \(sender): HTTP \(code) — may need manual unsubscribe"
                }
            } catch {
                logger.warning("Executor: unsubscribe request failed for \(sender): \(error.localizedDescription)")
                return "✗ \(sender): request failed — \(error.localizedDescription)"
            }
        } else if url.hasPrefix("mailto:") {
            let address = url.replacingOccurrences(of: "mailto:", with: "")
            logger.warning("Executor: mailto: unsubscribe not automated, address: \(address)")
            return "⚠ \(sender): mailto unsubscribe (send email to \(address) manually)"
        } else {
            logger.warning("Executor: unsupported unsubscribe URL scheme: \(url)")
            return "⚠ \(sender): unsupported URL scheme"
        }
    }

    // MARK: - Create Rule

    private func executeCreateRule(spec: EmailRuleSpec) async -> EmailActionResult {
        let rule = EmailFilterRule(name: spec.humanDescription)
        rule.accountID = accountID
        rule.ruleScope = "singleAccount"
        rule.fromPattern = spec.fromPattern ?? ""
        rule.senderDomain = spec.senderDomain ?? ""
        rule.subjectPattern = spec.subjectPattern ?? ""
        rule.action = spec.actionType
        rule.targetLabel = spec.targetLabel
        modelContext.insert(rule)
        try? modelContext.save()
        return EmailActionResult(actionType: "createRule", affectedEmailIDs: [], originalFolderID: "", summary: "Rule created: \(spec.humanDescription)", canUndo: true, ruleID: rule.id, taskID: nil)
    }

    // MARK: - Search

    private func executeSearch(query: String) -> EmailActionResult {
        let keywords = query.lowercased().split(separator: " ").map(String.init).filter { $0.count > 2 }
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.accountID == accountID
            }
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let matches = all.filter { message in
            keywords.allSatisfy { kw in
                message.fromName.lowercased().contains(kw) ||
                message.fromAddress.lowercased().contains(kw) ||
                message.subject.lowercased().contains(kw) ||
                message.snippet.lowercased().contains(kw)
            }
        }
        return EmailActionResult(actionType: "search", affectedEmailIDs: matches.map(\.providerMessageID), originalFolderID: "", summary: "Found \(matches.count) match(es)", canUndo: false, ruleID: nil, taskID: nil)
    }

    // MARK: - Create Task

    private func executeCreateTask(emailID: String, suggestedTitle: String) async -> EmailActionResult {
        let task = WorkItem()
        task.title = suggestedTitle
        task.statusRaw = "open"
        modelContext.insert(task)
        try? modelContext.save()
        var result = EmailActionResult(actionType: "createTask", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Task created: \(suggestedTitle)", canUndo: true, ruleID: nil, taskID: task.id)
        return enrich(result, emails: lookupEmails([emailID]))
    }

    // MARK: - Keep Email

    private func executeKeepEmail(emailID: String, preference: KeepPreference) -> EmailActionResult {
        let emails = lookupEmails([emailID])
        if let message = emails.first {
            let rule = EmailFilterRule(name: "Keep: \(message.fromName)")
            rule.accountID = accountID
            rule.ruleScope = "singleAccount"
            rule.fromPattern = "%\(message.fromAddress)%"
            rule.action = .label
            switch preference {
            case .alwaysInbox: rule.targetLabel = "INBOX"
            case .summarizeIfRelevant: rule.targetLabel = "GUS - Digest"
            case .moveToFolder(let name): rule.targetLabel = name
            }
            modelContext.insert(rule)
            try? modelContext.save()
            var result = EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Keep rule set for \(message.fromName)", canUndo: true, ruleID: rule.id, taskID: nil)
            return enrich(result, emails: emails)
        }
        return EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [], originalFolderID: "", summary: "Email not found", canUndo: false, ruleID: nil, taskID: nil, succeeded: false, errorDetail: "Email not found in local database")
    }

    // MARK: - Helpers

    /// Well-known folder aliases: the skill router and LLM may use different names
    /// than what Exchange reports as the displayName.
    private static let folderAliases: [String: [String]] = [
        "junk email":    ["junkemail", "junk", "junk mail", "spam"],
        "deleted items": ["deleteditems", "deleted", "trash", "bin"],
        "sent items":    ["sentitems", "sent", "sent mail"],
        "drafts":        ["draft"],
        "inbox":         [],
        "archive":       [],
    ]

    private func resolveFolderID(name: String) -> String? {
        guard let service = folderService else { return nil }
        let folders = service.foldersForAccount(accountID)
        let lower = name.lowercased()

        // Direct match first
        if let folder = folders.first(where: { $0.displayName.lowercased() == lower }) {
            return folder.folderID
        }

        // Try well-known aliases
        for (canonical, aliases) in Self.folderAliases {
            if lower == canonical || aliases.contains(lower) {
                if let folder = folders.first(where: { $0.displayName.lowercased() == canonical }) {
                    return folder.folderID
                }
            }
        }

        // Try wellKnownName (Exchange provides this for some folders)
        if let folder = folders.first(where: { !$0.wellKnownName.isEmpty && $0.wellKnownName.lowercased() == lower }) {
            return folder.folderID
        }

        logger.warning("Executor: no folder found for '\(name)'. Available: \(folders.map(\.displayName).joined(separator: ", "))")
        return nil
    }
}
