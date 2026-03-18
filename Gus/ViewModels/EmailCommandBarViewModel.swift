// Gus/ViewModels/EmailCommandBarViewModel.swift
import Foundation
import SwiftData
import OSLog

@Observable
@MainActor
final class EmailCommandBarViewModel {
    // MARK: - UI State
    var inputText: String = ""
    var isProcessing: Bool = false
    var response: EmailCommandResponse? = nil
    var toastMessage: String? = nil
    var showLogPanel: Bool = false
    var pendingUndoRecordID: UUID? = nil

    // MARK: - Context (set by parent view)
    var currentFolderName: String = "Inbox"
    var currentFolderCount: Int = 0
    var selectedEmailID: String? = nil
    var selectedEmailSender: String? = nil
    var selectedEmailSubject: String? = nil
    var visibleEmails: [EmailSummaryItem] = []

    // MARK: - Settings
    var confirmBeforeActing: Bool {
        get { UserDefaults.standard.bool(forKey: "email.confirmBeforeExecuting") }
        set { UserDefaults.standard.set(newValue, forKey: "email.confirmBeforeExecuting") }
    }

    // MARK: - Dependencies
    private let ledger: EmailActionLedger
    private let modelContext: ModelContext
    private let executor: EmailActionExecutor?
    private let interpreter: EmailCommandInterpreter?
    private let interpreterModelID: String
    private let logger = Logger(subsystem: "com.gus", category: "EmailCommandBarViewModel")

    init(ledger: EmailActionLedger, modelContext: ModelContext, provider: (any EmailProviderProtocol)?, accessToken: String, accountID: UUID, folderService: EmailFolderService?, ollamaService: OllamaService?, interpreterModelID: String) {
        self.ledger = ledger
        self.modelContext = modelContext
        self.interpreterModelID = interpreterModelID
        if let provider, let ollama = ollamaService {
            self.executor = EmailActionExecutor(modelContext: modelContext, provider: provider, accessToken: accessToken, accountID: accountID, folderService: folderService)
            self.interpreter = EmailCommandInterpreter(ollamaService: ollama)
        } else {
            self.executor = nil
            self.interpreter = nil
        }
    }

    // MARK: - Submit

    func submit() {
        guard !inputText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let command = inputText
        inputText = ""
        isProcessing = true

        Task {
            await process(command: command)
            isProcessing = false
        }
    }

