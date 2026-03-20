import SwiftUI
import SwiftData

struct EmailSidebarView: View {
    @Bindable var viewModel: EmailInboxViewModel
    @Query(sort: \GUSEmailFilter.sortOrder) private var gusFilters: [GUSEmailFilter]
    @State private var allFolders: [EmailFolder] = []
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
            loadFolders()
            seedGUSFiltersIfNeeded()

            // Default to Inbox smart folder on first launch
            if selectedGUSFilterID == nil, viewModel.selectedFolder == nil {
                if let inboxFilter = gusFilters.first(where: { $0.name == "Inbox" }) {
                    selectedGUSFilterID = inboxFilter.id
                    applyGUSFilterSelection(inboxFilter)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .emailFoldersSynced)) { _ in
            loadFolders()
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

    // MARK: - GUS Smart Folders

    private var gusFiltersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Section header with + button
            HStack {
                sectionLabel("Smart Folders")
                Spacer()
                Button {
                    showFilterPicker = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 14)
                        .padding(.bottom, 4)
                }
                .buttonStyle(.plain)
            }

            // Vertical list rows
            VStack(spacing: 0) {
                ForEach(gusFilters) { filter in
                    let isSelected = viewModel.selectedFolder == nil && selectedGUSFilterID == filter.id
                    let tint = Color(hex: filter.colorHex)
                    let count = unreadCount(for: filter)

                    HStack(spacing: 8) {
                        Circle()
                            .fill(tint)
                            .frame(width: 8, height: 8)

                        Image(systemName: filter.icon)
                            .font(.system(size: 12))
                            .foregroundStyle(isSelected ? tint : .secondary)

                        Text(filter.name)
                            .font(.system(size: 13))
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)

                        Spacer()

                        // Inbox smart folder: show total + unread in blue
                        if filter.name == "Inbox" {
                            let totalCount = totalInboxCount
                            if totalCount > 0 {
                                Text("\(totalCount)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.blue)
                            }
                        } else if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isSelected ? tint.opacity(0.12) : Color.clear)
                    )
                    .contentShape(Rectangle())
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
            }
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
                let accountFolders = allFolders.filter { $0.accountID == accountID && !$0.isGusManaged }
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

    /// Loads all EmailFolder records from the store into local @State.
    /// Called on appear and when .emailFoldersSynced notification is received.
    /// Direct fetch bypasses the cross-context @Query observation gap.
    private func loadFolders() {
        allFolders = (try? modelContext.fetch(FetchDescriptor<EmailFolder>())) ?? []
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

    /// Total messages in the inbox (for the dual-count display on Inbox smart folder)
    private var totalInboxCount: Int {
        viewModel.totalCountFor(filter: .inbox)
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

// MARK: - GUSFilterPickerSheet

struct GUSFilterPickerSheet: View {
    let existingFilters: [GUSEmailFilter]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var customName: String = ""

    private let presets: [(name: String, icon: String, colorHex: String, filterType: String, categoryRaw: String)] = [
        ("Offers",   "tag",                    "#FF6432", "gusCategory", "offers"),
        ("Junk",     "xmark.bin",              "#FF4444", "gusCategory", "junk"),
        ("Phishing", "exclamationmark.shield", "#CC2222", "gusCategory", "phishing"),
        ("Unread",   "envelope.badge",         "#888888", "unread",      ""),
    ]

    private var availablePresets: [(name: String, icon: String, colorHex: String, filterType: String, categoryRaw: String)] {
        presets.filter { a in !existingFilters.contains(where: { $0.name == a.name }) }
    }

    private func addFilter(name: String, icon: String, colorHex: String, filterType: String, categoryRaw: String) {
        let nextOrder = (existingFilters.map(\.sortOrder).max() ?? 0) + 1
        let filter = GUSEmailFilter(
            name: name, icon: icon,
            colorHex: colorHex, filterType: filterType,
            categoryRaw: categoryRaw, sortOrder: nextOrder
        )
        modelContext.insert(filter)
        try? modelContext.save()
        dismiss()
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Custom Folder") {
                    HStack {
                        TextField("Folder name (e.g. Travel)", text: $customName)
                            .textFieldStyle(.plain)
                        Button("Add") {
                            let trimmed = customName.trimmingCharacters(in: .whitespaces)
                            guard !trimmed.isEmpty else { return }
                            addFilter(name: trimmed, icon: "folder", colorHex: "#6B7280",
                                      filterType: "gusCategory", categoryRaw: trimmed.lowercased())
                        }
                        .disabled(customName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("Creates a \"GUS - \(customName.isEmpty ? "..." : customName)\" folder on Exchange and adds it as a Smart Folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !availablePresets.isEmpty {
                    Section("Suggestions") {
                        ForEach(availablePresets, id: \.name) { option in
                            Button {
                                addFilter(name: option.name, icon: option.icon,
                                          colorHex: option.colorHex, filterType: option.filterType,
                                          categoryRaw: option.categoryRaw)
                            } label: {
                                Label(option.name, systemImage: option.icon)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Smart Folder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .frame(width: 320, height: 340)
    }
}

