import Foundation
import SwiftData

struct EmailMutationRequest {
    enum Action {
        case archive
        case delete
        case permanentDelete
        case markRead(Bool)
        case setFlag(Bool)
        case move(EmailMutationDestination)
    }

    let accountID: UUID
    let providerMessageIDs: [String]
    let action: Action
    let initiator: EmailExecutionActorType
    let routeType: EmailExecutionRouteType
    let sourceTag: String
    let automationRunID: UUID?
    let automationStepID: UUID?
}

enum EmailMutationDestination: Equatable {
    case folderID(String)
    case folderName(String)
}

struct EmailMutationRollbackEntry: Codable, Equatable {
    let providerMessageID: String
    let previousFolderID: String
}

struct EmailMutationOutcome {
    let succeeded: Bool
    let errorDetail: String
    let affectedMessageIDs: [String]
    let failedMessageIDs: [String]
    let canRollback: Bool
    let rollbackPayload: [EmailMutationRollbackEntry]
    let validationSummary: String
    let traceLines: [String]
    let actionLabel: String
    let destinationLabel: String
    let destinationFolderID: String
}

@MainActor
final class EmailMutationPipeline {
    typealias ProviderResolver = (UUID) -> EmailMutationProviderContext?

    private let modelContext: ModelContext
    private let validator: EmailMutationValidator

    init(modelContext: ModelContext, folderService: EmailFolderService?, providerResolver: @escaping ProviderResolver) {
        self.modelContext = modelContext
        self.validator = EmailMutationValidator(
            modelContext: modelContext,
            folderService: folderService,
            providerResolver: providerResolver
        )
    }

    func execute(_ request: EmailMutationRequest) async -> EmailMutationOutcome {
        switch validator.validate(request) {
        case .failure(let error):
            return EmailMutationOutcome(
                succeeded: false,
                errorDetail: error.detail,
                affectedMessageIDs: [],
                failedMessageIDs: request.providerMessageIDs,
                canRollback: false,
                rollbackPayload: [],
                validationSummary: error.summary,
                traceLines: ["Validation blocked: \(error.detail)"],
                actionLabel: validator.actionLabel(for: request.action),
                destinationLabel: "",
                destinationFolderID: ""
            )
        case .success(let context):
            return await executeValidated(request: request, context: context)
        }
    }

    func rollback(
        accountID: UUID,
        entries: [EmailMutationRollbackEntry],
        initiator: EmailExecutionActorType,
        routeType: EmailExecutionRouteType,
        sourceTag: String
    ) async -> EmailMutationOutcome {
        guard !entries.isEmpty else {
            return EmailMutationOutcome(
                succeeded: false,
                errorDetail: "Rollback requested with no rollback payload.",
                affectedMessageIDs: [],
                failedMessageIDs: [],
                canRollback: false,
                rollbackPayload: [],
                validationSummary: "Rollback payload missing",
                traceLines: ["Rollback blocked: missing payload"],
                actionLabel: "rollback",
                destinationLabel: "",
                destinationFolderID: ""
            )
        }
        let messageIDs = entries.map(\.providerMessageID)
        let request = EmailMutationRequest(
            accountID: accountID,
            providerMessageIDs: messageIDs,
            action: .move(.folderID(entries[0].previousFolderID)),
            initiator: initiator,
            routeType: routeType,
            sourceTag: sourceTag,
            automationRunID: nil,
            automationStepID: nil
        )
        return await execute(request)
    }

