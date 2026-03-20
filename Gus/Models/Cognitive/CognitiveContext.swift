import Foundation

/// Standardized context for all cognitive model calls.
/// Email-focused for v1, extensible for future task pipeline integration.
struct CognitiveContext: Sendable {
    // Email-specific context
    let folderName: String
    let folderEmailCount: Int
    let selectedEmailID: String?
    let selectedEmailSender: String?
    let selectedEmailSubject: String?
    let visibleEmailIDs: [String]
    let recentActions: [String]  // Recent action summaries
    
    // Account context
    let accountID: UUID?
    let accountDisplayName: String?
    
    // General context (for future task pipeline)
    let projectID: UUID?
    let taskHistory: [String]?
    
    init(
        folderName: String = "Inbox",
        folderEmailCount: Int = 0,
        selectedEmailID: String? = nil,
        selectedEmailSender: String? = nil,
        selectedEmailSubject: String? = nil,
        visibleEmailIDs: [String] = [],
        recentActions: [String] = [],
        accountID: UUID? = nil,
        accountDisplayName: String? = nil,
        projectID: UUID? = nil,
        taskHistory: [String]? = nil
    ) {
        self.folderName = folderName
        self.folderEmailCount = folderEmailCount
        self.selectedEmailID = selectedEmailID
        self.selectedEmailSender = selectedEmailSender
        self.selectedEmailSubject = selectedEmailSubject
        self.visibleEmailIDs = visibleEmailIDs
        self.recentActions = recentActions
        self.accountID = accountID
        self.accountDisplayName = accountDisplayName
        self.projectID = projectID
        self.taskHistory = taskHistory
    }
}
