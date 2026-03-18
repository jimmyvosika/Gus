import SwiftUI
import SwiftData

struct EmailUnsubscribeView: View {
    let modelContext: ModelContext

    @State private var newsletters: [NewsletterSender] = []

    struct NewsletterSender: Identifiable {
        let id: String // fromAddress
        let fromAddress: String
        let fromName: String
        let count: Int
        let latestUnsubscribeURL: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Newsletter Management")
                .font(.headline)

            if newsletters.isEmpty {
                ContentUnavailableView(
                    "No Newsletters",
                    systemImage: "newspaper",
                    description: Text("Newsletters with unsubscribe links will appear here.")
                )
            } else {
                List(newsletters) { sender in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sender.fromName.isEmpty ? sender.fromAddress : sender.fromName)
                                .font(.body)
                            Text("\(sender.count) emails received")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        if !sender.latestUnsubscribeURL.isEmpty,
                           let url = URL(string: sender.latestUnsubscribeURL) {
                            Button("Unsubscribe") {
                                NSWorkspace.shared.open(url)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { $0.hasUnsubscribeLink },
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        let messages = (try? modelContext.fetch(descriptor)) ?? []

        // Group by sender
        var groups: [String: (name: String, count: Int, unsub: String)] = [:]
        for msg in messages {
            let addr = msg.fromAddress.lowercased()
            if var existing = groups[addr] {
                existing.count += 1
                groups[addr] = existing
            } else {
                groups[addr] = (name: msg.fromName, count: 1, unsub: msg.unsubscribeURL)
            }
        }

        newsletters = groups.map { (addr, info) in
            NewsletterSender(
                id: addr,
                fromAddress: addr,
                fromName: info.name,
                count: info.count,
                latestUnsubscribeURL: info.unsub
            )
        }.sorted(by: { $0.count > $1.count })
    }
}
