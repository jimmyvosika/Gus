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
    @AppStorage("email.dismissedMultiSelectCoaching") private var dismissedMultiSelectCoaching = false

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
                handlePostCommandExecution()
            }
        }
        .onChange(of: viewModel.messages) { _, newMessages in
            commandBarViewModel?.currentFolderCount = newMessages.count
            syncCommandBarListContext()
        }
        .onChange(of: viewModel.inboxListMayHaveMore) { _, _ in
            syncCommandBarListContext()
        }
        .onChange(of: viewModel.selectedFilter) { _, filter in
            commandBarViewModel?.currentFolderName = viewModel.selectedFolder?.displayName ?? filter.rawValue
        }
        .onChange(of: viewModel.selectedFolder?.folderID) { _, _ in
            commandBarViewModel?.currentFolderName = viewModel.selectedFolder?.displayName ?? viewModel.selectedFilter.rawValue
        }
        .onChange(of: viewModel.selectedMessageIDs) { _, ids in
            syncCommandBarSelection(ids: ids)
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

    @ViewBuilder
    private func readingSurfaceScopeStrip(commandVM: EmailCommandBarViewModel) -> some View {
        let mode = commandVM.currentTargetMode
        let hasResult = commandVM.lastCommandResultContext != nil
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: mode.iconName)
                    .font(.system(size: 10))
                    .foregroundStyle(readingScopeAccent(mode))
                Text("Command target: \(commandVM.scopeTruthLabel)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            if let result = commandVM.lastCommandResultContext {
                Divider().frame(height: 12)
                HStack(spacing: 5) {
                    Image(systemName: result.succeeded ? "checkmark.circle.fill" : "minus.circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(result.succeeded ? Color.accentColor : .secondary)
                    Text(result.inlineLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }

            Spacer(minLength: 0)
        }
        .background(.quaternary.opacity(0.25))
        .animation(.easeInOut(duration: 0.15), value: mode)
        .animation(.easeInOut(duration: 0.2), value: hasResult)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(mode.accessibilityDescription)
    }

    private func readingScopeAccent(_ mode: CommandTargetMode) -> Color {
        switch mode {
        case .activeMessage: return .blue
        case .multiSelection: return .orange
        case .visibleList: return .secondary
        }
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
            commandBarViewModel?.isActiveMessageRead = selected.isRead
            commandBarViewModel?.isActiveMessageStarred = selected.isStarred
        }
        syncCommandBarListContext()
    }

    private func syncCommandBarListContext() {
        commandBarViewModel?.applyListSelectionContext(
            messages: viewModel.messages,
            selectedIDs: viewModel.selectedMessageIDs,
            listMayHaveMore: viewModel.inboxListMayHaveMore
        )
    }

    private func syncCommandBarSelection(ids: Set<UUID>) {
        let msg = viewModel.selectedMessage
        commandBarViewModel?.selectedEmailID = msg?.providerMessageID
        commandBarViewModel?.selectedEmailSender = msg?.fromName
        commandBarViewModel?.selectedEmailSubject = msg?.subject
        commandBarViewModel?.isActiveMessageRead = msg?.isRead ?? true
        commandBarViewModel?.isActiveMessageStarred = msg?.isStarred ?? false
        // Avoid recreating the command bar on every row click — only when the active account must change.
        if let msg {
            if commandBarViewModel?.activeAccountID != msg.accountID {
                configureCommandBar(preferredAccountID: msg.accountID)
            }
        } else if ids.count > 1,
                  let first = viewModel.messages.first(where: { ids.contains($0.id) }) {
            let wantAccount = viewModel.selectedAccountID ?? first.accountID
            if commandBarViewModel?.activeAccountID != wantAccount {
                configureCommandBar(preferredAccountID: wantAccount)
            }
        }
        syncCommandBarListContext()
    }

    @MainActor
    private func handlePostCommandExecution() {
        let priorMessages = viewModel.messages
        let affectedIDs = commandBarViewModel?.lastAffectedProviderMessageIDs ?? []
        viewModel.refresh()
        if !affectedIDs.isEmpty {
            let affectedSet = Set(affectedIDs)
            let removedCount = priorMessages
                .filter { affectedSet.contains($0.providerMessageID) }
                .filter { msg in !viewModel.messages.contains(where: { $0.id == msg.id }) }
                .count
            viewModel.preserveReadingContinuity(
                affectedProviderMessageIDs: affectedIDs,
                priorMessages: priorMessages
            )
            syncCommandBarSelection(ids: viewModel.selectedMessageIDs)
            if removedCount > 0 {
                let newFocusSender = viewModel.selectedMessage?.fromName
                commandBarViewModel?.applyPostCommandContinuityNote(
                    advancedToSender: viewModel.selectedMessageIDs.isEmpty ? nil : newFocusSender,
                    removedCount: removedCount
                )
            }
        }
        syncCommandBarListContext()
        Task { await viewModel.syncService.syncAllAccounts() }
    }

    private var keyboardShortcutsLayer: some View {
        VStack {
            Button(action: { if let message = viewModel.selectedMessage { viewModel.archive(message) } }) { EmptyView() }
                .keyboardShortcut("e", modifiers: [.command])
                .opacity(0.001)
            Button(action: { if let message = viewModel.selectedMessage { viewModel.delete(message) } }) { EmptyView() }
                .keyboardShortcut("#", modifiers: [.command])
                .opacity(0.001)
            Button(action: { viewModel.toggleTriageReadState() }) { EmptyView() }
                .keyboardShortcut("u", modifiers: [.command])
                .opacity(0.001)
            Button(action: {
                if let m = viewModel.selectedMessage { startReplyMode(message: m, replyAll: false, forward: false) }
            }) { EmptyView() }
                .keyboardShortcut("r", modifiers: [.command])
                .opacity(0.001)
            Button(action: {
                if let m = viewModel.selectedMessage { startReplyMode(message: m, replyAll: false, forward: true) }
            }) { EmptyView() }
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
            if viewModel.triageActionsAvailable {
                triageContextChip
            }
            syncErrorBanner
            listTruncationBanner
            Divider()
            messageListContent
        }
    }

    private var triageContextChip: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundColor(.accentColor)
            Text(viewModel.triageSummary)
                .font(.caption)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button {
                    viewModel.toggleTriageReadState()
                } label: {
                    Image(systemName: viewModel.triageReadActionIsMarkRead ? "envelope.open" : "envelope.badge")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help(viewModel.triageReadActionLabel)

                Button {
                    if viewModel.selectedMessageIDs.count > 1 {
                        viewModel.archiveSelectedMessages()
                    } else if let msg = viewModel.selectedMessage {
                        viewModel.archive(msg)
                    }
                } label: {
                    Image(systemName: "archivebox")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Archive")

                Button {
                    if viewModel.selectedMessageIDs.count > 1 {
                        viewModel.deleteSelectedMessages()
                    } else if let msg = viewModel.selectedMessage {
                        viewModel.delete(msg)
                    }
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Delete")

                Divider().frame(height: 14)

                Button {
                    viewModel.selectedMessageIDs = []
                } label: {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Clear selection")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.35))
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

            Menu {
                Section("Keyboard shortcuts") {
                    Text("⌘E — Archive")
                    Text("⌘# — Delete")
                    Text("⌘U — Toggle read/unread")
                    Text("⌘R — Reply")
                    Text("⌘F — Forward")
                    Text("⌘K — Activity log")
                }
            } label: {
                Image(systemName: "keyboard")
            }
            .help("Mail shortcuts")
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
        if viewModel.accounts.isEmpty {
            ContentUnavailableView(
                "No Account",
                systemImage: "person.crop.circle.badge.xmark",
                description: Text("Connect an email account in Settings to get started.")
            )
        } else if viewModel.messages.isEmpty {
            if viewModel.syncService.isSyncing {
                ContentUnavailableView(
                    "Syncing Mail",
                    systemImage: "arrow.triangle.2.circlepath",
                    description: Text("Messages will appear here as your accounts sync.")
                )
            } else if !viewModel.hasSyncedMailBefore {
                ContentUnavailableView(
                    "No Messages Yet",
                    systemImage: "tray",
                    description: Text("Mail hasn’t loaded yet. Use Sync in the toolbar or wait for the next automatic sync.")
                )
            } else {
                ContentUnavailableView(
                    "No Messages Here",
                    systemImage: "envelope.open",
                    description: Text("This folder or filter has no messages. Try another folder or clear search.")
                )
            }
        } else {
            List(viewModel.messages, selection: Binding(
                get: { viewModel.selectedMessageIDs },
                set: { newValue in
                    viewModel.selectedMessageIDs = newValue
                    if let msg = viewModel.selectedMessage, !msg.isRead {
                        viewModel.markAsRead(msg, refreshList: false)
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
                    if message.isRead {
                        Button("Mark as Unread") { viewModel.markAsUnread(message) }
                    } else {
                        Button("Mark as Read") { viewModel.markAsRead(message) }
                    }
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
            if let commandVM = commandBarViewModel {
                readingSurfaceScopeStrip(commandVM: commandVM)
            }
            if viewModel.selectedMessageIDs.count > 1 {
                multiSelectTriagePanel
            } else if let message = viewModel.selectedMessage {
                EmailMessageDetailView(
                    message: message,
                    onArchive: { viewModel.archive($0) },
                    onDelete: { viewModel.delete($0) },
                    onStar: { viewModel.toggleStar($0) },
                    onConfirmJunk: { viewModel.confirmJunk($0) },
                    onConfirmNotJunk: { viewModel.confirmNotJunk($0) },
                    onBlockSender: { viewModel.blockSender($0) },
                    onMarkRead: { viewModel.markAsRead($0) },
                    onMarkUnread: { viewModel.markAsUnread($0) },
                    onReply: { startReplyMode(message: $0, replyAll: false, forward: false) },
                    onReplyAll: { startReplyMode(message: $0, replyAll: true, forward: false) },
                    onForward: { startReplyMode(message: $0, replyAll: false, forward: true) }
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

    private func startReplyMode(message: EmailMessage, replyAll: Bool, forward: Bool) {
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

    @ViewBuilder
    private var multiSelectTriagePanel: some View {
        let count = viewModel.selectedMessageIDs.count
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "tray.2.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(count) selected")
                            .font(.title3.weight(.semibold))
                        Text("Archive, delete, or change read state for all selected messages.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Clear") {
                        viewModel.selectedMessageIDs = []
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !dismissedMultiSelectCoaching {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lightbulb.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow.opacity(0.9))
                        Text("The command bar uses the same selection. Check the note under the bar for how many messages it can include.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button {
                            dismissedMultiSelectCoaching = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Dismiss tip")
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 8) {
                    Button("Archive") {
                        viewModel.archiveSelectedMessages()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    Button("Delete", role: .destructive) {
                        viewModel.deleteSelectedMessages()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    Button(viewModel.triageReadActionLabel) {
                        viewModel.toggleTriageReadState()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.regularMaterial)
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
