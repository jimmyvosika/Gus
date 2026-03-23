// Gus/ViewModels/EmailCommandBarViewModel.swift
import Foundation
import SwiftData
import OSLog

/// Explicit, user-facing representation of what commands will target.
/// Three mutually exclusive modes determined by selection and context state.
enum CommandTargetMode: Equatable {
    /// Single active message is the command target.
    case activeMessage(sender: String, subject: String, isRead: Bool, isStarred: Bool)
    /// Multiple messages selected — commands act on the selection.
    case multiSelection(count: Int)
    /// No specific selection — commands act on the visible list.
    case visibleList(folderName: String, messageCount: Int)

    var shortLabel: String {
        switch self {
        case .activeMessage(let sender, _, _, _):
            let truncated = sender.count > 20 ? String(sender.prefix(19)) + "…" : sender
            return "Active: \(truncated)"
        case .multiSelection(let count):
            return "\(count) selected"
        case .visibleList(let folder, let count):
            return count > 0 ? "\(folder) (\(count))" : folder
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .activeMessage(let sender, let subject, let isRead, let isStarred):
            let readState = isRead ? "read" : "unread"
            let star = isStarred ? ", starred" : ""
            return "Commands target the active message from \(sender) — \(subject) (\(readState)\(star))"
        case .multiSelection(let count):
            return "Commands target \(count) selected messages"
        case .visibleList(let folder, let count):
            return "Commands target all \(count) visible messages in \(folder)"
        }
    }

    var iconName: String {
        switch self {
        case .activeMessage: return "envelope.open.fill"
        case .multiSelection: return "checklist"
        case .visibleList: return "tray.fill"
        }
    }
}

/// Captures what a command did and what scope it targeted, for inline display near the reading surface.
struct CommandResultContext: Equatable {
    let summary: String
    let targetDescription: String
    let affectedCount: Int
    let succeeded: Bool

    var inlineLabel: String {
        if succeeded {
            return affectedCount > 0
                ? "\(summary) · \(targetDescription)"
                : "No messages affected · \(targetDescription)"
        }
        return "Command did not apply · \(targetDescription)"
    }
}

/// Bounded post-action clarity for the email command loop (inbox overlay + trace affordances).
struct EmailPostActionClarityHint: Equatable {
    /// Drives icon, border tone, and copy emphasis across inbox card + toast.
    enum Outcome: Equatable {
        case success
        /// No mailbox effect (0 messages touched, or all steps reported failure).
        case noChange
        /// Multiple steps; at least one succeeded and at least one failed.
        case partial
        /// Cognitive / policy / verifier blocked before apply.
        case blocked
    }

    var headline: String
    var detail: String
    var canOpenDecisionTrace: Bool
    var outcome: Outcome = .success
}

@Observable
@MainActor
final class EmailCommandBarViewModel {
    // MARK: - UI State
    var inputText: String = ""
    var isProcessing: Bool = false
    var response: EmailCommandResponse? = nil
    var toastMessage: String? = nil
    var showLogPanel: Bool = false
    var showDecisionRecordInspector: Bool = false
    var pendingUndoRecordID: UUID? = nil
    var lastRouteType: EmailExecutionRouteType = .manual
    var lastConfidence: Double = 1.0
    var cognitiveToggleVersion: Int = 0
    var activeAccountID: UUID?
    var activeAccountDisplayName: String = ""

    /// Activity-log row IDs from the last command execution (highlight in log panel).
    var lastPostActionLedgerRecordIDs: [UUID] = []
    /// Decision record id for the last cognitive email command (inspector scroll target).
    var lastTraceDecisionRecordID: UUID? = nil
    /// Inbox-level hint after a command completes; cleared on new submit or after a short delay.
    var postActionClarityHint: EmailPostActionClarityHint?
    private var postActionClarityClearTask: Task<Void, Never>?

    // MARK: - Context (set by parent view)
    var currentFolderName: String = "Inbox"
    var currentFolderCount: Int = 0
    var selectedEmailID: String? = nil
    var selectedEmailSender: String? = nil
    var selectedEmailSubject: String? = nil
    var visibleEmails: [EmailSummaryItem] = []

