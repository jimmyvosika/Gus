import Foundation
import SwiftData
import os

/// Sends agent escalation emails via the first connected email account.
final class EmailEscalationService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let syncService: EmailSyncService
    private let logger = Logger(subsystem: "com.gus", category: "EmailEscalationService")

    init(modelContext: ModelContext, syncService: EmailSyncService) {
        self.modelContext = modelContext
        self.syncService = syncService
    }

    /// Whether email escalation is available (has an active account and recipient configured).
    var isAvailable: Bool {
        let recipient = KeychainHelper.load(key: .emailEscalationRecipient)
        guard let recipient, !recipient.isEmpty else { return false }
        return !activeAccounts.isEmpty
    }

    /// Send an escalation email for a question from an agent task.
    @MainActor
    func sendEscalation(taskTitle: String, question: String) async {
        guard let recipient = KeychainHelper.load(key: .emailEscalationRecipient),
              !recipient.isEmpty else {
            logger.warning("No escalation recipient configured")
            return
        }

        guard let account = activeAccounts.first else {
            logger.warning("No active email account for escalation")
            return
        }

        guard let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            logger.warning("No access token for escalation account")
            return
        }

        let provider = syncService.providerFor(account)
        let data = EmailComposeData(
            toAddresses: [recipient],
            ccAddresses: [],
            bccAddresses: [],
            subject: "[GUS] Agent needs input: \(taskTitle)",
            bodyText: """
            GUS Agent Task: \(taskTitle)

            The agent has a question that requires your input:

            \(question)

            Reply to this email or open GUS to respond.
            """,
            bodyHTML: ""
        )

        do {
            try await provider.send(accessToken: token, data: data)
            logger.info("Sent escalation email to \(recipient)")
        } catch {
            logger.error("Failed to send escalation email: \(error)")
        }
    }

    private var activeAccounts: [EmailAccount] {
        let descriptor = FetchDescriptor<EmailAccount>(
            predicate: #Predicate { $0.isActive }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}
