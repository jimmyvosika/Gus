import Foundation
import SwiftData

/// Persistent record of a workbench session (tmux or bare Process).
/// Tracks lifecycle, output capture, and project association.
@Model
final class WorkbenchSession {
    var id: UUID = UUID()

    /// Human-readable label for this session
    var label: String = ""

    /// The shell command that was launched
    var command: String = ""

    /// Working directory for the process
    var workingDirectory: String = ""

    /// Associated project ID (optional)
    var projectID: UUID? = nil

    /// Agent that requested this session (AgentType raw value)
    var agentRaw: String = "any"

    /// tmux session name (e.g. "shyftblox-a1b2c3d4")
    var tmuxSessionName: String = ""

    /// Lifecycle state (WorkbenchStatus raw value)
    var statusRaw: String = "creating"

    /// PID of the managed process (0 if not yet started or tmux-managed)
    var pid: Int = 0

    /// Exit code once completed (-1 means not yet exited)
    var exitCode: Int = -1

    /// Path to the output log file: ~/.shyftblox/workbenches/<id>/output.log
    var logFilePath: String = ""

    /// Path to the artifacts directory: ~/.shyftblox/workbenches/<id>/artifacts/
    var artifactsPath: String = ""

    /// Whether this session used tmux isolation (false = bare Process fallback)
    var usedTmux: Bool = false

    /// Total bytes of output captured
    var outputBytes: Int = 0

    var startedAt: Date? = nil
    var stoppedAt: Date? = nil
    var createdAt: Date = Date()

    init() {
        self.id = UUID()
        self.createdAt = Date()
    }

    // MARK: - Computed

    var status: WorkbenchStatus {
        WorkbenchStatus(rawValue: statusRaw) ?? .failed
    }

    var agent: AgentType {
        AgentType(rawValue: agentRaw) ?? .any
    }

    var isActive: Bool {
        status == .running || status == .creating
    }

    var duration: TimeInterval? {
        guard let start = startedAt else { return nil }
        return (stoppedAt ?? Date()).timeIntervalSince(start)
    }

    var durationFormatted: String {
        guard let d = duration else { return "—" }
        let seconds = Int(d)
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        let secs = seconds % 60
        if minutes < 60 { return "\(minutes)m \(secs)s" }
        let hours = minutes / 60
        let mins = minutes % 60
        return "\(hours)h \(mins)m"
    }

    /// Truncated command for display (max 60 chars)
    var commandSummary: String {
        if command.count <= 60 { return command }
        return String(command.prefix(57)) + "..."
    }
}
