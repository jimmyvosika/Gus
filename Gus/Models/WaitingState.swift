import Foundation

enum WaitingState: Codable, Sendable, Equatable {
    case waitingOnHuman(name: String, emailAddress: String?)
    case waitingOnExternal(description: String, emailAddress: String?, emailThreadID: String?)
    case waitingOnTask(taskID: UUID, taskTitle: String)
    case waitingOnSchedule(date: Date, reason: String)

    /// Human-readable description for audit trail and UI display.
    var displayDescription: String {
        switch self {
        case .waitingOnHuman(let name, let email):
            if let email { return "Waiting on \(name) (\(email))" }
            return "Waiting on \(name)"
        case .waitingOnExternal(let desc, let email, _):
            if let email { return "Waiting on external: \(desc) (\(email))" }
            return "Waiting on external: \(desc)"
        case .waitingOnTask(_, let title):
            return "Waiting on task: \(title)"
        case .waitingOnSchedule(let date, let reason):
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            return "Waiting until \(formatter.string(from: date)): \(reason)"
        }
    }

    /// The email address to match for auto-unblock, if any.
    var emailAddress: String? {
        switch self {
        case .waitingOnHuman(_, let email): email
        case .waitingOnExternal(_, let email, _): email
        default: nil
        }
    }

    /// The email thread ID to match for auto-unblock, if any.
    var emailThreadID: String? {
        switch self {
        case .waitingOnExternal(_, _, let threadID): threadID
        default: nil
        }
    }
}
