import SwiftUI

struct EmailSidebarView: View {
    @Bindable var viewModel: EmailInboxViewModel

    var body: some View {
        List(selection: Binding(
            get: { viewModel.selectedFilter.rawValue },
            set: { newValue in
                if let filter = EmailInboxFilter(rawValue: newValue) {
                    viewModel.selectedFilter = filter
                    viewModel.refresh()
                }
            }
        )) {
            Section("Accounts") {
                Button {
                    viewModel.selectedAccountID = nil
                    viewModel.refresh()
                } label: {
                    Text("All Accounts")
                        .fontWeight(viewModel.selectedAccountID == nil ? .bold : .regular)
                }

                ForEach(viewModel.accounts) { account in
                    Button {
                        viewModel.selectedAccountID = account.id
                        viewModel.refresh()
                    } label: {
                        HStack {
                            Image(systemName: account.provider == .gmail ? "envelope.fill" : "envelope.badge.fill")
                                .foregroundStyle(account.provider == .gmail ? .red : .blue)
                            Text(account.emailAddress)
                                .lineLimit(1)
                                .fontWeight(viewModel.selectedAccountID == account.id ? .bold : .regular)
                        }
                    }
                }
            }

            Section("Smart Folders") {
                ForEach(smartFolderFilters, id: \.rawValue) { filter in
                    HStack {
                        Label(filter.rawValue, systemImage: iconFor(filter))
                            .foregroundStyle(colorFor(filter))
                        Spacer()
                        let count = viewModel.unreadCountFor(filter: filter)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeColorFor(filter).opacity(0.2))
                                .foregroundStyle(badgeColorFor(filter))
                                .clipShape(Capsule())
                        }
                    }
                    .tag(filter.rawValue)
                }
            }

            Section("Other") {
                ForEach(otherFilters, id: \.rawValue) { filter in
                    HStack {
                        Label(filter.rawValue, systemImage: iconFor(filter))
                        Spacer()
                        let count = viewModel.unreadCountFor(filter: filter)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.blue.opacity(0.2))
                                .clipShape(Capsule())
                        }
                    }
                    .tag(filter.rawValue)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var smartFolderFilters: [EmailInboxFilter] {
        [.inbox, .newsletters, .orders, .offers, .junk, .phishing]
    }

    private var otherFilters: [EmailInboxFilter] {
        [.all, .unread, .starred]
    }

    private func iconFor(_ filter: EmailInboxFilter) -> String {
        switch filter {
        case .all: "tray"
        case .inbox: "tray.fill"
        case .newsletters: "newspaper"
        case .orders: "shippingbox"
        case .offers: "tag"
        case .junk: "xmark.bin"
        case .phishing: "exclamationmark.shield"
        case .unread: "envelope.badge"
        case .starred: "star"
        }
    }

    private func colorFor(_ filter: EmailInboxFilter) -> Color {
        switch filter {
        case .inbox: .blue
        case .newsletters: .green
        case .orders: .purple
        case .offers: .orange
        case .junk: .pink
        case .phishing: .red
        default: .primary
        }
    }

    private func badgeColorFor(_ filter: EmailInboxFilter) -> Color {
        switch filter {
        case .phishing: .red
        case .junk: .orange
        default: .blue
        }
    }
}