    private func process(command: String) async {
        guard let interpreter, let executor else {
            response = EmailCommandResponse(intents: [.clarify(question: "Local model not available.", options: [])], summary: "Local model not available.", ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            return
        }

        // Build context and pre-compute system prompt on @MainActor before crossing async boundary
        let context = buildContext()
        let systemPrompt = EmailCommandInterpreter.buildSystemPrompt(context: context)
        let intents = await interpreter.interpretWithSystemPrompt(command: command, systemPrompt: systemPrompt, modelID: interpreterModelID)

        // Handle clarify — show the question, don't execute
        if intents.count == 1, case .clarify(let q, let opts) = intents[0] {
            response = EmailCommandResponse(intents: intents, summary: q, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: q)
            _ = opts
            return
        }

        // Handle history query — answered from ledger, no executor needed
        if intents.count == 1, case .historyQuery(let filter) = intents[0] {
            let entries = ledger.query(containing: filter)
            let answer = entries.isEmpty
                ? "I don't have any record of actions related to that."
                : "On \(formatDate(entries[0].timestamp)) I \(entries[0].summary). Triggered by: \"\(entries[0].triggerDescription)\"."
            response = EmailCommandResponse(
                intents: intents,
                summary: answer,
                ledgerAnswer: answer,
                ledgerRecordIDs: entries.map(\.id),
                followUpQuestion: nil
            )
            return
        }

        let summaryParts = intents.compactMap { intentSummary($0) }
        let summary = summaryParts.joined(separator: " · ")

        if confirmBeforeActing {
            response = EmailCommandResponse(intents: intents, summary: summary, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            // Execution waits for user to call confirmAndExecute()
        } else {
            await executeAll(intents: intents, command: command, summary: summary)
        }

    }

    func confirmAndExecute() {
        guard let pending = response else { return }
        let command = pending.summary
        let intents = pending.intents
        Task {
            await executeAll(intents: intents, command: command, summary: pending.summary)
        }
    }

    private func executeAll(intents: [EmailCommandIntent], command: String, summary: String) async {
        guard let executor else { return }
        for intent in intents {
            let result = await executor.execute(intent, folderContext: currentFolderName)
            ledger.record(result, triggerDescription: command, modelID: interpreterModelID, folderContext: currentFolderName)
        }
        let toastText = summary.isEmpty ? "Done." : summary
        toastMessage = toastText
        pendingUndoRecordID = ledger.recentEntries(limit: 1).first?.id
        response = nil
    }

    func undo() {
        guard let id = pendingUndoRecordID, ledger.canUndo(recordID: id) else { return }

        // Look up the record via recent entries (fetchRecord is private on EmailActionLedger)
        let entries = ledger.recentEntries(limit: 20)
        guard let record = entries.first(where: { $0.id == id }) else {
            ledger.markUndone(recordID: id)
            pendingUndoRecordID = nil
            return
        }

        switch record.actionType {
        case "createRule":
            // Delete the EmailFilterRule from SwiftData using the stored ruleID
            if let ruleID = record.ruleID {
                var descriptor = FetchDescriptor<EmailFilterRule>(
                    predicate: #Predicate { $0.id == ruleID }
                )
                descriptor.fetchLimit = 1
                if let rule = (try? modelContext.fetch(descriptor))?.first {
                    modelContext.delete(rule)
                    try? modelContext.save()
                    logger.info("EmailCommandBarViewModel: undo createRule — deleted rule \(ruleID)")
                } else {
                    logger.warning("EmailCommandBarViewModel: undo createRule — rule \(ruleID) not found")
                }
            }
        case "keepEmail":
            // keepEmail also creates an EmailFilterRule; undo it the same way
            if let ruleID = record.ruleID {
                var descriptor = FetchDescriptor<EmailFilterRule>(
                    predicate: #Predicate { $0.id == ruleID }
                )
                descriptor.fetchLimit = 1
                if let rule = (try? modelContext.fetch(descriptor))?.first {
                    modelContext.delete(rule)
                    try? modelContext.save()
                    logger.info("EmailCommandBarViewModel: undo keepEmail — deleted rule \(ruleID)")
                } else {
                    logger.warning("EmailCommandBarViewModel: undo keepEmail — rule \(ruleID) not found")
                }
            }
        case "bulkMove", "archive":
            // Reversing a move/archive requires calling the provider to move messages back.
            // This is not implemented at this time — the originalFolderID is captured but
            // provider-level reversal requires async work outside this sync context.
            logger.warning("EmailCommandBarViewModel: undo for \(record.actionType) not yet implemented — would need to move \(record.affectedEmailIDs.count) message(s) back to folder '\(record.originalFolderID)'")
        case "delete":
            // Restoring from trash requires a provider method not yet available.
            logger.warning("EmailCommandBarViewModel: undo for delete not yet implemented — cannot restore \(record.affectedEmailIDs.count) message(s) from trash")
        default:
            logger.info("EmailCommandBarViewModel: undo for action type '\(record.actionType)' — no reversal needed")
        }

        ledger.markUndone(recordID: id)
        pendingUndoRecordID = nil
        toastMessage = "Undone."
        logger.info("Undo executed for record \(id)")
    }

    func dismissToast() { toastMessage = nil }

    // MARK: - Context

    private func buildContext() -> EmailCommandContext {
        EmailCommandContext(
            folderName: currentFolderName,
            folderEmailCount: currentFolderCount,
            selectedEmailID: selectedEmailID,
            selectedEmailSender: selectedEmailSender,
            selectedEmailSubject: selectedEmailSubject,
            visibleEmails: visibleEmails,
            recentLedgerEntries: ledger.recentEntries(limit: 5)
        )
    }

    // MARK: - Helpers

    private func intentSummary(_ intent: EmailCommandIntent) -> String? {
        switch intent {
        case .bulkAction(let ids, let action, _):
            let count = ids.count == 0 ? "all" : "\(ids.count)"
            switch action {
            case .moveToFolder(let name): return "Move \(count) → \(name)"
            case .delete: return "Delete \(count)"
            case .permanentDelete: return "Permanently delete \(count)"
            case .archive: return "Archive \(count)"
            case .markRead: return "Mark \(count) read"
            }
        case .unsubscribe(let ids): return "Unsubscribe from \(ids.count)"
        case .createRule(let spec): return "Create rule: \(spec.humanDescription)"
        case .search(let q): return "Search: \(q)"
        case .historyQuery(let f): return "History: \(f)"
        case .createTask(_, let title): return "Create task: \(title)"
        case .keepEmail(_, let pref):
            switch pref {
            case .alwaysInbox: return "Keep in inbox"
            case .summarizeIfRelevant: return "Keep + summarize"
            case .moveToFolder(let name): return "Keep → \(name)"
            }
        case .clarify: return nil
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