    /// When 2+, the context chip includes a selection count (commands prioritize selection).
    var multiSelectMessageCount: Int = 0
    /// Honest, concise note about which messages natural-language commands can see (list cap, selection, load more).
    var commandScopeFootnote: String = ""

    // MARK: - Command Scope Presentation (Slice 2)

    /// Truth-based primary scope label: "3 selected", "From: Alice — Re: Hello", or "Inbox (42 messages)".
    var commandScopeSummary: String = ""
    /// Concise secondary detail explaining precedence or what the command will act on.
    var commandScopeDetail: String = ""

    /// Resolved target mode — the single source of truth for what commands will act on.
    /// UI surfaces this directly so the user always knows the exact scope before typing.
    var currentTargetMode: CommandTargetMode {
        if multiSelectMessageCount > 1 {
            return .multiSelection(count: multiSelectMessageCount)
        } else if let sender = selectedEmailSender {
            return .activeMessage(
                sender: sender,
                subject: selectedEmailSubject ?? "",
                isRead: isActiveMessageRead,
                isStarred: isActiveMessageStarred
            )
        } else {
            return .visibleList(folderName: currentFolderName, messageCount: currentFolderCount)
        }
    }

    /// Single-line truth label: what exactly will commands act on right now.
    /// Designed to be shown inline in the command bar without opening any inspector.
    var scopeTruthLabel: String {
        currentTargetMode.shortLabel
    }

    /// Provider message IDs affected by the last `executeAll` run.
    /// Downstream UI uses these to preserve reading continuity when acted-on rows disappear.
    private(set) var lastAffectedProviderMessageIDs: [String] = []

    /// Reading-state context for the active message (set by parent when selection changes).
    var isActiveMessageRead: Bool = true
    var isActiveMessageStarred: Bool = false

    /// Ephemeral note shown after a command moves focus (e.g. "Focus advanced to next message").
    /// Auto-cleared after a short delay so it doesn't persist across unrelated actions.
    var postCommandContinuityNote: String?
    private var continuityNoteClearTask: Task<Void, Never>?

    /// Brief result context shown near the reading surface after command execution.
    /// Captures what happened and what the target mode was, so the user sees
    /// the outcome without looking away from their reading position.
    var lastCommandResultContext: CommandResultContext?
    private var resultContextClearTask: Task<Void, Never>?

    /// Max messages passed into command interpretation context (performance / prompt bounds).
    static let maxCommandContextEmails = 200

    // MARK: - Settings
    var confirmBeforeActing: Bool {
        get { UserDefaults.standard.bool(forKey: "email.confirmBeforeExecuting") }
        set { UserDefaults.standard.set(newValue, forKey: "email.confirmBeforeExecuting") }
    }
    
    /// Centralized cognitive settings (observable, single source of truth)
    private let cognitiveSettings = CognitiveSettings.shared
    
