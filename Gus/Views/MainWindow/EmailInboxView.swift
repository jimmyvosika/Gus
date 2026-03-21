import SwiftUI
import SwiftData

struct EmailInboxView: View {
    @Bindable var viewModel: EmailInboxViewModel
    let modelContext: ModelContext
    let ollamaService: OllamaService
    let modelRouter: ModelRouter?
    let fallbackExecutor: FallbackChainExecutor?
    let policyEngine: PolicyEngine?
    /// Optional: when set, persisted DecisionRecords feed bounded quality learning.
    let modelLearningService: ModelLearningService?
    @State private var showingFilterRules = false
    @State private var commandBarViewModel: EmailCommandBarViewModel? = nil
    @State private var junkErrorMessage: String? = nil
    @State private var junkErrorTask: Task<Void, Never>? = nil
    @State private var showCompose = false
    @State private var showAutomationQueue = false
    @State private var automationQueueViewModel: AutomationApprovalQueueViewModel? = nil
    @State private var composeReplyMessage: EmailMessage? = nil
    @State private var composeMode: ComposeMode = .new
    @Environment(\.modelContext) private var envModelContext
    
    // Shared DecisionPersistence instance (owned by this view, injected into consumers)
    @State private var sharedDecisionPersistence: DecisionPersistence? = nil
    @State private var localModelRouter: ModelRouter? = nil
    @State private var localPolicyEngine: PolicyEngine? = nil

    enum ComposeMode { case new, reply, replyAll, forward }
    
    init(
        viewModel: EmailInboxViewModel,
        modelContext: ModelContext,
        ollamaService: OllamaService,
        modelRouter: ModelRouter? = nil,
        fallbackExecutor: FallbackChainExecutor? = nil,
        policyEngine: PolicyEngine? = nil,
        modelLearningService: ModelLearningService? = nil
    ) {
        self.viewModel = viewModel
        self.modelContext = modelContext
        self.ollamaService = ollamaService
        self.modelRouter = modelRouter
        self.fallbackExecutor = fallbackExecutor
        self.policyEngine = policyEngine
        self.modelLearningService = modelLearningService
    }

