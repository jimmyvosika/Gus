import Foundation
import SwiftData
import os

/// Handles sending, replying, and draft management for email.
@Observable
final class EmailComposeService: @unchecked Sendable {
    private(set) var isSending: Bool = false
    private(set) var lastError: String? = nil

    private let modelContext: ModelContext
    private let syncService: EmailSyncService
    private let logger = Logger(subsystem: "com.gus", category: "EmailComposeService")

    init(modelContext: ModelContext, syncService: EmailSyncService) {
        self.modelContext = modelContext
        self.syncService = syncService
    }

    /// Send a new email from the given account.
    @MainActor
    func send(account: EmailAccount, data: EmailComposeData) async throws {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }

        guard let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw ComposeError.noToken
        }

        let provider = syncService.providerFor(account)
        try await provider.send(accessToken: token, data: data)
        logger.info("Sent email to \(data.toAddresses.joined(separator: ", "))")
        lastError = nil
    }

    /// Reply to an existing message.
    @MainActor
    func reply(account: EmailAccount, messageID: String, data: EmailComposeData) async throws {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }

        guard let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw ComposeError.noToken
        }

        let provider = syncService.providerFor(account)
        try await provider.reply(accessToken: token, messageID: messageID, data: data)
        logger.info("Replied to message \(messageID)")
        lastError = nil
    }

    /// Forward a message as a new outbound email.
    @MainActor
    func forward(account: EmailAccount, data: EmailComposeData) async throws {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }

        guard let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw ComposeError.noToken
        }

        let provider = syncService.providerFor(account)
        try await provider.send(accessToken: token, data: data)
        logger.info("Forwarded email to \(data.toAddresses.joined(separator: ", "))")
        lastError = nil
    }

    /// Save a draft.
    @MainActor
    func saveDraft(_ draft: EmailDraft) {
        draft.updatedAt = Date()
        if draft.modelContext == nil {
            modelContext.insert(draft)
        }
        try? modelContext.save()
    }

    /// Fetch drafts for an account.
    func drafts(for accountID: UUID) -> [EmailDraft] {
        let descriptor = FetchDescriptor<EmailDraft>(
            predicate: #Predicate { $0.accountID == accountID && $0.isDraft && !$0.isSent },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    @MainActor
    func deleteDraft(_ draft: EmailDraft) {
        modelContext.delete(draft)
        try? modelContext.save()
    }

    /// Create a pre-filled reply draft from a message.
    static func replyDraft(from message: EmailMessage, accountID: UUID) -> EmailDraft {
        let draft = EmailDraft(accountID: accountID)
        draft.toAddresses = [message.fromAddress]
        draft.subject = message.subject.hasPrefix("Re:") ? message.subject : "Re: \(message.subject)"
        draft.inReplyToMessageID = message.providerMessageID
        draft.threadID = message.threadID
        return draft
    }
}

enum ComposeError: Error, LocalizedError {
    case noToken

    var errorDescription: String? {
        switch self {
        case .noToken: "No access token available. Please re-authenticate."
        }
    }
}
