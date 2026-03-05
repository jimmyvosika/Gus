import SwiftUI

struct HistoryView: View {
    @Bindable var viewModel: HistoryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Session History")
                .font(.headline)

            if viewModel.groups.isEmpty {
                Text("No sessions logged yet.")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                List {
                    ForEach(viewModel.groups) { group in
                        Section(group.label) {
                            ForEach(group.sessions, id: \.startTimestamp) { session in
                                sessionRow(session)
                            }
                        }
                    }
                }
            }

            Spacer()
        }
        .padding()
        .onAppear { viewModel.refresh() }
    }

    private func sessionRow(_ session: Session) -> some View {
        HStack {
            Circle()
                .fill(Color(hex: session.project?.colorHex ?? "#888"))
                .frame(width: 8, height: 8)
            Text(session.project?.name ?? "Unknown")
                .font(.body)
            Spacer()
            VStack(alignment: .trailing) {
                Text(TimeFormatting.duration(minutes: session.activeSeconds / 60))
                    .font(.subheadline)
                Text(timeRange(session))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func timeRange(_ session: Session) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return "\(formatter.string(from: session.startTimestamp))–\(formatter.string(from: session.endTimestamp))"
    }
}
