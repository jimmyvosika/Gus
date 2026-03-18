import Foundation

/// A dual-layer log entry for the task execution activity stream.
///
/// Each entry has a human-friendly `userMessage` shown by default and an
/// optional `devDetail` shown only when the developer toggle is on.
/// Replaces the old `SimulatorLogEntry` with a cleaner user-facing design.
struct ActivityLogEntry: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let category: Category
    let userMessage: String
    let devDetail: String?
    let icon: String
    let accentColorHex: String

    enum Category: String, Sendable, CaseIterable {
        case milestone
        case progress
        case question
        case answer
        case error
        case dev

        var defaultIcon: String {
            switch self {
            case .milestone: "flag.fill"
            case .progress: "circle.lefthalf.filled"
            case .question: "questionmark.circle.fill"
            case .answer: "text.bubble.fill"
            case .error: "exclamationmark.triangle.fill"
            case .dev: "wrench.and.screwdriver"
            }
        }

        var defaultColorHex: String {
            switch self {
            case .milestone: "#2D7FF9"  // blue
            case .progress: "#29C07F"   // green
            case .question: "#F6B73C"   // amber
            case .answer: "#8B6CFF"     // violet
            case .error: "#E44B4B"      // red
            case .dev: "#888888"        // grey
            }
        }
    }

    init(
        category: Category,
        userMessage: String,
        devDetail: String? = nil,
        icon: String? = nil,
        accentColorHex: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = UUID()
        self.timestamp = timestamp
        self.category = category
        self.userMessage = userMessage
        self.devDetail = devDetail
        self.icon = icon ?? category.defaultIcon
        self.accentColorHex = accentColorHex ?? category.defaultColorHex
    }
}
