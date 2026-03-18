import Foundation
import SwiftData

/// A work item extracted from a meeting transcript or created manually.
/// Links to a Project via relationship and optionally to a MeetingTranscript via UUID.
@Model
final class WorkItem {
    var id: UUID = UUID()
    var title: String = ""
    var body: String = ""

    /// Status: "open", "in_progress", "completed", "dismissed"
    var statusRaw: String = "open"

    /// Relationship to project (same pattern as ProjectTask.project)
    var project: Project? = nil

    /// FK to the MeetingTranscript that produced this item (not a relationship — lightweight)
    var transcriptID: UUID? = nil

    /// Who is responsible for this item
    var assignee: String = ""

    /// Estimated effort in minutes
    var estimatedMinutes: Int = 0

    /// JSON-encoded [String] array of tags
    var tagsData: Data? = nil

    /// Whether this item can be auto-executed by an agent overnight
    var isAutoExecute: Bool = false

    /// Shell command to run when auto-executing this item overnight.
    /// Only used when isAutoExecute is true.
    var commandTemplate: String = ""

    /// Linked ProjectTask ID if this item was converted to a task
    var linkedTaskID: UUID? = nil

    /// JSON-encoded [String] array of dependency UUIDs (items that must complete first)
    var dependencyIDsData: Data? = nil

    /// LLM's raw suggested project name (before fuzzy matching)
    var suggestedProjectName: String = ""

    /// LLM's confidence in the extraction (0.0 - 1.0)
    var confidence: Double = 0.0

    var createdAt: Date = Date()
    var completedAt: Date? = nil

    // MARK: - Computed

    var status: WorkItemStatus {
        get { WorkItemStatus(rawValue: statusRaw) ?? .open }
        set { statusRaw = newValue.rawValue }
    }

    var tags: [String] {
        get {
            guard let data = tagsData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }
        set {
            tagsData = try? JSONEncoder().encode(newValue)
        }
    }

    var dependencyIDs: [UUID] {
        get {
            guard let data = dependencyIDsData else { return [] }
            return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
        }
        set {
            dependencyIDsData = try? JSONEncoder().encode(newValue)
        }
    }

    var isOpen: Bool { status == .open || status == .inProgress }
    var hasLinkedTask: Bool { linkedTaskID != nil }
    var hasProject: Bool { project != nil }

    // MARK: - Init

    init() {
        self.id = UUID()
        self.createdAt = Date()
    }

    init(title: String, transcriptID: UUID? = nil) {
        self.id = UUID()
        self.title = title
        self.transcriptID = transcriptID
        self.createdAt = Date()
    }
}
