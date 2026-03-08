import Foundation
import SwiftData

/// A single entry in the "Tonight's Queue" — a task or command that the user
/// has explicitly queued for overnight execution. Unlike auto-execute WorkItems,
/// these are manually curated items the user wants to run tonight.
@Model
final class TonightQueueEntry {
    var id: UUID = UUID()

    /// Optional link to a WorkItem (nil for custom/manual entries)
    var workItemID: UUID? = nil

    /// Human-readable label shown in the queue panel
    var label: String = ""

    /// Shell command or agent prompt to execute
    var command: String = ""

    /// "shell" or "agent" — determines whether WorkbenchManager runs a shell command
    /// or invokes Claude Code CLI
    var executionTypeRaw: String = "shell"

    /// Agent type for agent execution (e.g., "claude-code")
    var agentTypeRaw: String = "claude-code"

    /// Optional project association
    var projectID: UUID? = nil

    /// Working directory for execution
    var workingDirectory: String = ""

    /// Sort order within the queue (lower = runs first)
    var sortOrder: Int = 0

    /// "queued", "running", "completed", "failed", "skipped"
    var statusRaw: String = "queued"

    /// Estimated execution time in minutes (for queue display)
    var estimatedMinutes: Int = 5

    /// Optional WorkbenchSession ID once execution starts
    var sessionID: UUID? = nil

    /// Reason for failure when entry fails before a session is created
    /// (e.g., "Claude CLI not available", "Empty command")
    var failureReason: String = ""

    /// Preferred output format for agent-generated content.
    /// Stored as raw string for SwiftData lightweight migration.
    var outputFormatRaw: String = "markdown"

    /// AI provider for execution (e.g., "claude-code", "openai", "gemini", "grok").
    /// Stored as raw string for SwiftData lightweight migration.
    var providerRaw: String = "claude-code"

    /// User-provided context/notes (output preferences, file type, length, etc.)
    /// Prepended to the agent prompt during execution.
    var notes: String = ""

    var createdAt: Date = Date()

    // MARK: - Computed

    var executionType: TonightExecutionType {
        get { TonightExecutionType(rawValue: executionTypeRaw) ?? .shell }
        set { executionTypeRaw = newValue.rawValue }
    }

    var agentType: AgentType {
        get { AgentType(rawValue: agentTypeRaw) ?? .claudeCode }
        set { agentTypeRaw = newValue.rawValue }
    }

    var outputFormat: OutputFormat {
        get { OutputFormat(rawValue: outputFormatRaw) ?? .markdown }
        set { outputFormatRaw = newValue.rawValue }
    }

    var provider: LLMProvider {
        get { LLMProvider(rawValue: providerRaw) ?? .claudeCode }
        set { providerRaw = newValue.rawValue }
    }

    var status: TonightQueueStatus {
        get { TonightQueueStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }

    var isQueued: Bool { status == .queued }
    var isTerminal: Bool { status == .completed || status == .failed || status == .skipped }

    // MARK: - Init

    init() {
        self.id = UUID()
        self.createdAt = Date()
    }

    /// Convenience init for creating a queue entry from a WorkItem
    convenience init(workItem: WorkItem, executionType: TonightExecutionType = .shell) {
        self.init()
        self.workItemID = workItem.id
        self.label = workItem.title
        self.command = workItem.commandTemplate
        self.executionType = executionType
        self.projectID = workItem.project?.id
        self.workingDirectory = workItem.project?.localFolderPath ?? ""
        self.estimatedMinutes = workItem.estimatedMinutes
    }

    /// Convenience init for a custom command
    convenience init(label: String, command: String, executionType: TonightExecutionType = .shell, workingDirectory: String = "", projectID: UUID? = nil) {
        self.init()
        self.label = label
        self.command = command
        self.executionType = executionType
        self.workingDirectory = workingDirectory
        self.projectID = projectID
    }
}
