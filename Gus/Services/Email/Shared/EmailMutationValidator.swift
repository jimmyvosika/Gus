import Foundation
import SwiftData

struct EmailMutationProviderContext {
    let provider: any EmailProviderProtocol
    let accessToken: String
    let failureFallback: ((PendingEmailAction) -> Void)?
}

struct EmailMutationValidationError: Error {
    let summary: String
    let detail: String
}

struct EmailMutationValidationContext {
    let providerContext: EmailMutationProviderContext
    let messagesByProviderID: [String: EmailMessage]
    let originalFolderByMessageID: [String: String]
    let destinationFolderID: String
    let destinationLabel: String
    let validationSummary: String
}

@MainActor
final class EmailMutationValidator {
    typealias ProviderResolver = (UUID) -> EmailMutationProviderContext?

    private let modelContext: ModelContext
    private let folderService: EmailFolderService?
    private let providerResolver: ProviderResolver

    init(
        modelContext: ModelContext,
        folderService: EmailFolderService?,
        providerResolver: @escaping ProviderResolver
    ) {
        self.modelContext = modelContext
        self.folderService = folderService
        self.providerResolver = providerResolver
    }

    func validate(_ request: EmailMutationRequest) -> Result<EmailMutationValidationContext, EmailMutationValidationError> {
        guard let providerContext = providerResolver(request.accountID) else {
            return .failure(.init(
                summary: "Account is unavailable for this mutation.",
                detail: "Could not resolve provider context or access token."
            ))
        }
        let ids = Array(Set(request.providerMessageIDs))
        guard !ids.isEmpty else {
            return .failure(.init(
                summary: "No target messages were provided.",
                detail: "Mutation request requires at least one provider message ID."
            ))
        }

        let accountID = request.accountID
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.accountID == accountID
            }
        )
        let messages = (try? modelContext.fetch(descriptor)) ?? []
        let byID = Dictionary(uniqueKeysWithValues: messages.map { ($0.providerMessageID, $0) })

        let missing = ids.filter { byID[$0] == nil }
        if !missing.isEmpty {
            return .failure(.init(
                summary: "Some selected messages are out of scope.",
                detail: "Missing account-scoped messages: \(missing.joined(separator: ", "))"
            ))
        }

        switch request.action {
        case .markRead:
            if !providerContext.provider.supportsMarkRead {
                return .failure(.init(
                    summary: "Mark read is unsupported by this provider.",
                    detail: "Provider capability supportsMarkRead is false."
                ))
            }
        case .setFlag:
            if !providerContext.provider.supportsFlagging {
                return .failure(.init(
                    summary: "Flagging is unsupported by this provider.",
                    detail: "Provider capability supportsFlagging is false."
                ))
            }
        case .move:
            if !providerContext.provider.supportsFolderMove {
                return .failure(.init(
                    summary: "Move is unsupported by this provider.",
                    detail: "Provider capability supportsFolderMove is false."
                ))
            }
        case .permanentDelete:
            if !providerContext.provider.supportsPermanentDelete {
                return .failure(.init(
                    summary: "Permanent delete is unsupported by this provider.",
                    detail: "Provider capability supportsPermanentDelete is false."
                ))
            }
        case .archive, .delete:
            break
        }

        let destination = resolveDestination(for: request.action, accountID: request.accountID)
        if case .failure(let error) = destination {
            return .failure(error)
        }

        let originalFolders = ids.reduce(into: [String: String]()) { partial, id in
            partial[id] = byID[id]?.serverFolderID ?? ""
        }

        let resolved = (try? destination.get()) ?? ("", "")
        return .success(EmailMutationValidationContext(
            providerContext: providerContext,
            messagesByProviderID: byID,
            originalFolderByMessageID: originalFolders,
            destinationFolderID: resolved.0,
            destinationLabel: resolved.1,
            validationSummary: "Validated \(ids.count) message(s) in account scope."
        ))
    }

    func actionLabel(for action: EmailMutationRequest.Action) -> String {
        switch action {
        case .archive:
            return "archive"
        case .delete:
            return "delete"
        case .permanentDelete:
            return "permanentDelete"
        case .markRead(let isRead):
            return isRead ? "markRead" : "markUnread"
        case .setFlag(let flagged):
            return flagged ? "setFlag" : "clearFlag"
        case .move:
            return "move"
        }
    }

    private func resolveDestination(
        for action: EmailMutationRequest.Action,
        accountID: UUID
    ) -> Result<(String, String), EmailMutationValidationError> {
        switch action {
        case .move(let destination):
            switch destination {
            case .folderID(let folderID):
                let cleaned = folderID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else {
                    return .failure(.init(
                        summary: "Move destination is missing.",
                        detail: "Destination folder ID cannot be empty."
                    ))
                }
                return .success((cleaned, cleaned))
            case .folderName(let folderName):
                guard let folderService else {
                    return .failure(.init(
                        summary: "Move destination could not be resolved.",
                        detail: "Folder service is unavailable for name-based resolution."
                    ))
                }
                guard let folderID = resolveFolderID(name: folderName, accountID: accountID, folderService: folderService) else {
                    return .failure(.init(
                        summary: "Unknown destination folder '\(folderName)'.",
                        detail: "Could not resolve destination folder ID."
                    ))
                }
                return .success((folderID, folderName))
            }
        default:
            return .success(("", ""))
        }
    }

    private func resolveFolderID(name: String, accountID: UUID, folderService: EmailFolderService) -> String? {
        let lower = name.lowercased()
        let folders = folderService.foldersForAccount(accountID)

        if let folder = folders.first(where: { $0.displayName.lowercased() == lower }) {
            return folder.folderID
        }
        if let folder = folders.first(where: { !$0.wellKnownName.isEmpty && $0.wellKnownName.lowercased() == lower }) {
            return folder.folderID
        }

        let aliasPairs: [(String, [String])] = [
            ("junk email", ["junkemail", "junk", "junk mail", "spam"]),
            ("deleted items", ["deleteditems", "deleted", "trash", "bin"]),
            ("sent items", ["sentitems", "sent", "sent mail"]),
            ("drafts", ["draft"]),
            ("inbox", []),
            ("archive", [])
        ]

        for (canonical, aliases) in aliasPairs where lower == canonical || aliases.contains(lower) {
            if let folder = folders.first(where: { $0.displayName.lowercased() == canonical }) {
                return folder.folderID
            }
        }

        return nil
    }
}
