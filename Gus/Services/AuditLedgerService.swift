import Foundation
import SwiftData
import os

@Observable
final class AuditLedgerService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "AuditLedger")

    /// Maximum events in SwiftData before archival triggers.
    static let archivalThreshold = 25_000

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Recording

    /// Core append method. Creates an AuditEvent and persists it.
    func record(_ kind: AuditEventKind, taskID: UUID?, personalityID: String?, modelID: String?, parentTaskID: UUID? = nil) {
        let event = AuditEvent(kind: kind, taskID: taskID, personalityID: personalityID, modelID: modelID, parentTaskID: parentTaskID)
        modelContext.insert(event)
        try? modelContext.save()
    }

    /// Convenience: step events always require task, personality, and model.
    func recordStep(_ kind: AuditEventKind, taskID: UUID, personalityID: String, modelID: String, parentTaskID: UUID? = nil) {
        record(kind, taskID: taskID, personalityID: personalityID, modelID: modelID, parentTaskID: parentTaskID)
    }

    /// Convenience: policy events always require task.
    func recordPolicy(_ kind: AuditEventKind, taskID: UUID) {
        record(kind, taskID: taskID, personalityID: nil, modelID: nil)
    }

    /// Convenience: budget events always require personality.
    func recordBudget(_ kind: AuditEventKind, personalityID: String) {
        record(kind, taskID: nil, personalityID: personalityID, modelID: nil)
    }

    // MARK: - Querying

    /// Flexible query with optional filters. Default sort: timestamp descending.
    func events(
        since: Date? = nil,
        ofType: String? = nil,
        taskID: UUID? = nil,
        personalityID: String? = nil,
        modelID: String? = nil,
        limit: Int? = nil
    ) -> [AuditEvent] {
        var desc = FetchDescriptor<AuditEvent>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])

        if let limit {
            desc.fetchLimit = limit
        }

        // Apply the most selective single predicate via SwiftData
        if let ofType {
            desc.predicate = #Predicate<AuditEvent> { $0.kindRaw == ofType }
        } else if let taskID {
            desc.predicate = #Predicate<AuditEvent> { $0.taskID == taskID }
        } else if let personalityID {
            desc.predicate = #Predicate<AuditEvent> { $0.personalityID == personalityID }
        } else if let modelID {
            desc.predicate = #Predicate<AuditEvent> { $0.modelID == modelID }
        } else if let since {
            desc.predicate = #Predicate<AuditEvent> { $0.timestamp >= since }
        }

        var results = (try? modelContext.fetch(desc)) ?? []

        // Apply remaining filters in memory
        if let since { results = results.filter { $0.timestamp >= since } }
        if let ofType { results = results.filter { $0.kindRaw == ofType } }
        if let taskID { results = results.filter { $0.taskID == taskID } }
        if let personalityID { results = results.filter { $0.personalityID == personalityID } }
        if let modelID { results = results.filter { $0.modelID == modelID } }

        return results
    }

    /// Total number of events in the ledger.
    func eventCount() -> Int {
        let desc = FetchDescriptor<AuditEvent>()
        return (try? modelContext.fetchCount(desc)) ?? 0
    }

    /// Total cost in cents for a task and all its subtasks.
    func totalCost(forTaskTree rootTaskID: UUID) -> Int {
        let rootEvents = events(taskID: rootTaskID)

        let childDescriptor = FetchDescriptor<AuditEvent>(
            predicate: #Predicate<AuditEvent> { $0.parentTaskID == rootTaskID }
        )
        let childEvents = (try? modelContext.fetch(childDescriptor)) ?? []

        let allEvents = rootEvents + childEvents
        var totalCents = 0
        for event in allEvents {
            guard let payload = event.payloadData,
                  let kind = try? JSONDecoder().decode(AuditEventKind.self, from: payload) else { continue }
            if case .stepCompleted(_, _, _, let costCents, _, _) = kind {
                totalCents += costCents
            }
        }
        return totalCents
    }

    // MARK: - Archival

    /// Archive oldest events when count exceeds threshold.
    func archiveIfNeeded() {
        let count = eventCount()
        guard count > Self.archivalThreshold else { return }

        let excessCount = count - Self.archivalThreshold

        var desc = FetchDescriptor<AuditEvent>(sortBy: [SortDescriptor(\.timestamp, order: .forward)])
        desc.fetchLimit = excessCount
        guard let oldEvents = try? modelContext.fetch(desc), !oldEvents.isEmpty else { return }

        // Write to archive file
        let archivePath = archiveFilePath()
        let archiveData = oldEvents.compactMap { event -> [String: Any]? in
            var dict: [String: Any] = [
                "id": event.id.uuidString,
                "timestamp": ISO8601DateFormatter().string(from: event.timestamp),
                "kindRaw": event.kindRaw
            ]
            if let taskID = event.taskID { dict["taskID"] = taskID.uuidString }
            if let personalityID = event.personalityID { dict["personalityID"] = personalityID }
            if let modelID = event.modelID { dict["modelID"] = modelID }
            if let payload = event.payloadData, let json = try? JSONSerialization.jsonObject(with: payload) {
                dict["payload"] = json
            }
            return dict
        }

        if let jsonData = try? JSONSerialization.data(withJSONObject: archiveData, options: [.prettyPrinted, .sortedKeys]) {
            try? jsonData.write(to: archivePath)
            logger.info("Archived \(oldEvents.count) audit events to \(archivePath.lastPathComponent)")
        }

        for event in oldEvents {
            modelContext.delete(event)
        }
        try? modelContext.save()

        record(
            .archivalCompleted(archivedCount: oldEvents.count, remainingCount: eventCount()),
            taskID: nil,
            personalityID: nil,
            modelID: nil
        )
    }

    // MARK: - Private

    private func archiveFilePath() -> URL {
        let fm = FileManager.default
        let appSupport = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GUS")
        try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)

        let dateStr = ISO8601DateFormatter().string(from: Date()).prefix(10)
        return appSupport.appendingPathComponent("audit-archive-\(dateStr).json")
    }
}