    private func executeValidated(
        request: EmailMutationRequest,
        context: EmailMutationValidationContext
    ) async -> EmailMutationOutcome {
        var affected = [String]()
        var failed = [String]()
        var traces = ["[\(request.sourceTag)] \(context.validationSummary)"]
        var errorParts = [String]()
        var rollback = [EmailMutationRollbackEntry]()

        for targetID in request.providerMessageIDs {
            guard let message = context.messagesByProviderID[targetID] else {
                failed.append(targetID)
                errorParts.append("\(targetID): message missing from validation set")
                continue
            }
            do {
                let resultingID = try await executeMutation(
                    request.action,
                    message: message,
                    accountContext: context.providerContext,
                    destinationFolderID: context.destinationFolderID
                )
                if let oldFolder = context.originalFolderByMessageID[targetID], !oldFolder.isEmpty {
                    if case .archive = request.action {
                        rollback.append(.init(providerMessageID: resultingID, previousFolderID: oldFolder))
                    } else if case .delete = request.action {
                        rollback.append(.init(providerMessageID: resultingID, previousFolderID: oldFolder))
                    } else if case .move = request.action {
                        rollback.append(.init(providerMessageID: resultingID, previousFolderID: oldFolder))
                    }
                }
                affected.append(resultingID)
                traces.append("ok \(targetID) -> \(resultingID)")
            } catch {
                failed.append(targetID)
                errorParts.append("\(targetID): \(error.localizedDescription)")
                traces.append("fail \(targetID): \(error.localizedDescription)")
                if let fallback = pendingFallback(for: request.action, destinationFolderID: context.destinationFolderID) {
                    context.providerContext.failureFallback?(
                        PendingEmailAction(
                            providerMessageID: targetID,
                            accountID: request.accountID,
                            action: fallback.action,
                            parameters: fallback.parameters
                        )
                    )
                }
            }
        }

        let canRollback = !rollback.isEmpty && failed.isEmpty
        let succeeded = failed.isEmpty
        return EmailMutationOutcome(
            succeeded: succeeded,
            errorDetail: errorParts.joined(separator: "; "),
            affectedMessageIDs: affected,
            failedMessageIDs: failed,
            canRollback: canRollback,
            rollbackPayload: rollback,
            validationSummary: context.validationSummary,
            traceLines: traces,
            actionLabel: validator.actionLabel(for: request.action),
            destinationLabel: context.destinationLabel,
            destinationFolderID: context.destinationFolderID
        )
    }

    private func executeMutation(
        _ action: EmailMutationRequest.Action,
        message: EmailMessage,
        accountContext: EmailMutationProviderContext,
        destinationFolderID: String
    ) async throws -> String {
        let provider = accountContext.provider
        let token = accountContext.accessToken
        let currentID = message.providerMessageID

        switch action {
        case .archive:
            try await provider.archive(accessToken: token, messageID: currentID)
            message.isArchived = true
            return currentID
        case .delete:
            try await provider.delete(accessToken: token, messageID: currentID)
            return currentID
        case .permanentDelete:
            try await provider.permanentDelete(accessToken: token, messageID: currentID)
            return currentID
        case .markRead(let isRead):
            try await provider.markRead(accessToken: token, messageID: currentID, isRead: isRead)
            message.isRead = isRead
            return currentID
        case .setFlag(let flagged):
            try await provider.setFlag(accessToken: token, messageID: currentID, flagged: flagged)
            message.isStarred = flagged
            return currentID
        case .move:
            let newID = try await provider.moveMessage(
                accessToken: token,
                messageID: currentID,
                destinationFolderID: destinationFolderID
            )
            message.serverFolderID = destinationFolderID
            if newID != currentID {
                message.providerMessageID = newID
            }
            return newID
        }
    }

    private func pendingFallback(
        for action: EmailMutationRequest.Action,
        destinationFolderID: String
    ) -> (action: PendingActionType, parameters: [String: String])? {
        switch action {
        case .archive:
            return (.archive, [:])
        case .delete:
            return (.delete, [:])
        case .permanentDelete:
            return nil
        case .markRead(let isRead):
            return (isRead ? .markRead : .markUnread, [:])
        case .setFlag(let flagged):
            return (flagged ? .star : .unstar, [:])
        case .move:
            guard !destinationFolderID.isEmpty else { return nil }
            return (.move, ["destinationFolderID": destinationFolderID])
        }
    }
}
