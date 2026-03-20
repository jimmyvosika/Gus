import Foundation

/// Thin adapter for building standardized cognitive context.
/// Email-focused for v1.
struct ContextBuilder {
    /// Build cognitive context from email command context.
    static func buildFromEmail(
        folderName: String,
        folderEmailCount: Int,
        selectedEmailID: String?,
        selectedEmailSender: String?,
        selectedEmailSubject: String?,
        visibleEmails: [EmailSummaryItem],
        recentLedgerEntries: [EmailActionRecord],
        accountID: UUID?,
        accountDisplayName: String?
    ) -> CognitiveContext {
        let visibleIDs = visibleEmails.map(\.id)
        let recentActions = recentLedgerEntries.prefix(5).map { $0.summary }
        
        return CognitiveContext(
            folderName: folderName,
            folderEmailCount: folderEmailCount,
            selectedEmailID: selectedEmailID,
            selectedEmailSender: selectedEmailSender,
            selectedEmailSubject: selectedEmailSubject,
            visibleEmailIDs: visibleIDs,
            recentActions: recentActions,
            accountID: accountID,
            accountDisplayName: accountDisplayName,
            projectID: nil,
            taskHistory: nil
        )
    }
}
