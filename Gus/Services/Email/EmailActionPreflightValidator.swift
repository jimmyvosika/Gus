import Foundation
import SwiftData

struct EmailActionPreflightResult: Sendable {
    let isValid: Bool
    let errorSummary: String?
    let errorDetail: String?
    let affectedAccountIDs: Set<UUID>
}

@MainActor
final class EmailActionPreflightValidator {
    private let modelContext: ModelContext
    private let provider: any EmailProviderProtocol
    private let executionScope: EmailExecutionScope

    init(modelContext: ModelContext, provider: any EmailProviderProtocol, executionScope: EmailExecutionScope) {
        self.modelContext = modelContext
        self.provider = provider
        self.executionScope = executionScope
    }

    func validate(intent: EmailCommandIntent) -> EmailActionPreflightResult {
        switch intent {
        case .bulkAction(let ids, let action, let excludeIDs):
            let targetIDs = Set(ids).subtracting(excludeIDs)
            let accountIDs = accountIDs(forProviderMessageIDs: Array(targetIDs))
            if accountIDs.isEmpty && !targetIDs.isEmpty {
                return .init(
                    isValid: false,
                    errorSummary: "No matching emails in current scope.",
                    errorDetail: "The selected messages are no longer available for this account context.",
                    affectedAccountIDs: []
                )
            }
            if !accountIDs.isSubset(of: executionScope.accountIDs) {
                return .init(
                    isValid: false,
                    errorSummary: "Cross-account action blocked.",
                    errorDetail: "This action targets messages outside the active account scope.",
                    affectedAccountIDs: accountIDs
                )
            }
            if case .moveToFolder = action, !provider.supportsFolderMove {
                return .init(
                    isValid: false,
                    errorSummary: "Move is unsupported by this provider.",
                    errorDetail: "Provider does not support moving messages between folders.",
                    affectedAccountIDs: accountIDs
                )
            }
            if case .markRead = action, !provider.supportsMarkRead {
                return .init(
                    isValid: false,
                    errorSummary: "Mark read is unsupported by this provider.",
                    errorDetail: "Provider does not support read/unread mutation.",
                    affectedAccountIDs: accountIDs
                )
            }
            if case .permanentDelete = action, !provider.supportsPermanentDelete {
                return .init(
                    isValid: false,
                    errorSummary: "Permanent delete is unsupported.",
                    errorDetail: "Provider does not support permanent delete.",
                    affectedAccountIDs: accountIDs
                )
            }
            return .init(isValid: true, errorSummary: nil, errorDetail: nil, affectedAccountIDs: accountIDs)
        case .unsubscribe(let ids):
            let accountIDs = accountIDs(forProviderMessageIDs: ids)
            guard accountIDs.isSubset(of: executionScope.accountIDs) else {
                return .init(
                    isValid: false,
                    errorSummary: "Cross-account unsubscribe blocked.",
                    errorDetail: "Unsubscribe targets emails from a different account scope.",
                    affectedAccountIDs: accountIDs
                )
            }
            return .init(isValid: true, errorSummary: nil, errorDetail: nil, affectedAccountIDs: accountIDs)
        default:
            return .init(isValid: true, errorSummary: nil, errorDetail: nil, affectedAccountIDs: executionScope.accountIDs)
        }
    }

    private func accountIDs(forProviderMessageIDs ids: [String]) -> Set<UUID> {
        guard !ids.isEmpty else { return [] }
        let descriptor = FetchDescriptor<EmailMessage>()
        let all = (try? modelContext.fetch(descriptor)) ?? []
        return Set(all.filter { ids.contains($0.providerMessageID) }.map(\.accountID))
    }
}
