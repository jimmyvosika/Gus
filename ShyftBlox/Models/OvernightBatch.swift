import Foundation
import SwiftData

/// Persistent record of an overnight batch execution run.
/// Tracks which WorkItems were executed, which sessions were created,
/// and the overall outcome of the batch.
@Model
final class OvernightBatch {
    var id: UUID = UUID()

    /// When this batch started executing
    var startedAt: Date? = nil

    /// When this batch finished (all items completed or failed)
    var completedAt: Date? = nil

    /// Status: "idle", "running", "completed", "failed", "reviewed"
    var statusRaw: String = "idle"

    /// Total number of work items in this batch
    var totalItems: Int = 0

    /// Count of items that completed successfully
    var completedItems: Int = 0

    /// Count of items that failed
    var failedItems: Int = 0

    /// JSON-encoded [UUID] array of WorkItem IDs in this batch
    var workItemIDsData: Data? = nil

    /// JSON-encoded [UUID] array of WorkbenchSession IDs for this batch
    var sessionIDsData: Data? = nil

    /// Human-readable error summary if the batch itself failed
    var errorSummary: String = ""

    var createdAt: Date = Date()

    // MARK: - Computed

    var status: OvernightBatchStatus {
        get { OvernightBatchStatus(rawValue: statusRaw) ?? .idle }
        set { statusRaw = newValue.rawValue }
    }

    var workItemIDs: [UUID] {
        get {
            guard let data = workItemIDsData else { return [] }
            return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
        }
        set {
            workItemIDsData = try? JSONEncoder().encode(newValue)
        }
    }

    var sessionIDs: [UUID] {
        get {
            guard let data = sessionIDsData else { return [] }
            return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
        }
        set {
            sessionIDsData = try? JSONEncoder().encode(newValue)
        }
    }

    /// Whether this batch needs user attention (completed or failed but not yet reviewed)
    var isUnreviewed: Bool {
        status == .completed || status == .failed
    }

    /// Formatted duration string
    var durationFormatted: String {
        guard let start = startedAt else { return "--" }
        let end = completedAt ?? Date()
        let seconds = Int(end.timeIntervalSince(start))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        let secs = seconds % 60
        if minutes < 60 { return "\(minutes)m \(secs)s" }
        let hours = minutes / 60
        let mins = minutes % 60
        return "\(hours)h \(mins)m"
    }

    // MARK: - Init

    init() {
        self.id = UUID()
        self.createdAt = Date()
    }
}