    var body: some View {
        NavigationSplitView {
            EmailSidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 280)
        } content: {
            messageListPane
                .navigationSplitViewColumnWidth(min: 280, ideal: 350, max: 500)
        } detail: {
            detailPane
        }
        .sheet(isPresented: $showingFilterRules) {
            EmailFilterRuleEditor(modelContext: modelContext)
                .frame(width: 500, height: 500)
        }
        .sheet(isPresented: $showCompose) {
            composeSheet
        }
        .sheet(isPresented: $showAutomationQueue) {
            if let automationQueueViewModel {
                AutomationApprovalQueueView(viewModel: automationQueueViewModel)
            }
        }
        .sheet(isPresented: Binding(
            get: { commandBarViewModel?.showDecisionRecordInspector ?? false },
            set: { commandBarViewModel?.showDecisionRecordInspector = $0 }
        )) {
            if let sharedPersistence = sharedDecisionPersistence {
                DecisionRecordInspectorView(
                    viewModel: DecisionRecordInspectorViewModel(
                        decisionPersistence: sharedPersistence,
                        modelContext: modelContext,
                        focusRecordID: commandBarViewModel?.lastTraceDecisionRecordID
                    )
                )
                .id(commandBarViewModel?.lastTraceDecisionRecordID?.uuidString ?? "decision-inspector-default")
            }
        }
        .onAppear {
            // Create shared DecisionPersistence instance on first appear
            if sharedDecisionPersistence == nil {
                let p = DecisionPersistence(modelContext: modelContext)
                p.modelLearningService = modelLearningService
                sharedDecisionPersistence = p
            }
            if localModelRouter == nil {
                localModelRouter = ModelRouter(ollamaService: ollamaService)
            }
            if localPolicyEngine == nil {
                localPolicyEngine = PolicyEngine(modelContext: modelContext)
            }
            
            viewModel.refresh()
            configureCommandBar()
            if automationQueueViewModel == nil {
                let queueVM = AutomationApprovalQueueViewModel(modelContext: modelContext, syncService: viewModel.syncService)
                queueVM.selectedAccountID = viewModel.selectedAccountID
                queueVM.refresh()
                automationQueueViewModel = queueVM
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .emailSyncDidComplete)) { _ in
            viewModel.refresh()
            configureCommandBar()
            automationQueueViewModel?.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .automationRunsDidChange)) { _ in
            Task { @MainActor in
                automationQueueViewModel?.refresh()
                viewModel.refreshAutomationFeedbackIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .emailCommandDidExecute)) { _ in
            Task { @MainActor in
                viewModel.refresh()
                Task { await viewModel.syncService.syncAllAccounts() }
            }
        }
        .onChange(of: viewModel.messages) { _, newMessages in
            commandBarViewModel?.visibleEmails = newMessages.prefix(50).map {
                EmailSummaryItem(id: $0.providerMessageID, sender: $0.fromName, subject: $0.subject)
            }
            commandBarViewModel?.currentFolderCount = newMessages.count
        }
        .onChange(of: viewModel.selectedFilter) { _, filter in
            commandBarViewModel?.currentFolderName = viewModel.selectedFolder?.displayName ?? filter.rawValue
        }
        .onChange(of: viewModel.selectedFolder?.folderID) { _, _ in
            commandBarViewModel?.currentFolderName = viewModel.selectedFolder?.displayName ?? viewModel.selectedFilter.rawValue
        }
        .onChange(of: viewModel.selectedMessageIDs) { _, ids in
            let msg = viewModel.selectedMessage
            commandBarViewModel?.selectedEmailID = msg?.providerMessageID
            commandBarViewModel?.selectedEmailSender = msg?.fromName
            commandBarViewModel?.selectedEmailSubject = msg?.subject
            if let msg {
                configureCommandBar(preferredAccountID: msg.accountID)
            }
        }
        .onChange(of: viewModel.selectedAccountID) { _, _ in
            configureCommandBar()
            automationQueueViewModel?.selectedAccountID = viewModel.selectedAccountID
            automationQueueViewModel?.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .junkFolderNotFound)) { _ in
            junkErrorTask?.cancel()
            junkErrorMessage = "Couldn't move to Junk — folder not found. Try syncing your account."
            junkErrorTask = Task {
                try? await Task.sleep(for: .seconds(5))
                junkErrorMessage = nil
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let hint = commandBarViewModel?.postActionClarityHint {
                    postActionClarityCard(hint)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let info = viewModel.lastActionBanner {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                        Text(info)
                            .font(.system(size: 12))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let banner = viewModel.lastMutationBanner {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(banner)
                            .font(.system(size: 12))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let msg = junkErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                        Text(msg).font(.system(size: 12))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, 80) // above floating command bar
        }
        .background(keyboardShortcutsLayer)
        .animation(.easeInOut(duration: 0.2), value: junkErrorMessage)
        .animation(.easeInOut(duration: 0.2), value: commandBarViewModel?.postActionClarityHint)
        .animation(.easeInOut(duration: 0.2), value: viewModel.lastActionBanner)
        .animation(.easeInOut(duration: 0.2), value: viewModel.lastMutationBanner)
    }

    @ViewBuilder
    private func postActionClarityCard(_ hint: EmailPostActionClarityHint) -> some View {
        let accent = postActionOutcomeAccent(hint.outcome)
        let icon = postActionOutcomeIcon(hint.outcome)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon.name)
                    .foregroundStyle(icon.color)
                    .font(.system(size: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last command")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(hint.headline)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(hint.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Button("Activity log") {
                    commandBarViewModel?.showLogPanel = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                if hint.canOpenDecisionTrace {
                    Button("Decision trace") {
                        commandBarViewModel?.showDecisionRecordInspector = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                Button("Dismiss") {
                    commandBarViewModel?.clearPostActionClarityHint()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(accent.opacity(0.35), lineWidth: 1)
        )
    }

    private func postActionOutcomeAccent(_ outcome: EmailPostActionClarityHint.Outcome) -> Color {
        switch outcome {
        case .success: Color.accentColor
        case .noChange: Color.secondary
        case .partial: Color.orange
        case .blocked: Color.orange
        }
    }

    private func postActionOutcomeIcon(_ outcome: EmailPostActionClarityHint.Outcome) -> (name: String, color: Color) {
        switch outcome {
        case .success: ("checkmark.circle.fill", Color.accentColor)
        case .noChange: ("minus.circle.fill", Color.secondary)
        case .partial: ("exclamationmark.triangle.fill", Color.orange)
        case .blocked: ("hand.raised.fill", Color.orange)
        }
    }

    @MainActor
    private func configureCommandBar(preferredAccountID: UUID? = nil) {
        let accountID = preferredAccountID ?? viewModel.selectedAccountID ?? viewModel.accounts.first?.id
        guard let accountID,
              let account = viewModel.accounts.first(where: { $0.id == accountID }) else {
            commandBarViewModel = nil
            return
        }

        let provider: any EmailProviderProtocol = switch account.provider {
        case .gmail: GmailProvider()
        case .outlook: OutlookProvider()
        }
        let accessToken = account.accessTokenData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let bestModel: String = UserDefaults.standard.string(forKey: "calibration.bestExecutionModel")
            ?? ollamaService.installedModels.first?.name
            ?? "llama3.2:latest"

        commandBarViewModel = EmailCommandBarViewModel(
            ledger: EmailActionLedger(modelContext: modelContext),
            modelContext: modelContext,
            provider: provider,
            accessToken: accessToken,
            accountID: account.id,
            folderService: viewModel.syncService.folderService,
            ollamaService: ollamaService,
            interpreterModelID: bestModel,
            modelRouter: modelRouter ?? localModelRouter,
            fallbackExecutor: fallbackExecutor ?? localModelRouter?.fallbackExecutor,
            policyEngine: policyEngine ?? localPolicyEngine,
            decisionPersistence: sharedDecisionPersistence
        )
        commandBarViewModel?.activeAccountID = account.id
        commandBarViewModel?.activeAccountDisplayName = account.emailAddress
        commandBarViewModel?.currentFolderName = viewModel.selectedFolder?.displayName ?? viewModel.selectedFilter.rawValue
        commandBarViewModel?.currentFolderCount = viewModel.messages.count
        if let selected = viewModel.selectedMessage {
            commandBarViewModel?.selectedEmailID = selected.providerMessageID
            commandBarViewModel?.selectedEmailSender = selected.fromName
            commandBarViewModel?.selectedEmailSubject = selected.subject
        }
    }

    private var keyboardShortcutsLayer: some View {
        VStack {
            Button(action: { if let message = viewModel.selectedMessage { viewModel.archive(message) } }) { EmptyView() }
                .keyboardShortcut("e", modifiers: [.command])
                .opacity(0.001)
            Button(action: { if let message = viewModel.selectedMessage { viewModel.delete(message) } }) { EmptyView() }
                .keyboardShortcut("#", modifiers: [.command])
                .opacity(0.001)
            Button(action: {
                if let message = viewModel.selectedMessage, !message.isRead {
                    viewModel.markAsRead(message)
                }
            }) { EmptyView() }
                .keyboardShortcut("u", modifiers: [.command])
                .opacity(0.001)
            Button(action: { if viewModel.selectedMessage != nil { startReplyMode(replyAll: false, forward: false) } }) { EmptyView() }
                .keyboardShortcut("r", modifiers: [.command])
                .opacity(0.001)
            Button(action: { if viewModel.selectedMessage != nil { startReplyMode(replyAll: false, forward: true) } }) { EmptyView() }
                .keyboardShortcut("f", modifiers: [.command])
                .opacity(0.001)
            Button(action: { commandBarViewModel?.showLogPanel = true }) { EmptyView() }
                .keyboardShortcut("k", modifiers: [.command])
                .opacity(0.001)
        }
    }

    // MARK: - Message List Pane (extracted for type-checker performance)

    private var messageListPane: some View {
        VStack(spacing: 0) {
            messageListToolbar
            syncErrorBanner
            listTruncationBanner
            Divider()
            messageListContent
        }
    }

    private var messageListToolbar: some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search emails...", text: Binding(
                get: { viewModel.searchQuery },
                set: { newValue in
                    viewModel.searchQuery = newValue
                    viewModel.refresh()
                }
            ))
            .textFieldStyle(.plain)

            Spacer()

            if viewModel.syncService.isSyncing {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.small)
                    Text(viewModel.syncService.syncProgress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if let lastSync = viewModel.syncService.lastSyncAt {
                Text(lastSync, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .help("Last synced \(lastSync.formatted())")
            }

            if let account = viewModel.accounts.first(where: { $0.id == viewModel.selectedAccountID }),
               account.provider == .gmail {
                Label("Limited actions", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help("Some server actions are not yet supported for Gmail.")
            }

            Button {
                Task { await viewModel.syncService.syncAllAccounts() }
            } label: {
                Image(systemName: viewModel.syncService.isSyncing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
            }
            .disabled(viewModel.syncService.isSyncing)
            .help("Sync now")

            Button {
                composeMode = .new
                composeReplyMessage = nil
                showCompose = true
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .help("New Email")

            Button { showingFilterRules.toggle() } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
            }
            .help("Filter rules")

            Button {
                showAutomationQueue = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.badge.clock")
                    if let pendingCount = automationQueueViewModel?.pendingApprovalCount, pendingCount > 0 {
                        Text("\(pendingCount)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.2))
                            .clipShape(Capsule())
                    }
                }
            }
            .help("Automation queue")

            if let gusCat = viewModel.selectedFilter.gusCategory,
               EmailInboxViewModel.batchEligibleCategories.contains(gusCat) {
                let unconfirmedCount = viewModel.messages.filter { !$0.userConfirmedCategory }.count
                if unconfirmedCount > 0 {
                    Button {
                        viewModel.confirmAllInFolder(category: gusCat)
                    } label: {
                        Label("Confirm All (\(unconfirmedCount))", systemImage: "checkmark.circle")
                    }
                    .help("Confirm all \(unconfirmedCount) messages in this folder")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var syncErrorBanner: some View {
        if let error = viewModel.syncService.lastError {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(.yellow.opacity(0.1))
        }
    }

    @ViewBuilder
    private var listTruncationBanner: some View {
        if viewModel.inboxListMayHaveMore {
            HStack(spacing: 10) {
                Text("Showing the \(viewModel.messages.count) newest matching messages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Load more") {
                    viewModel.loadMoreInboxMessages()
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.35))
        }
    }

    @ViewBuilder
    private var messageListContent: some View {
        if viewModel.messages.isEmpty {
            ContentUnavailableView(
                "No Emails",
                systemImage: "envelope.open",
                description: Text("Connect an email account in Settings to get started.")
            )
        } else {
            List(viewModel.messages, selection: Binding(
                get: { viewModel.selectedMessageIDs },
                set: { newValue in
                    viewModel.selectedMessageIDs = newValue
                    if let msg = viewModel.selectedMessage, !msg.isRead {
                        viewModel.markAsRead(msg)
                    }
                }
            )) { message in
                EmailMessageRow(
                    message: message,
                    accountBadgeText: accountBadgeText(for: message.accountID)
                ) {
                    viewModel.toggleStar(message)
                }
                .tag(message.id)
                .contextMenu {
                    Button("Mark as Read") { viewModel.markAsRead(message) }
                    Button(message.isStarred ? "Unstar" : "Star") { viewModel.toggleStar(message) }
                    Divider()
                    Button("Archive") { viewModel.archive(message) }
                    Button("Delete", role: .destructive) { viewModel.delete(message) }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: - Detail Pane (extracted for type-checker performance)

    private var detailPane: some View {
        VStack(spacing: 0) {
            if viewModel.selectedMessageIDs.count > 1 {
                ContentUnavailableView(
                    "\(viewModel.selectedMessageIDs.count) Messages Selected",
                    systemImage: "tray.2",
                    description: Text("Use the bar below to act on all selected messages.")
                )
            } else if let message = viewModel.selectedMessage {
                EmailMessageDetailView(
                    message: message,
                    onArchive: { viewModel.archive(message) },
                    onDelete: { viewModel.delete(message) },
                    onStar: { viewModel.toggleStar(message) },
                    onConfirmJunk: { viewModel.confirmJunk(message) },
                    onConfirmNotJunk: { viewModel.confirmNotJunk(message) },
                    onBlockSender: { viewModel.blockSender(message) },
                    onReply: {
                        startReplyMode(replyAll: false, forward: false)
                    },
                    onReplyAll: {
                        startReplyMode(replyAll: true, forward: false)
                    },
                    onForward: {
                        startReplyMode(replyAll: false, forward: true)
                    }
                )
            } else {
                ContentUnavailableView(
                    "Select an Email",
                    systemImage: "envelope",
                    description: Text("Choose an email from the list to view its contents.")
                )
            }
        }
        .overlay(alignment: .trailing) {
            if let commandVM = commandBarViewModel, commandVM.showLogPanel {
                EmailActivityLogPanel(
                    isOpen: Binding(
                        get: { commandVM.showLogPanel },
                        set: { commandVM.showLogPanel = $0 }
                    ),
                    highlightedRecordIDs: !commandVM.lastPostActionLedgerRecordIDs.isEmpty
                        ? commandVM.lastPostActionLedgerRecordIDs
                        : (commandVM.response?.ledgerRecordIDs ?? []),
                    onClear: { commandVM.clearActivityLog() }
                )
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: commandBarViewModel?.showLogPanel)
        .overlay(alignment: .bottom) {
            if let commandVM = commandBarViewModel {
                EmailCommandBar(viewModel: commandVM)
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 20)
                    .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
            }
        }
    }

    // MARK: - Compose Sheet

    @ViewBuilder
    private var composeSheet: some View {
        let composeService = EmailComposeService(modelContext: modelContext, syncService: viewModel.syncService)
        let accounts = viewModel.accounts

        EmailComposeView(
            modelContext: modelContext,
            composeService: composeService,
            accounts: accounts,
            replyToMessage: composeMode != .new ? composeReplyMessage : nil,
            isReplyAll: composeMode == .replyAll,
            isForward: composeMode == .forward,
            onDismiss: { showCompose = false }
        )
    }

    private func startReplyMode(replyAll: Bool, forward: Bool) {
        guard let message = viewModel.selectedMessage else { return }
        if forward {
            composeMode = .forward
        } else if replyAll {
            composeMode = .replyAll
        } else {
            composeMode = .reply
        }
        composeReplyMessage = message
        showCompose = true
    }

    private func accountBadgeText(for accountID: UUID) -> String? {
        guard viewModel.selectedAccountID == nil,
              let account = viewModel.accounts.first(where: { $0.id == accountID }) else {
            return nil
        }
        if account.provider == .gmail {
            return "Gmail"
        }
        return "Outlook"
    }
}
