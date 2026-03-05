import Foundation
import SwiftData

struct SessionGroup: Identifiable {
    let id: Date
    let label: String
    let sessions: [Session]
}

@Observable
final class HistoryViewModel {
    private let modelContext: ModelContext
    var groups: [SessionGroup] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func refresh() {
        let descriptor = FetchDescriptor<Session>(
            sortBy: [SortDescriptor(\.startTimestamp, order: .reverse)]
        )
        let allSessions = (try? modelContext.fetch(descriptor)) ?? []

        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateStyle = .medium

        let grouped = Dictionary(grouping: allSessions) { session in
            calendar.startOfDay(for: session.startTimestamp)
        }

        groups = grouped.keys.sorted(by: >).map { date in
            SessionGroup(
                id: date,
                label: formatter.string(from: date),
                sessions: grouped[date] ?? []
            )
        }
    }
}
