import Foundation

// ⚠️ Named EmailCommandIntent — NOT EmailIntent, which exists in ThreatEnums.swift
// for threat classification. These are entirely different concerns.

enum EmailCommandIntent {
    case bulkAction(emailIDs: [String], action: BulkEmailAction, excludeIDs: [String])
    case unsubscribe(emailIDs: [String])
    case createRule(spec: EmailRuleSpec)
    case search(naturalLanguageQuery: String)
    case historyQuery(filter: String)
    case createTask(emailID: String, suggestedTitle: String)
    case keepEmail(emailID: String, preference: KeepPreference)
    case clarify(question: String, options: [String])
}

enum BulkEmailAction {
    case moveToFolder(name: String)
    case delete
    case permanentDelete
    case archive
    case markRead
}

enum KeepPreference {
    case alwaysInbox
    case summarizeIfRelevant
    case moveToFolder(name: String)
}

struct EmailRuleSpec {
    let fromPattern: String?
    let senderDomain: String?
    let subjectPattern: String?
    let actionType: EmailFilterAction
    let targetLabel: String
    let humanDescription: String
}

struct EmailSummaryItem: Sendable {
    let id: String
    let sender: String
    let subject: String
}

// NOTE: Not Sendable — [EmailActionRecord] holds @MainActor @Model reference types.
struct EmailCommandContext {
    let folderName: String
    let folderEmailCount: Int
    let selectedEmailID: String?
    let selectedEmailSender: String?
    let selectedEmailSubject: String?
    let visibleEmails: [EmailSummaryItem]
    let recentLedgerEntries: [EmailActionRecord]
}

struct EmailCommandResponse {
    let intents: [EmailCommandIntent]
    let summary: String
    let ledgerAnswer: String?
    let ledgerRecordIDs: [UUID]
    let followUpQuestion: String?
}

struct EmailActionResult {
    let actionType: String
    let affectedEmailIDs: [String]
    let originalFolderID: String
    let summary: String
    let canUndo: Bool
    let ruleID: UUID?
    let taskID: UUID?

    // Rich context
    var senderName: String = ""
    var senderAddress: String = ""
    var emailSubject: String = ""
    var emailSnippet: String = ""
    var destinationFolder: String = ""
    var succeeded: Bool = true
    var errorDetail: String = ""
    var accountID: UUID?
    var actorType: EmailExecutionActorType = .user
    var routeType: EmailExecutionRouteType = .manual
    var confidence: Double = 1.0
    var validationSummary: String = ""
}

enum EmailExecutionActorType: String {
    case user
    case aiSkill
    case aiModel
    case automationEngine
}

enum EmailExecutionRouteType: String {
    case skill
    case model
    case rule
    case manual
}
