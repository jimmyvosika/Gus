import SwiftUI
import SwiftData

struct EmailInboxView: View {
    @Bindable var viewModel: EmailInboxViewModel
    let modelContext: ModelContext
    @State private var showingFilterRules = false

    var body: some View {
        NavigationSplitView {
            EmailSidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 280)
        } content: {
            VStack(spacing: 0) {
                // Toolbar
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

                    // Sync status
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

                    Button { showingFilterRules.toggle() } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                    .help("Filter rules")

                    // Batch confirm button for GUS folders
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

                // Sync error banner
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

                Divider()

                // Message list
                if viewModel.messages.isEmpty {
                    ContentUnavailableView(
                        "No Emails",
                        systemImage: "envelope.open",
                        description: Text("Connect an email account in Settings to get started.")
                    )
                } else {
                    List(viewModel.messages, selection: Binding(
                        get: { viewModel.selectedMessageID },
                        set: { newValue in
                            viewModel.selectedMessageID = newValue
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
            .navigationSplitViewColumnWidth(min: 280, ideal: 350, max: 500)
        } detail: {
            if let message = viewModel.selectedMessage {
                EmailMessageDetailView(
                    message: message,
                    onArchive: { viewModel.archive(message) },
                    onDelete: { viewModel.delete(message) },
                    onStar: { viewModel.toggleStar(message) },
                    onConfirmJunk: { viewModel.confirmJunk(message) },
                    onConfirmNotJunk: { viewModel.confirmNotJunk(message) },
                    onBlockSender: { viewModel.blockSender(message) }
                )
            } else {
                ContentUnavailableView(
                    "Select an Email",
                    systemImage: "envelope",
                    description: Text("Choose an email from the list to view its contents.")
                )
            }
        }
        .sheet(isPresented: $showingFilterRules) {
            EmailFilterRuleEditor(modelContext: modelContext)
                .frame(width: 500, height: 500)
        }
        .onAppear { viewModel.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .emailSyncDidComplete)) { _ in
            viewModel.refresh()
        }
    }
}
