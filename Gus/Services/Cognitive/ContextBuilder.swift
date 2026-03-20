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
        let visibleSummaries = visibleEmails.prefix(15).map { "\($0.sender): \($0.subject)" }
        let recentActions = recentLedgerEntries.prefix(5).map { $0.summary }
        
        return CognitiveContext(
            folderName: folderName,
            folderEmailCount: folderEmailCount,
            selectedEmailID: selectedEmailID,
            selectedEmailSender: selectedEmailSender,
            selectedEmailSubject: selectedEmailSubject,
            hasSelectedMessage: selectedEmailID != nil,
            visibleEmailIDs: visibleIDs,
            visibleEmailSummaries: visibleSummaries,
            recentActions: recentActions,
            accountID: accountID,
            accountDisplayName: accountDisplayName,
            projectID: nil,
            taskHistory: nil
        )
    }

    /// Build cognitive context for task-intake understanding decisions.
    static func buildFromTaskIntake(
        taskTitle: String,
        projectName: String?,
        taskSpecSummary: String?,
        taskSuccessCriteria: [String],
        recentTaskMessages: [String],
        attachmentSummaries: [String],
        projectIntelSnippets: [String],
        projectID: UUID?
    ) -> CognitiveContext {
        CognitiveContext(
            folderName: "Inbox",
            folderEmailCount: 0,
            selectedEmailID: nil,
            selectedEmailSender: nil,
            selectedEmailSubject: nil,
            hasSelectedMessage: false,
            visibleEmailIDs: [],
            visibleEmailSummaries: [],
            recentActions: [],
            accountID: nil,
            accountDisplayName: nil,
            projectID: projectID,
            taskHistory: nil,
            taskTitle: taskTitle,
            projectName: projectName,
            taskSpecSummary: taskSpecSummary,
            taskSuccessCriteria: taskSuccessCriteria,
            recentTaskMessages: Array(recentTaskMessages.prefix(6)),
            attachmentSummaries: Array(attachmentSummaries.prefix(6)),
            projectIntelSnippets: Array(projectIntelSnippets.prefix(6))
        )
    }

    /// Build cognitive context for task pipeline investigation/decomposition phases.
    /// Grounded in the same information AgentPipeline.buildTaskContext() uses.
    static func buildFromTaskPipeline(
        taskTitle: String,
        projectName: String?,
        projectID: UUID?,
        taskSpecSummary: String?,
        taskSuccessCriteria: [String],
        taskDeliverables: [String],
        taskTechDecisions: [String: String],
        taskUserPreferences: [String: String],
        recentTaskMessages: [String],
        attachmentSummaries: [String],
        projectIntelSnippets: [String]
    ) -> CognitiveContext {
        CognitiveContext(
            folderName: "Inbox",
            folderEmailCount: 0,
            selectedEmailID: nil,
            selectedEmailSender: nil,
            selectedEmailSubject: nil,
            hasSelectedMessage: false,
            visibleEmailIDs: [],
            visibleEmailSummaries: [],
            recentActions: [],
            accountID: nil,
            accountDisplayName: nil,
            projectID: projectID,
            taskHistory: nil,
            taskTitle: taskTitle,
            projectName: projectName,
            taskSpecSummary: taskSpecSummary,
            taskSuccessCriteria: taskSuccessCriteria,
            recentTaskMessages: Array(recentTaskMessages.prefix(6)),
            attachmentSummaries: Array(attachmentSummaries.prefix(6)),
            projectIntelSnippets: Array(projectIntelSnippets.prefix(6))
        )
    }

    /// Build cognitive context for task pipeline step execution.
    /// Minimal step-scoped context for runtime decision alignment.
    static func buildFromStepExecution(
        taskTitle: String,
        projectName: String?,
        projectID: UUID?,
        stepTitle: String,
        stepInstruction: String,
        stepNumber: Int,
        executionType: String,
        previousStepSummaries: [String],
        taskSpecSummary: String?,
        taskSuccessCriteria: [String],
        recentTaskMessages: [String],
        attachmentSummaries: [String],
        projectIntelSnippets: [String]
    ) -> CognitiveContext {
        // Build task history from previous step summaries
        let taskHistory = previousStepSummaries.isEmpty ? nil : previousStepSummaries
        
        return CognitiveContext(
            folderName: "Inbox",
            folderEmailCount: 0,
            selectedEmailID: nil,
            selectedEmailSender: nil,
            selectedEmailSubject: nil,
            hasSelectedMessage: false,
            visibleEmailIDs: [],
            visibleEmailSummaries: [],
            recentActions: [],
            accountID: nil,
            accountDisplayName: nil,
            projectID: projectID,
            taskHistory: taskHistory,
            taskTitle: taskTitle,
            projectName: projectName,
            taskSpecSummary: taskSpecSummary,
            taskSuccessCriteria: taskSuccessCriteria,
            recentTaskMessages: Array(recentTaskMessages.prefix(6)),
            attachmentSummaries: Array(attachmentSummaries.prefix(6)),
            projectIntelSnippets: Array(projectIntelSnippets.prefix(6))
        )
    }
}
