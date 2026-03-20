import SwiftUI
import SwiftData

struct EmailInboxView: View {
    @Bindable var viewModel: EmailInboxViewModel
    let modelContext: ModelContext
    let ollamaService: OllamaService
    @State private var showingFilterRules = false
    @State private var commandBarViewModel: EmailCommandBarViewModel? = nil
    @State private var junkErrorMessage: String? = nil
    @State private var junkErrorTask: Task<Void, Never>? = nil
    @State private var showCompose = false
    @State private var composeReplyMessage: EmailMessage? = nil
    @State private var composeMode: ComposeMode = .new
    @Environment(\.modelContext) private var envModelContext

    enum ComposeMode { case new, reply, replyAll, forward }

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
        .onAppear {
            viewModel.refresh()
            guard commandBarViewModel == nil else { return }
            let account = viewModel.accounts.first(where: { $0.id == viewModel.selectedAccountID })
                          ?? viewModel.accounts.first
            guard let account else { return }

            let provider: any EmailProviderProtocol
            switch account.provider {
            case .gmail:
                provider = GmailProvider()
            case .outlook:
                provider = OutlookProvider()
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
                interpreterModelID: bestModel
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .emailSyncDidComplete)) { _ in
            viewModel.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .emailCommandDidExecute)) { _ in
            // Short delay to let the server-side action propagate before refresh
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.8))
                viewModel.refresh()
                // Also trigger a quick sync to get authoritative state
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
            commandBarViewModel?.currentFolderName = filter.rawValue
        }
        .onChange(of: viewModel.selectedMessageIDs) { _, ids in
            let msg = viewModel.selectedMessage
            commandBarViewModel?.selectedEmailID = msg?.providerMessageID
            commandBarViewModel?.selectedEmailSender = msg?.fromName
            commandBarViewModel?.selectedEmailSubject = msg?.subject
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
            if let msg = junkErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    Text(msg).font(.system(size: 12))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 80) // above floating command bar
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: junkErrorMessage)
    }

    // MARK: - Message List Pane (extracted for type-checker performance)

    private var messageListPane: some View {
        VStack(spacing: 0) {
            messageListToolbar
            syncErrorBanner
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
                EmailMessageRow(message: message) {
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
                        composeMode = .reply
                        composeReplyMessage = message
                        showCompose = true
                    },
                    onReplyAll: {
                        composeMode = .replyAll
                        composeReplyMessage = message
                        showCompose = true
                    },
                    onForward: {
                        composeMode = .forward
                        composeReplyMessage = message
                        showCompose = true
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
                    highlightedRecordIDs: commandVM.response?.ledgerRecordIDs ?? [],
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
}
