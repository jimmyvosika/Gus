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
    var sourceTag: String = ""
}

enum EmailExecutionActorType: String, Sendable {
    case user
    case ui
    case aiSkill
    case aiModel
    case automationEngine
}

enum EmailExecutionRouteType: String, Sendable {
    case skill
    case model
    case rule
    case manual
}

enum EmailAttributionSource: String, Sendable {
    case user
    case ai
    case automation
    case syncPolicy
    case unknown
}

struct EmailActionAttribution: Sendable {
    let source: EmailAttributionSource
    let sourceLabel: String
    let sourceIcon: String
    let routeLabel: String
}

enum EmailAttributionMapper {
    static func confidenceBand(for value: Double) -> String {
        if value < 0.45 { return "Low" }
        if value < 0.75 { return "Medium" }
        return "High"
    }

    static func attribution(
        actorType: String,
        routeType: String,
        sourceTag: String,
        routingMethod: String
    ) -> EmailActionAttribution {
        let normalizedActor = actorType.lowercased()
        let normalizedRoute = routeType.lowercased()
        let normalizedTag = sourceTag.lowercased()
        let normalizedRouting = routingMethod.lowercased()

        let source: EmailAttributionSource
        if normalizedTag.hasPrefix("delta_sync_") || normalizedTag.hasPrefix("pending_action_replay") {
            source = .syncPolicy
        } else if normalizedActor == "automationengine" || normalizedRoute == "rule" {
            source = .automation
        } else if normalizedActor == "aiskill" || normalizedActor == "aimodel" || normalizedRoute == "skill" || normalizedRoute == "model" || normalizedRouting.contains("llm") || normalizedRouting.contains("skill") {
            source = .ai
        } else if normalizedActor == "user" || normalizedActor == "ui" || normalizedRoute == "manual" {
            source = .user
        } else {
            source = .unknown
        }

        let routeLabel: String
        switch normalizedRoute {
        case "skill":
            routeLabel = "Skill route"
        case "model":
            routeLabel = "Model route"
        case "rule":
            routeLabel = "Rule route"
        case "manual":
            routeLabel = "Manual"
        default:
            routeLabel = normalizedRouting.isEmpty ? "Unknown route" : normalizedRouting
        }

        switch source {
        case .user:
            return EmailActionAttribution(source: .user, sourceLabel: "User", sourceIcon: "person.fill", routeLabel: routeLabel)
        case .ai:
            return EmailActionAttribution(source: .ai, sourceLabel: "AI", sourceIcon: "sparkles", routeLabel: routeLabel)
        case .automation:
            return EmailActionAttribution(source: .automation, sourceLabel: "Automation", sourceIcon: "bolt.fill", routeLabel: routeLabel)
        case .syncPolicy:
            return EmailActionAttribution(source: .syncPolicy, sourceLabel: "Sync policy", sourceIcon: "arrow.triangle.2.circlepath", routeLabel: routeLabel)
        case .unknown:
            return EmailActionAttribution(source: .unknown, sourceLabel: "Unknown", sourceIcon: "questionmark.circle", routeLabel: routeLabel)
        }
    }
}
