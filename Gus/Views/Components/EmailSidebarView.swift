import SwiftUI
import SwiftData

struct EmailSidebarView: View {
    @Bindable var viewModel: EmailInboxViewModel
    @Query(sort: \GUSEmailFilter.sortOrder) private var gusFilters: [GUSEmailFilter]
    @Query private var allFolders: [EmailFolder]
    @Environment(\.modelContext) private var modelContext

    @State private var showFilterPicker = false
    @State private var selectedGUSFilterID: UUID? = nil
    @State private var showLearnSheet = false
    @State private var pendingLearnMessageID: String? = nil
    @State private var pendingLearnFilter: GUSEmailFilter? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                accountsSection
                Divider().padding(.vertical, 6)
                gusFiltersSection
                Divider().padding(.vertical, 6)
                exchangeFoldersSection
            }
            .padding(.vertical, 8)
        }
        .frame(minWidth: 200)
        .onAppear {
            seedGUSFiltersIfNeeded()
            refreshFoldersIfNeeded()
        }
        .sheet(isPresented: $showFilterPicker) {
            GUSFilterPickerSheet(existingFilters: gusFilters)
        }
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Accounts")
            Button {
                viewModel.selectedAccountID = nil
                viewModel.selectedFolder = nil
                selectedGUSFilterID = nil
                viewModel.refresh()
            } label: {
                HStack {
                    Image(systemName: "envelope")
                        .foregroundStyle(.secondary)
                    Text("All Accounts")
                        .font(.system(size: 13))
                        .fontWeight(viewModel.selectedAccountID == nil ? .semibold : .regular)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            ForEach(viewModel.accounts) { account in
                Button {
                    viewModel.selectedAccountID = account.id
                    viewModel.selectedFolder = nil
                    selectedGUSFilterID = nil
                    viewModel.refresh()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: account.provider == .gmail ? "envelope.fill" : "envelope.badge.fill")
                            .foregroundStyle(account.provider == .gmail ? .red : .blue)
                            .font(.system(size: 12))
                        Text(account.emailAddress)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .fontWeight(viewModel.selectedAccountID == account.id ? .semibold : .regular)
                        if account.syncStatus == .error {
                            Spacer()
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .help("Sync failed — reconnect this account in Settings → Email")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - GUS Filter Chips

    private var gusFiltersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Smart Filters")
            FlowLayout(spacing: 6) {
                ForEach(gusFilters) { filter in
                    GUSFilterChip(
                        filter: filter,
                        isSelected: viewModel.selectedFolder == nil && selectedGUSFilterID == filter.id,
                        unreadCount: unreadCount(for: filter)
                    )
                    .onTapGesture {
                        viewModel.selectedFolder = nil
                        selectedGUSFilterID = filter.id
                        applyGUSFilterSelection(filter)
                    }
                    .dropDestination(for: EmailMessageTransferable.self) { items, _ in
                        guard let item = items.first else { return false }
                        pendingLearnMessageID = item.providerMessageID
                        pendingLearnFilter = filter
                        showLearnSheet = true
                        return true
                    }
                }
                Button {
                    showFilterPicker = true
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(.tertiary)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.3)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
        }
        .sheet(isPresented: $showLearnSheet) {
            if let msgID = pendingLearnMessageID,
               let filter = pendingLearnFilter,
               let message = viewModel.messages.first(where: { $0.providerMessageID == msgID }) {
                EmailDragLearnSheet(message: message, filter: filter, viewModel: viewModel)
            } else {
                VStack(spacing: 12) {
                    Text("Couldn't find the dragged email.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Button("Dismiss") { showLearnSheet = false }
                        .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .frame(width: 300)
            }
        }
    }

    // MARK: - Exchange Folders

    private var exchangeFoldersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Outlook Folders")
            if let accountID = viewModel.selectedAccountID ?? viewModel.accounts.first?.id {
                let accountFolders = allFolders.filter { $0.accountID == accountID }
                if accountFolders.isEmpty {
                    let accountObj = viewModel.accounts.first(where: { $0.id == accountID })
                    if accountObj?.syncStatus == .error {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Sync failed", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text("Go to Settings → Email to reconnect")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                    } else {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Syncing folders…")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                    }
                } else {
                    EmailFolderTreeView(
                        folders: allFolders,
                        accountID: accountID,
                        selectedFolderID: Binding(
                            get: { viewModel.selectedFolder?.folderID },
                            set: { newID in
                                viewModel.selectedFolder = allFolders.first { $0.folderID == newID }
                                viewModel.selectedFilter = .all
                                viewModel.refresh()
                            }
                        ),
                        onDrop: { providerMessageID, folder in
                            if let message = viewModel.messages.first(where: { $0.providerMessageID == providerMessageID }) {
                                viewModel.moveToFolder(message, folder: folder)
                            }
                        }
                    )
                }
            } else {
                Text("No account connected")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Helpers

    /// Same cross-context @Query gap as GUSEmailFilter — EmailFolder records are saved by
    /// EmailFolderService's private ModelContext; container.mainContext may not observe the
    /// initial write. Touch the newest folder record to post a change notification so @Query
    /// refreshes. A direct fetch always sees the current store state regardless of context.
    private func refreshFoldersIfNeeded() {
        guard allFolders.isEmpty else { return }
        let stored = (try? modelContext.fetch(FetchDescriptor<EmailFolder>())) ?? []
        guard let first = stored.first else { return }
        first.lastSyncAt = first.lastSyncAt   // no-op value change; triggers @Query refresh
        try? modelContext.save()
    }

    /// Ensures GUS filter chips are visible in the sidebar.
    ///
    /// SwiftData @Query misses records written to container.mainContext *before* the view
    /// is created (no change notification is posted for data that pre-dates the observer).
    /// If @Query shows empty but the store has records, we "touch" one record so SwiftData
    /// posts a change notification and @Query refreshes. If the store is genuinely empty we
    /// seed directly into the view's modelContext (which IS the main context).
    private func seedGUSFiltersIfNeeded() {
        guard gusFilters.isEmpty else { return }
        let stored = (try? modelContext.fetch(FetchDescriptor<GUSEmailFilter>())) ?? []
        if stored.isEmpty {
            GUSEmailFilter.seedDefaults(in: modelContext)
        } else {
            // Records exist in the store but @Query didn't observe the initial write.
            // Force a no-op save on an existing record to trigger the change notification.
            stored[0].sortOrder = stored[0].sortOrder
            try? modelContext.save()
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .textCase(.uppercase)
            .tracking(0.8)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
    }

    private func applyGUSFilterSelection(_ filter: GUSEmailFilter) {
        switch filter.filterType {
        case "wellKnown" where filter.name == "Inbox":
            viewModel.selectedFilter = .inbox
        case "gusCategory":
            if let ec = GusEmailCategory(rawValue: filter.categoryRaw),
               let inf = EmailInboxFilter.allCases.first(where: { $0.gusCategory == ec }) {
                viewModel.selectedFilter = inf
            }
        case "starred":
            viewModel.selectedFilter = .starred
        case "unread":
            viewModel.selectedFilter = .unread
        default:
            viewModel.selectedFilter = .inbox
        }
        viewModel.refresh()
    }

    private func unreadCount(for filter: GUSEmailFilter) -> Int {
        switch filter.filterType {
        case "wellKnown" where filter.name == "Inbox":
            return viewModel.unreadCountFor(filter: .inbox)
        case "gusCategory":
            guard let ec = GusEmailCategory(rawValue: filter.categoryRaw),
                  let inf = EmailInboxFilter.allCases.first(where: { $0.gusCategory == ec }) else { return 0 }
            return viewModel.unreadCountFor(filter: inf)
        case "starred":
            return viewModel.unreadCountFor(filter: .starred)
        case "unread":
            return viewModel.unreadCountFor(filter: .unread)
        default:
            return 0
        }
    }
}

// MARK: - GUSFilterChip

private struct GUSFilterChip: View {
    let filter: GUSEmailFilter
    let isSelected: Bool
    let unreadCount: Int

    private var tint: Color {
        Color(hex: filter.colorHex)
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: filter.icon)
                .font(.system(size: 11))
            Text(filter.name)
                .font(.system(size: 12, weight: .medium))
            if unreadCount > 0 {
                Text("\(unreadCount)")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.8)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(isSelected ? .white : tint)
        .background(tint.opacity(isSelected ? 0.25 : 0.12))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(tint.opacity(isSelected ? 1.0 : 0.35), lineWidth: 1.5))
    }
}

// MARK: - GUSFilterPickerSheet

struct GUSFilterPickerSheet: View {
    let existingFilters: [GUSEmailFilter]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    private let available: [(name: String, icon: String, colorHex: String, filterType: String, categoryRaw: String)] = [
        ("Offers",   "tag",                    "#FF6432", "gusCategory", "offers"),
        ("Junk",     "xmark.bin",              "#FF4444", "gusCategory", "junk"),
        ("Phishing", "exclamationmark.shield", "#CC2222", "gusCategory", "phishing"),
        ("Unread",   "envelope.badge",         "#888888", "unread",      ""),
    ]

    var body: some View {
        NavigationStack {
            List(
                available.filter { a in !existingFilters.contains(where: { $0.name == a.name }) },
                id: \.name
            ) { option in
                Button {
                    let nextOrder = (existingFilters.map(\.sortOrder).max() ?? 0) + 1
                    let filter = GUSEmailFilter(
                        name: option.name, icon: option.icon,
                        colorHex: option.colorHex, filterType: option.filterType,
                        categoryRaw: option.categoryRaw, sortOrder: nextOrder
                    )
                    modelContext.insert(filter)
                    try? modelContext.save()
                    dismiss()
                } label: {
                    Label(option.name, systemImage: option.icon)
                }
            }
            .navigationTitle("Add Filter")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .frame(width: 300, height: 300)
    }
}