    /// Feature flag: Use cognitive layer for email command processing
    var useCognitiveLayer: Bool {
        _ = cognitiveToggleVersion
        return cognitiveSettings.useCognitiveLayerForEmail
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
    private var settingsWatchTask: Task<Void, Never>?
    private var pendingDecisionRecord: DecisionRecord?
    private var pendingRouteType: EmailExecutionRouteType?
    private var pendingActorType: EmailExecutionActorType?
    
    // Cognitive layer (optional, created on demand, can be recreated at runtime)
    private var cognitiveEngine: CognitiveEngine?
    
    // Dependencies needed for cognitive engine creation (stored for runtime switching)
    private let modelRouter: ModelRouter?
    private let fallbackExecutor: FallbackChainExecutor?
    private let policyEngine: PolicyEngine?
    private let ollamaService: OllamaService?
    private let folderService: EmailFolderService?
    
    // Shared DecisionPersistence instance (injected, not created locally)
    private let decisionPersistence: DecisionPersistence?
    
    /// Recreate cognitive engine if settings changed (supports runtime switching)
    private func ensureCognitiveEngine() {
        guard let ollama = ollamaService, executor != nil, interpreter != nil else { return }
        
        if cognitiveSettings.useCognitiveLayerForEmail && cognitiveEngine == nil {
            guard let sharedPersistence = decisionPersistence else {
                logger.error("EmailCommandBarViewModel: Cannot create cognitive engine - DecisionPersistence not injected")
                return
            }
            
            let modelOrchestrator = ModelOrchestrator(
                ollamaService: ollama,
                modelRouter: modelRouter,
                fallbackExecutor: fallbackExecutor
            )
            let safetyGateway = SafetyGateway(policyEngine: policyEngine)
            let skillEngine = SkillEngine(skillRouter: skillRouter)
            let verifierLayer = VerifierLayer(modelOrchestrator: modelOrchestrator)
            self.cognitiveEngine = CognitiveEngine(
                modelOrchestrator: modelOrchestrator,
                safetyGateway: safetyGateway,
                skillEngine: skillEngine,
                verifierLayer: verifierLayer,
                decisionPersistence: sharedPersistence
            )
        } else if !cognitiveSettings.useCognitiveLayerForEmail {
            // Clear cognitive engine when disabled
            cognitiveEngine = nil
        }
    }

    struct IntentPreviewLine: Equatable {
        let text: String
        let isDestructive: Bool
    }

    init(ledger: EmailActionLedger, modelContext: ModelContext, provider: (any EmailProviderProtocol)?, accessToken: String, accountID: UUID, folderService: EmailFolderService?, ollamaService: OllamaService?, interpreterModelID: String, modelRouter: ModelRouter? = nil, fallbackExecutor: FallbackChainExecutor? = nil, policyEngine: PolicyEngine? = nil, decisionPersistence: DecisionPersistence? = nil) {
        self.ledger = ledger
        self.modelContext = modelContext
        self.interpreterModelID = interpreterModelID
        self.skillRouter = EmailSkillRouter()
        self.activeAccountID = accountID
        
        // Store dependencies for runtime cognitive engine creation
        self.modelRouter = modelRouter
        self.fallbackExecutor = fallbackExecutor
        self.policyEngine = policyEngine
        self.ollamaService = ollamaService
        self.folderService = folderService
        self.decisionPersistence = decisionPersistence
        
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
            
            // Initialize cognitive engine if feature flag is enabled
            ensureCognitiveEngine()
        } else {
            self.executor = nil
            self.interpreter = nil
        }

        settingsWatchTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .emailCognitiveLayerSettingDidChange) {
                guard let self else { return }
                self.ensureCognitiveEngine()
                self.cognitiveToggleVersion += 1
            }
        }
    }

    // MARK: - Submit

    func submit() {
        guard !inputText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        clearPostActionClarityHint()
        clearPostCommandContinuityNote()
        clearCommandResultContext()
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
        _ = executor
        pendingDecisionRecord = nil
        pendingRouteType = nil
        pendingActorType = nil
        
        // Store original command for confirm flow
        lastExecutedCommand = command
        
        // Ensure cognitive engine is created if setting is enabled (supports runtime switching)
        ensureCognitiveEngine()
        
        // COGNITIVE LAYER PATH (if enabled)
        if cognitiveSettings.useCognitiveLayerForEmail, let cognitive = cognitiveEngine {
            await processViaCognitiveLayer(command: command, cognitiveEngine: cognitive)
            return
        }
        
        // LEGACY PATH (existing behavior)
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
                ledgerRecordIDs: entries.map { $0.id },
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
    
    // MARK: - Cognitive Layer Path
    
    private func processViaCognitiveLayer(command: String, cognitiveEngine: CognitiveEngine) async {
        guard executor != nil else { return }
        _ = cognitiveEngine  // Acknowledge parameter usage
        
        // Build cognitive context
        let cognitiveContext = ContextBuilder.buildFromEmail(
            folderName: currentFolderName,
            folderEmailCount: currentFolderCount,
            selectedEmailID: selectedEmailID,
            selectedEmailSender: selectedEmailSender,
            selectedEmailSubject: selectedEmailSubject,
            visibleEmails: visibleEmails,
            recentLedgerEntries: ledger.recentEntries(limit: 5),
            accountID: activeAccountID,
            accountDisplayName: activeAccountDisplayName
        )
        
        // Process through cognitive engine
        let (plan, decisionRecord) = await cognitiveEngine.processEmailCommand(
            command: command,
            context: cognitiveContext,
            preferredModelID: interpreterModelID
        )
        
        // Update UI state from decision record
        lastRouteType = decisionRecord.chosenProvider == "skill" ? .skill : .model
        lastConfidence = decisionRecord.confidence
        
        // Handle clarify
        if plan.intents.count == 1, case .clarify(let q, let opts) = plan.intents[0] {
            response = EmailCommandResponse(intents: plan.intents, summary: q, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: q)
            if opts.isEmpty {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    guard let self else { return }
                    if case .clarify(_, let currentOpts)? = self.response?.intents.first, currentOpts.isEmpty {
                        self.response = nil
                    }
                }
            }
            return
        }
        
        // Handle history query
        if plan.intents.count == 1, case .historyQuery(let filter) = plan.intents[0] {
            let entries = ledger.query(containing: filter)
            let answer = entries.isEmpty
                ? "I don't have any record of actions related to that."
                : "On \(formatDate(entries[0].timestamp)) I \(entries[0].summary). Triggered by: \"\(entries[0].triggerDescription)\"."
            response = EmailCommandResponse(
                intents: plan.intents,
                summary: answer,
                ledgerAnswer: answer,
                ledgerRecordIDs: entries.map { $0.id },
                followUpQuestion: nil
            )
            return
        }
        
        // Check safety outcome
        if decisionRecord.safetyOutcome == .denied {
            let reason = decisionRecord.policyReason ?? "Action denied by safety gateway"
            presentCognitiveBlockedClarity(decisionRecord: decisionRecord, headline: reason, detailSuffix: "Safety check blocked execution.")
            response = EmailCommandResponse(
                intents: [.clarify(question: reason, options: [])],
                summary: reason,
                ledgerAnswer: nil,
                ledgerRecordIDs: [],
                followUpQuestion: nil
            )
            return
        }

        // Block execution when verifier explicitly failed.
        if decisionRecord.verifierOutcome == .failed {
            let reason = decisionRecord.errorDetail ?? "Verifier blocked this action."
            presentCognitiveBlockedClarity(decisionRecord: decisionRecord, headline: reason, detailSuffix: "Verifier did not approve this action.")
            response = EmailCommandResponse(
                intents: [.clarify(question: reason, options: [])],
                summary: reason,
                ledgerAnswer: nil,
                ledgerRecordIDs: [],
                followUpQuestion: nil
            )
            return
        }
        
        let summaryParts = plan.intents.compactMap { intentSummary($0) }
        let summary = summaryParts.joined(separator: " · ")

        let routeType: EmailExecutionRouteType = decisionRecord.chosenProvider == "skill" ? .skill : .model
        let actorType: EmailExecutionActorType = decisionRecord.chosenProvider == "skill" ? .aiSkill : .aiModel
        
        if confirmBeforeActing || decisionRecord.safetyOutcome == .asked {
            pendingDecisionRecord = decisionRecord
            pendingRouteType = routeType
            pendingActorType = actorType
            response = EmailCommandResponse(intents: plan.intents, summary: summary, ledgerAnswer: nil, ledgerRecordIDs: [], followUpQuestion: nil)
        } else {
            await executeAll(
                intents: plan.intents,
                command: command,
                summary: summary,
                routingMethod: "cognitive (\(decisionRecord.chosenProvider):\(decisionRecord.chosenModel))",
                explicitRouteType: routeType,
                explicitActorType: actorType,
                decisionRecord: decisionRecord
            )
        }
    }

    func confirmAndExecute() {
        guard let pending = response else { return }
        // Preserve original command from when user submitted (not summary text)
        // Store original command in response if available, otherwise use summary as fallback
        let originalCommand = lastExecutedCommand ?? pending.summary
        let intents = pending.intents
        let pendingRecord = pendingDecisionRecord
        let pendingRoute = pendingRouteType
        let pendingActor = pendingActorType
        pendingDecisionRecord = nil
        pendingRouteType = nil
        pendingActorType = nil
        Task {
            await executeAll(
                intents: intents,
                command: originalCommand,
                summary: pending.summary,
                explicitRouteType: pendingRoute,
                explicitActorType: pendingActor,
                decisionRecord: pendingRecord
            )
        }
    }

    private func executeAll(intents: [EmailCommandIntent], command: String, summary: String, routingMethod: String = "", skillPattern: String = "", llmRawOutput: String = "", explicitRouteType: EmailExecutionRouteType? = nil, explicitActorType: EmailExecutionActorType? = nil, decisionRecord: DecisionRecord? = nil) async {
        guard let executor else { return }
        lastPostActionLedgerRecordIDs = []
        lastTraceDecisionRecordID = nil
        lastAffectedProviderMessageIDs = []
        var ledgerIDsThisRun: [UUID] = []
        var anySuccess = false
        var affectedResourceIDs: [String] = []
        var cognitiveTraceId: UUID? = nil
        var ledgerResults: [EmailActionResult] = []

        for intent in intents {
            var result = await executor.execute(intent, folderContext: currentFolderName)
            result.accountID = activeAccountID
            
            // Use explicit route/actor if provided (from cognitive path), otherwise infer from routingMethod string
            if let explicitRoute = explicitRouteType, let explicitActor = explicitActorType {
                result.routeType = explicitRoute
                result.actorType = explicitActor
            } else {
                // Legacy string-based inference (for non-cognitive paths)
                let inferredActor: EmailExecutionActorType = routingMethod.contains("skill") ? .aiSkill : (routingMethod.contains("llm") ? .aiModel : .user)
                let inferredRoute: EmailExecutionRouteType = routingMethod.contains("skill") ? .skill : (routingMethod.contains("llm") ? .model : .manual)
                result.actorType = inferredActor
                result.routeType = inferredRoute
            }
            
            result.confidence = lastConfidence
            result.sourceTag = routingMethod
            let rowID = ledger.record(
                result,
                triggerDescription: command,
                modelID: interpreterModelID,
                folderContext: currentFolderName,
                routingMethod: routingMethod,
                skillPatternMatched: skillPattern,
                llmRawOutput: llmRawOutput
            )
            ledgerIDsThisRun.append(rowID)
            ledgerResults.append(result)
            if !result.affectedEmailIDs.isEmpty {
                anySuccess = true
                affectedResourceIDs.append(contentsOf: result.affectedEmailIDs)
            }
        }

        let multiStep = intents.count > 1
        let partialMixedSteps = multiStep && ledgerResults.contains(where: \.succeeded) && ledgerResults.contains(where: { !$0.succeeded })
        
        lastPostActionLedgerRecordIDs = ledgerIDsThisRun
        lastAffectedProviderMessageIDs = affectedResourceIDs

        // Update decision record with actual execution outcome and affected resources
        if var record = decisionRecord, let persistence = decisionPersistence {
            let finalOutcome: DecisionRecord.ExecutionOutcome = anySuccess ? .succeeded : .failed
            record = record.with(
                executionOutcome: finalOutcome,
                affectedResourceIDs: affectedResourceIDs
            )
            
            // Re-evaluate persistence with actual execution outcome
            let shouldPersist = persistence.shouldPersist(record)
            record = record.with(shouldPersist: shouldPersist)
            
            // Persist finalized record (with actual execution results)
            await persistence.persist(record)
            cognitiveTraceId = record.id
            lastTraceDecisionRecordID = record.id
            
            logger.info("Cognitive decision record finalized: \(record.id) - outcome: \(finalOutcome.rawValue), affected: \(affectedResourceIDs.count), persisted: \(shouldPersist)")
        }

        if partialMixedSteps {
            toastMessage = "Partly done — some steps didn’t apply. Check the activity log."
        } else if anySuccess {
            toastMessage = summary.isEmpty ? "Done." : summary
        } else {
            toastMessage = "Nothing changed — no messages were affected."
            logger.warning("executeAll: all intents produced 0 affected emails for command '\(command)'")
        }
        applyPostActionClarityAfterExecute(
            summary: summary,
            anySuccess: anySuccess,
            cognitiveTraceId: cognitiveTraceId,
            partialMixedSteps: partialMixedSteps
        )
        applyCommandResultContext(
            summary: summary,
            anySuccess: anySuccess,
            affectedCount: affectedResourceIDs.count
        )
        schedulePostActionClarityClear()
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
                // Use cognitive layer skill engine if available, otherwise legacy router
                if self.cognitiveSettings.useCognitiveLayerForEmail, self.cognitiveEngine != nil {
                    // SkillEngine learning is handled internally
                } else {
                    self.skillRouter.learn(command: cmd, intents: learnIntents)
                }
            }
        }
        
        // Decision record update and persistence handled above in executeAll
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
        clearPostActionClarityHint()
        clearCommandResultContext()
        lastTraceDecisionRecordID = nil
        lastPostActionLedgerRecordIDs = []
        toastMessage = "Undone."
        logger.info("Undo executed for record \(id)")
    }

    func dismissToast() { toastMessage = nil }

    func clearPostActionClarityHint() {
        postActionClarityClearTask?.cancel()
        postActionClarityClearTask = nil
        postActionClarityHint = nil
    }

    private func schedulePostActionClarityClear() {
        postActionClarityClearTask?.cancel()
        postActionClarityClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(14))
            guard let self, !Task.isCancelled else { return }
            self.postActionClarityHint = nil
        }
    }

    /// Describes what the command actually acted on for post-action clarity.
    private var postActionScopeClause: String {
        if multiSelectMessageCount > 1 {
            return "Acted on \(multiSelectMessageCount) selected messages"
        } else if let sender = selectedEmailSender {
            let truncSender = Self.safeTruncate(sender, limit: 24)
            return "Acted on active message from \(truncSender)"
        } else {
            return "Acted on \(currentFolderName) list"
        }
    }

    /// After a command run: headline + how to open log / decision trace.
    private func applyPostActionClarityAfterExecute(summary: String, anySuccess: Bool, cognitiveTraceId: UUID?, partialMixedSteps: Bool) {
        let routeWord = lastRouteType.rawValue.capitalized
        let conf = Self.confidenceBandLabel(for: lastConfidence)
        let scopeClause = postActionScopeClause
        let outcome: EmailPostActionClarityHint.Outcome
        let headline: String
        let detail: String

        if partialMixedSteps {
            outcome = .partial
            headline = summary.isEmpty ? "Partly completed" : summary
            detail = "\(scopeClause). Some steps applied and some did not. Activity log shows each row."
        } else if anySuccess {
            outcome = .success
            headline = summary.isEmpty ? "Command finished" : summary
            if cognitiveTraceId != nil {
                detail = "\(scopeClause) via cognitive routing (\(routeWord), \(conf) confidence). Activity log: mailbox changes."
            } else if lastRouteType == .skill {
                detail = "\(scopeClause). Skill shortcut matched your command."
            } else {
                detail = "\(scopeClause). Route: \(routeWord) · \(conf) confidence."
            }
        } else {
            outcome = .noChange
            headline = "Nothing changed"
            detail = "\(scopeClause), but no messages were affected. Check the folder scope and try again."
        }

        let canTrace = cognitiveTraceId != nil && cognitiveSettings.useCognitiveLayerForEmail
        postActionClarityHint = EmailPostActionClarityHint(
            headline: headline,
            detail: detail,
            canOpenDecisionTrace: canTrace,
            outcome: outcome
        )
    }

    private func presentCognitiveBlockedClarity(decisionRecord: DecisionRecord, headline: String, detailSuffix: String) {
        lastTraceDecisionRecordID = decisionRecord.id
        postActionClarityHint = EmailPostActionClarityHint(
            headline: headline,
            detail: "\(detailSuffix) Nothing was applied to the mailbox. Decision trace has the full record.",
            canOpenDecisionTrace: true,
            outcome: .blocked
        )
        let shortToast = headline.count > 72 ? String(headline.prefix(69)) + "…" : headline
        toastMessage = "Not applied — \(shortToast)"
        schedulePostActionClarityClear()
    }

    func clearActivityLog() {
        ledger.clearAll()
        toastMessage = "Activity log cleared."
    }

    // MARK: - Context

    /// Updates `visibleEmails`, selection chip count, and footnote from inbox list + selection (call when list or selection changes).
    func applyListSelectionContext(messages: [EmailMessage], selectedIDs: Set<UUID>, listMayHaveMore: Bool) {
        let cap = Self.maxCommandContextEmails
        if selectedIDs.count > 1 {
            multiSelectMessageCount = selectedIDs.count
            let selected = messages.filter { selectedIDs.contains($0.id) }
            let capped = Array(selected.prefix(cap))
            visibleEmails = capped.map { EmailSummaryItem(id: $0.providerMessageID, sender: $0.fromName, subject: $0.subject) }
            if selected.count > cap {
                commandScopeFootnote = "Commands include \(cap) of \(selected.count) selected messages (context cap)."
            } else {
                commandScopeFootnote = "Commands apply to all \(selected.count) selected messages."
            }
        } else {
            multiSelectMessageCount = 0
            let capped = Array(messages.prefix(cap))
            visibleEmails = capped.map { EmailSummaryItem(id: $0.providerMessageID, sender: $0.fromName, subject: $0.subject) }
            var parts: [String] = []
            if messages.count > cap {
                parts.append("Commands use the first \(cap) of \(messages.count) messages in this list, not the whole loaded set.")
            }
            if listMayHaveMore {
                parts.append("More messages may exist locally — use Load more in the list.")
            }
            commandScopeFootnote = parts.joined(separator: " ")
        }
        recomputeScopePresentation()
    }

    /// Recomputes `commandScopeSummary` and `commandScopeDetail` from current context.
    /// Precedence: multi-select selection > active message > list context.
    func recomputeScopePresentation() {
        if multiSelectMessageCount > 1 {
            commandScopeSummary = "\(multiSelectMessageCount) selected"
            if let sender = selectedEmailSender {
                commandScopeDetail = "Selection overrides active message (\(Self.safeTruncate(sender, limit: 28)))"
            } else {
                commandScopeDetail = "Commands apply to your selection, not the full list."
            }
        } else if let sender = selectedEmailSender {
            let truncSender = Self.safeTruncate(sender, limit: 30)
            let truncSubject = Self.safeTruncate(selectedEmailSubject ?? "", limit: 36)
            if truncSubject.isEmpty {
                commandScopeSummary = "From: \(truncSender)"
            } else {
                commandScopeSummary = "From: \(truncSender) — \(truncSubject)"
            }
            let readState = isActiveMessageRead ? "read" : "unread"
            let starNote = isActiveMessageStarred ? ", starred" : ""
            commandScopeDetail = "Commands act on the active message (\(readState)\(starNote)) unless you select multiple."
        } else {
            let folderLabel = currentFolderName
            if currentFolderCount > 0 {
                commandScopeSummary = "\(folderLabel) (\(currentFolderCount) messages)"
            } else {
                commandScopeSummary = folderLabel
            }
            commandScopeDetail = "Commands apply to all visible messages in \(folderLabel)."
        }
    }

    /// Placeholder text that reflects current command scope so the user knows what a command will target.
    var dynamicPlaceholder: String {
        if multiSelectMessageCount > 1 {
            return "Act on \(multiSelectMessageCount) selected messages, or type a command\u{2026}"
        } else if let sender = selectedEmailSender {
            let truncSender = Self.safeTruncate(sender, limit: 20)
            return "Act on \(truncSender)\u{2019}s message, or type a command\u{2026}"
        }
        return "Triage, search, or ask anything about your email\u{2026}"
    }

    /// Called by inbox after post-command focus preservation to surface where reading landed.
    func applyPostCommandContinuityNote(advancedToSender: String?, removedCount: Int) {
        guard removedCount > 0 else {
            postCommandContinuityNote = nil
            return
        }
        if let sender = advancedToSender {
            let truncSender = Self.safeTruncate(sender, limit: 24)
            postCommandContinuityNote = "Focus advanced to \(truncSender) after \(removedCount) message\(removedCount == 1 ? "" : "s") removed."
        } else {
            postCommandContinuityNote = "All acted-on messages removed. Selection cleared."
        }
        scheduleContinuityNoteClear()
    }

    func clearPostCommandContinuityNote() {
        continuityNoteClearTask?.cancel()
        continuityNoteClearTask = nil
        postCommandContinuityNote = nil
    }

    /// Populates result context for the reading surface after command execution.
    private func applyCommandResultContext(summary: String, anySuccess: Bool, affectedCount: Int) {
        lastCommandResultContext = CommandResultContext(
            summary: summary.isEmpty ? "Command finished" : summary,
            targetDescription: currentTargetMode.shortLabel,
            affectedCount: affectedCount,
            succeeded: anySuccess
        )
        scheduleResultContextClear()
    }

    func clearCommandResultContext() {
        resultContextClearTask?.cancel()
        resultContextClearTask = nil
        lastCommandResultContext = nil
    }

    private func scheduleResultContextClear() {
        resultContextClearTask?.cancel()
        resultContextClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, !Task.isCancelled else { return }
            self.lastCommandResultContext = nil
        }
    }

    private func scheduleContinuityNoteClear() {
        continuityNoteClearTask?.cancel()
        continuityNoteClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, !Task.isCancelled else { return }
            self.postCommandContinuityNote = nil
        }
    }

    private static func safeTruncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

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

    var confidenceBandLabel: String {
        Self.confidenceBandLabel(for: lastConfidence)
    }

    static func confidenceBandLabel(for confidence: Double) -> String {
        EmailAttributionMapper.confidenceBand(for: confidence)
    }

    static func previewLines(for intents: [EmailCommandIntent]) -> [IntentPreviewLine] {
        intents.compactMap { intent in
            switch intent {
            case .bulkAction(_, let action, _):
                switch action {
                case .moveToFolder(let name):
                    return IntentPreviewLine(text: "Move to \(name)", isDestructive: false)
                case .archive:
                    return IntentPreviewLine(text: "Archive", isDestructive: false)
                case .markRead:
                    return IntentPreviewLine(text: "Mark as read", isDestructive: false)
                case .delete:
                    return IntentPreviewLine(text: "Delete", isDestructive: true)
                case .permanentDelete:
                    return IntentPreviewLine(text: "Permanent delete", isDestructive: true)
                }
            case .unsubscribe:
                return IntentPreviewLine(text: "Unsubscribe", isDestructive: false)
            case .createRule(let spec):
                return IntentPreviewLine(text: "Create rule: \(spec.humanDescription)", isDestructive: false)
            case .createTask(_, let title):
                return IntentPreviewLine(text: "Create task: \(title)", isDestructive: false)
            case .keepEmail(_, let preference):
                switch preference {
                case .alwaysInbox:
                    return IntentPreviewLine(text: "Keep sender in inbox", isDestructive: false)
                case .summarizeIfRelevant:
                    return IntentPreviewLine(text: "Keep and summarize", isDestructive: false)
                case .moveToFolder(let name):
                    return IntentPreviewLine(text: "Prefer folder: \(name)", isDestructive: false)
                }
            case .search(let query):
                return IntentPreviewLine(text: "Search: \(query)", isDestructive: false)
            case .historyQuery(let filter):
                return IntentPreviewLine(text: "History lookup: \(filter)", isDestructive: false)
            case .clarify:
                return nil
            }
        }
    }

    static func affectedIDs(for intents: [EmailCommandIntent]) -> [String] {
        var ids: [String] = []
        for intent in intents {
            switch intent {
            case .bulkAction(let emailIDs, _, _):
                ids.append(contentsOf: emailIDs)
            case .unsubscribe(let emailIDs):
                ids.append(contentsOf: emailIDs)
            case .createTask(let emailID, _):
                ids.append(emailID)
            case .keepEmail(let emailID, _):
                ids.append(emailID)
            case .createRule, .search, .historyQuery, .clarify:
                continue
            }
        }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
