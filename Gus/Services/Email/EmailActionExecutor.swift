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

@MainActor
final class EmailActionExecutor: @unchecked Sendable {
    private let modelContext: ModelContext
    private let accountID: UUID
    private let mutationPipeline: EmailMutationPipeline
    private let logger = Logger(subsystem: "com.gus", category: "EmailActionExecutor")

    init(modelContext: ModelContext, provider: any EmailProviderProtocol, accessToken: String, accountID: UUID, folderService: EmailFolderService?, executionScope: EmailExecutionScope? = nil) {
        self.modelContext = modelContext
        self.accountID = accountID
        _ = executionScope
        self.mutationPipeline = EmailMutationPipeline(
            modelContext: modelContext,
            folderService: folderService
        ) { resolvedAccountID in
            guard resolvedAccountID == accountID else { return nil }
            return EmailMutationProviderContext(
                provider: provider,
                accessToken: accessToken,
                failureFallback: nil
            )
        }
    }

    func execute(_ intent: EmailCommandIntent, folderContext: String) async -> EmailActionResult {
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
        if targets.isEmpty {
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
        let actionType: String = {
            switch action {
            case .moveToFolder: return "bulkMove"
            case .delete: return "delete"
            case .permanentDelete: return "permanentDelete"
            case .archive: return "archive"
            case .markRead: return "markRead"
            }
        }()
        let destinationLabel: String = {
            switch action {
            case .moveToFolder(let name): return name
            case .delete: return "Deleted Items"
            case .archive: return "Archive"
            case .permanentDelete: return "[permanently deleted]"
            case .markRead: return ""
            }
        }()
        let mutationAction: EmailMutationRequest.Action = {
            switch action {
            case .moveToFolder(let name): return .move(.folderName(name))
            case .delete: return .delete
            case .permanentDelete: return .permanentDelete
            case .archive: return .archive
            case .markRead: return .markRead(true)
            }
        }()
        let outcome = await mutationPipeline.execute(
            EmailMutationRequest(
                accountID: accountID,
                providerMessageIDs: targets,
                action: mutationAction,
                initiator: .aiModel,
                routeType: .model,
                sourceTag: "email_command_executor",
                automationRunID: nil,
                automationStepID: nil
            )
        )

        let summary: String = {
            if outcome.succeeded {
                return "\(actionType.capitalized) \(outcome.affectedMessageIDs.count) email(s)"
            }
            return outcome.validationSummary
        }()
        let originalFolderID = emails.first?.serverFolderID ?? ""
        var result = EmailActionResult(
            actionType: actionType,
            affectedEmailIDs: outcome.affectedMessageIDs,
            originalFolderID: originalFolderID,
            summary: summary,
            canUndo: outcome.canRollback,
            ruleID: nil,
            taskID: nil,
            succeeded: outcome.succeeded,
            errorDetail: outcome.errorDetail
        )
        result.validationSummary = outcome.validationSummary
        result.sourceTag = "email_command_executor"
        return enrich(result, emails: emails, destination: outcome.destinationLabel.isEmpty ? destinationLabel : outcome.destinationLabel)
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
        let result = EmailActionResult(actionType: "unsubscribe", affectedEmailIDs: processed, originalFolderID: "", summary: summary, canUndo: false, ruleID: nil, taskID: nil)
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
        let result = EmailActionResult(actionType: "createTask", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Task created: \(suggestedTitle)", canUndo: true, ruleID: nil, taskID: task.id)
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
            let result = EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Keep rule set for \(message.fromName)", canUndo: true, ruleID: rule.id, taskID: nil)
            return enrich(result, emails: emails)
        }
        return EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [], originalFolderID: "", summary: "Email not found", canUndo: false, ruleID: nil, taskID: nil, succeeded: false, errorDetail: "Email not found in local database")
    }

    // MARK: - Helpers
}
