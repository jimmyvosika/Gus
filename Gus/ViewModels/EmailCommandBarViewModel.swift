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
    var lastRouteType: EmailExecutionRouteType = .manual
    var lastConfidence: Double = 1.0
    var activeAccountID: UUID?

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
    private let skillRouter: EmailSkillRouter
    private let logger = Logger(subsystem: "com.gus", category: "EmailCommandBarViewModel")
    private var lastOllamaErrorAt: Date?
    private var lastExecutedCommand: String?
    private var lastExecutedIntents: [EmailCommandIntent]?
    private var learnTask: Task<Void, Never>?

    init(ledger: EmailActionLedger, modelContext: ModelContext, provider: (any EmailProviderProtocol)?, accessToken: String, accountID: UUID, folderService: EmailFolderService?, ollamaService: OllamaService?, interpreterModelID: String) {
        self.ledger = ledger
        self.modelContext = modelContext
        self.interpreterModelID = interpreterModelID
        self.skillRouter = EmailSkillRouter()
        self.activeAccountID = accountID
        let executionScope = EmailExecutionScope(
            accountIDs: [accountID],
            selectedProviderMessageID: nil,
            visibleProviderMessageIDs: [],
            folderName: "Inbox"
        )
        if let provider, let ollama = ollamaService {
            self.executor = EmailActionExecutor(
                modelContext: modelContext,
                provider: provider,
                accessToken: accessToken,
                accountID: accountID,
                folderService: folderService,
                executionScope: executionScope
            )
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
        guard let executor else {
            response = EmailCommandResponse(intents: [.clarify(question: "Email executor not available.", options: [])], summary: "Email executor not available.", ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            return
        }

        // FAST PATH: Try skill router first (instant, no LLM needed)
        let emailIDs = visibleEmails.map(\.id)
        logger.info("Process command: '\(command)' | selectedEmail=\(self.selectedEmailID ?? "nil") | visibleCount=\(emailIDs.count)")
        if let routeResult = skillRouter.routeWithDetails(command: command, selectedEmailID: selectedEmailID, visibleEmailIDs: emailIDs) {
            let summaryParts = routeResult.intents.compactMap { intentSummary($0) }
            let summary = summaryParts.joined(separator: " · ")
            logger.info("Skill router handled command instantly: \(command)")
            lastRouteType = .skill
            lastConfidence = 1.0

            if confirmBeforeActing {
                response = EmailCommandResponse(intents: routeResult.intents, summary: summary, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            } else {
                let source = routeResult.source == .builtIn ? "skill-router (built-in)" : "skill-router (learned)"
                await executeAll(intents: routeResult.intents, command: command, summary: summary, routingMethod: source, skillPattern: routeResult.matchedPattern)
            }
            return
        }

        // SLOW PATH: Use LLM interpreter
        guard let interpreter else {
            response = EmailCommandResponse(intents: [.clarify(question: "Local model not available.", options: [])], summary: "Local model not available.", ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
            return
        }

        // Build context and pre-compute system prompt on @MainActor before crossing async boundary
        let context = buildContext()
        let systemPrompt = EmailCommandInterpreter.buildSystemPrompt(context: context)
        let intents = await interpreter.interpretWithSystemPrompt(command: command, systemPrompt: systemPrompt, modelID: interpreterModelID)
        lastRouteType = .model
        lastConfidence = 0.7

        // Handle clarify — show the question, don't execute
        if intents.count == 1, case .clarify(let q, let opts) = intents[0] {
            // Throttle repeated Ollama-unreachable errors to avoid spamming the user
            if q.contains("couldn't reach the local model") {
                if let lastError = lastOllamaErrorAt, Date().timeIntervalSince(lastError) < 30 {
                    return // suppress duplicate error within 30 seconds
                }
                lastOllamaErrorAt = Date()
            }
            response = EmailCommandResponse(intents: intents, summary: q, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: q)
            // Auto-dismiss error-style clarify messages (no options = not actionable)
            if opts.isEmpty {
                let isOllamaError = q.contains("couldn't reach the local model")
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(isOllamaError ? 4 : 8))
                    guard let self else { return }
                    // Only clear if the same no-option clarify is still showing (don't clobber new responses)
                    if case .clarify(_, let currentOpts)? = self.response?.intents.first, currentOpts.isEmpty {
                        self.response = nil
                    }
                }
            }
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
            await executeAll(intents: intents, command: command, summary: summary, routingMethod: "llm (\(interpreterModelID))")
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

    private func executeAll(intents: [EmailCommandIntent], command: String, summary: String, routingMethod: String = "", skillPattern: String = "", llmRawOutput: String = "") async {
        guard let executor else { return }
        var anySuccess = false
        for intent in intents {
            var result = await executor.execute(intent, folderContext: currentFolderName)
            result.accountID = activeAccountID
            result.actorType = routingMethod.contains("skill") ? .aiSkill : (routingMethod.contains("llm") ? .aiModel : .user)
            result.routeType = routingMethod.contains("skill") ? .skill : (routingMethod.contains("llm") ? .model : .manual)
            result.confidence = lastConfidence
            ledger.record(
                result,
                triggerDescription: command,
                modelID: interpreterModelID,
                folderContext: currentFolderName,
                routingMethod: routingMethod,
                skillPatternMatched: skillPattern,
                llmRawOutput: llmRawOutput
            )
            if !result.affectedEmailIDs.isEmpty {
                anySuccess = true
            }
        }

        if anySuccess {
            toastMessage = summary.isEmpty ? "Done." : summary
        } else {
            toastMessage = "Action failed — no emails were affected."
            logger.warning("executeAll: all intents produced 0 affected emails for command '\(command)'")
        }
        pendingUndoRecordID = ledger.recentEntries(limit: 1).first?.id
        response = nil

        // Notify inbox to refresh immediately so actioned emails disappear from the list
        NotificationCenter.default.post(name: .emailCommandDidExecute, object: nil)

        // Schedule learning ONLY if at least one action succeeded — don't learn failures
        if anySuccess {
            let cmd = command
            let learnIntents = intents
            learnTask?.cancel()
            learnTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled else { return }
                self.skillRouter.learn(command: cmd, intents: learnIntents)
            }
        }
    }

    func undo() {
        // Cancel the learning task — user explicitly reversed the action, so don't teach it
        learnTask?.cancel()
        learnTask = nil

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

    func clearActivityLog() {
        ledger.clearAll()
        toastMessage = "Activity log cleared."
    }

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
