// Gus/Services/Email/EmailActionExecutor.swift
import Foundation
import SwiftData
import OSLog

final class EmailActionExecutor: @unchecked Sendable {
    private let modelContext: ModelContext
    private let provider: any EmailProviderProtocol
    private let accessToken: String
    private let accountID: UUID
    private let folderService: EmailFolderService?
    private let logger = Logger(subsystem: "com.gus", category: "EmailActionExecutor")

    init(modelContext: ModelContext, provider: any EmailProviderProtocol, accessToken: String, accountID: UUID, folderService: EmailFolderService?) {
        self.modelContext = modelContext
        self.provider = provider
        self.accessToken = accessToken
        self.accountID = accountID
        self.folderService = folderService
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

    // MARK: - Bulk Actions

    private func executeBulkAction(emailIDs: [String], action: BulkEmailAction, excludeIDs: [String]) async -> EmailActionResult {
        let targets = emailIDs.filter { !excludeIDs.contains($0) }
        let actionType: String
        let canUndo: Bool
        var originalFolderID: String = ""

        switch action {
        case .moveToFolder(let name):
            actionType = "bulkMove"
            canUndo = true
            // Capture source folder ID from the first affected message before moving
            if let firstID = targets.first {
                let allMessages = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
                originalFolderID = allMessages.first(where: { $0.providerMessageID == firstID })?.serverFolderID ?? ""
            }
            guard let folderID = resolveFolderID(name: name) else {
                logger.warning("Executor: could not resolve folder '\(name)'")
                return EmailActionResult(actionType: actionType, affectedEmailIDs: [], originalFolderID: "", summary: "Unknown folder: \(name)", canUndo: false, ruleID: nil, taskID: nil)
            }
            for id in targets {
                try? await provider.moveMessage(accessToken: accessToken, messageID: id, destinationFolderID: folderID)
            }
        case .delete:
            actionType = "delete"
            canUndo = true
            for id in targets { try? await provider.delete(accessToken: accessToken, messageID: id) }
        case .permanentDelete:
            actionType = "permanentDelete"
            canUndo = false
            for id in targets { try? await provider.permanentDelete(accessToken: accessToken, messageID: id) }
        case .archive:
            actionType = "archive"
            canUndo = true
            // Capture source folder ID from the first affected message before archiving
            if let firstID = targets.first {
                let allMessages = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
                originalFolderID = allMessages.first(where: { $0.providerMessageID == firstID })?.serverFolderID ?? ""
            }
            for id in targets { try? await provider.archive(accessToken: accessToken, messageID: id) }
        case .markRead:
            actionType = "markRead"
            canUndo = false
            for id in targets { try? await provider.markRead(accessToken: accessToken, messageID: id, isRead: true) }
        }

        let summary = "\(actionType.capitalized) \(targets.count) email(s)"
        return EmailActionResult(actionType: actionType, affectedEmailIDs: targets, originalFolderID: originalFolderID, summary: summary, canUndo: canUndo, ruleID: nil, taskID: nil)
    }

    // MARK: - Unsubscribe

    private func executeUnsubscribe(emailIDs: [String]) async -> EmailActionResult {
        var processed = [String]()
        let emails = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
        for emailID in emailIDs {
            if let message = emails.first(where: { $0.providerMessageID == emailID }),
               !message.unsubscribeURL.isEmpty {
                await sendUnsubscribeRequest(url: message.unsubscribeURL)
                processed.append(emailID)
            } else {
                logger.warning("Executor: no unsubscribeURL for email \(emailID)")
            }
        }
        return EmailActionResult(actionType: "unsubscribe", affectedEmailIDs: processed, originalFolderID: "", summary: "Unsubscribed from \(processed.count) sender(s)", canUndo: false, ruleID: nil, taskID: nil)
    }

    private func sendUnsubscribeRequest(url: String) async {
        guard let requestURL = URL(string: url) else { return }
        if url.hasPrefix("https://") {
            var request = URLRequest(url: requestURL)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = "List-Unsubscribe=One-Click".data(using: .utf8)
            _ = try? await URLSession.shared.data(for: request)
        } else if url.hasPrefix("mailto:") {
            // mailto: unsubscribe requires sending a blank email to the given address.
            // Full compose-service integration is not implemented here; log a warning so
            // the user knows manual action is needed.
            logger.warning("Executor: mailto: unsubscribe not implemented, URL: \(url)")
        }
    }

    // MARK: - Create Rule

    private func executeCreateRule(spec: EmailRuleSpec) async -> EmailActionResult {
        let rule = EmailFilterRule(name: spec.humanDescription)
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
        let all = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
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
        return EmailActionResult(actionType: "createTask", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Task created: \(suggestedTitle)", canUndo: true, ruleID: nil, taskID: task.id)
    }

    // MARK: - Keep Email

    private func executeKeepEmail(emailID: String, preference: KeepPreference) -> EmailActionResult {
        let emails = (try? modelContext.fetch(FetchDescriptor<EmailMessage>())) ?? []
        if let message = emails.first(where: { $0.providerMessageID == emailID }) {
            let rule = EmailFilterRule(name: "Keep: \(message.fromName)")
            rule.fromPattern = "%\(message.fromAddress)%"
            rule.action = .label
            switch preference {
            case .alwaysInbox: rule.targetLabel = "INBOX"
            case .summarizeIfRelevant: rule.targetLabel = "GUS - Digest"
            case .moveToFolder(let name): rule.targetLabel = name
            }
            modelContext.insert(rule)
            try? modelContext.save()
            return EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [emailID], originalFolderID: "", summary: "Keep rule set for \(message.fromName)", canUndo: true, ruleID: rule.id, taskID: nil)
        }
        return EmailActionResult(actionType: "keepEmail", affectedEmailIDs: [], originalFolderID: "", summary: "Email not found", canUndo: false, ruleID: nil, taskID: nil)
    }

    // MARK: - Helpers

    private func resolveFolderID(name: String) -> String? {
        guard let service = folderService else { return nil }
        let folders = service.foldersForAccount(accountID)
        return folders.first(where: { $0.displayName.lowercased() == name.lowercased() })?.folderID
    }
}
