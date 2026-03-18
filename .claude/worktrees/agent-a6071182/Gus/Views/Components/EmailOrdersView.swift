import SwiftUI
import SwiftData

struct EmailOrdersView: View {
    let modelContext: ModelContext

    @State private var orders: [EmailMessage] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Order Confirmations")
                .font(.headline)

            if orders.isEmpty {
                ContentUnavailableView(
                    "No Orders",
                    systemImage: "shippingbox",
                    description: Text("Order confirmation emails will appear here.")
                )
            } else {
                List(orders) { order in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(order.subject)
                                .font(.body)
                                .lineLimit(1)
                            Text(order.fromName.isEmpty ? order.fromAddress : order.fromName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(order.receivedAt, style: .date)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { $0.isOrderConfirmation && !$0.isArchived },
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        orders = (try? modelContext.fetch(descriptor)) ?? []
    }
}
