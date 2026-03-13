import Foundation

/// Structured output from the task intake process.
///
/// Captures scope, deliverables, success criteria, and technical decisions
/// derived from the user's task description, project context, and Q&A answers.
/// Stored on `ProjectTask.taskSpecData` as JSON-encoded Data.
struct TaskSpec: Codable, Sendable, Equatable {
    /// How big this task is — quick (5min), overnight (4hr), or multi-day
    var scope: TaskScope

    /// Estimated time to complete in minutes
    var estimatedMinutes: Int

    /// What the system will produce
    /// e.g., ["Landing page HTML/CSS", "Contact form", "Responsive mobile layout"]
    var deliverables: [String]

    /// How we know the task is done — measurable acceptance criteria
    /// e.g., ["Page loads under 2s", "Form submits to email", "Works on mobile"]
    var successCriteria: [String]

    /// Key technical choices made during intake
    /// e.g., ["framework": "Next.js", "database": "SQLite", "hosting": "Vercel"]
    var techDecisions: [String: String]

    /// Summary of what the system learned from scanning the project
    var contextSummary: String

    /// User preferences extracted from Q&A
    /// e.g., ["style": "minimal", "audience": "developers", "tone": "professional"]
    var userPreferences: [String: String]

    // MARK: - Defaults

    init(
        scope: TaskScope = .overnight,
        estimatedMinutes: Int = 240,
        deliverables: [String] = [],
        successCriteria: [String] = [],
        techDecisions: [String: String] = [:],
        contextSummary: String = "",
        userPreferences: [String: String] = [:]
    ) {
        self.scope = scope
        self.estimatedMinutes = estimatedMinutes
        self.deliverables = deliverables
        self.successCriteria = successCriteria
        self.techDecisions = techDecisions
        self.contextSummary = contextSummary
        self.userPreferences = userPreferences
    }
}
