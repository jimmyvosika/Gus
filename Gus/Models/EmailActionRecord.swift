import Foundation
import SwiftData

@Model
final class EmailActionRecord {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var actionType: String = ""
    var affectedEmailIDsData: String = "[]"
    var originalFolderID: String = ""
    var triggerDescription: String = ""
    var ruleID: UUID? = nil
    var modelID: String = ""
    var summary: String = ""
    var canUndo: Bool = false
    var undoDeadline: Date? = nil
    var undoExecuted: Bool = false
    var folderContext: String = ""
    var accountID: UUID?

    // Rich context — who/what was acted on
    var senderName: String = ""
    var senderAddress: String = ""
    var emailSubject: String = ""
    var emailSnippet: String = ""

    // Routing — how the command was interpreted
    var routingMethod: String = ""      // "skill-router", "llm", "manual", "auto-classify"
    var skillPatternMatched: String = "" // the regex/pattern that matched (if skill router)
    var llmRawOutput: String = ""       // raw LLM JSON output (if LLM path)
    var actorType: String = ""          // user, aiSkill, aiModel, automationEngine
    var routeType: String = ""          // skill, model, rule, manual
    var confidence: Double = 0.0
    var validationSummary: String = ""
    var sourceTag: String = ""

    // Destination — where did the email end up
    var destinationFolder: String = ""

    // Threat context — if threat classification was involved
    var threatCategory: String = ""     // safe, bulk, spam, suspicious, phishing, high_risk
    var riskScore: Int = 0
    var gusCategory: String = ""        // inbox, newsletters, orders, junk, phishing, etc.
    var autonomyTier: String = ""       // suggest, autoAct, fullyAutonomous

    // Outcome
    var succeeded: Bool = true
    var errorDetail: String = ""

    init() {}

    var affectedEmailIDs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: Data(affectedEmailIDsData.utf8))) ?? [] }
        set { affectedEmailIDsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }

    /// Formatted string for clipboard export
    var exportString: String {
        var lines: [String] = []
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        lines.append("[\(df.string(from: timestamp))] \(actionType.uppercased())")
        if !senderName.isEmpty || !senderAddress.isEmpty {
            let sender = senderName.isEmpty ? senderAddress : "\(senderName) <\(senderAddress)>"
            lines.append("  From: \(sender)")
        }
        if !emailSubject.isEmpty {
            lines.append("  Subject: \(emailSubject)")
        }
        if !emailSnippet.isEmpty {
            lines.append("  Preview: \(emailSnippet)")
        }
        if !triggerDescription.isEmpty {
            lines.append("  Command: \"\(triggerDescription)\"")
        }
        if !routingMethod.isEmpty {
            var routing = "  Routing: \(routingMethod)"
            if !skillPatternMatched.isEmpty { routing += " (pattern: \(skillPatternMatched))" }
            lines.append(routing)
        }
        if !destinationFolder.isEmpty {
            lines.append("  Destination: \(destinationFolder)")
        }
        if !threatCategory.isEmpty {
            lines.append("  Threat: \(threatCategory) (risk: \(riskScore))")
        }
        if !gusCategory.isEmpty {
            lines.append("  GUS Category: \(gusCategory)")
        }
        if !autonomyTier.isEmpty {
            lines.append("  Autonomy: \(autonomyTier)")
        }
        if !summary.isEmpty {
            lines.append("  Result: \(summary)")
        }
        if !succeeded {
            lines.append("  ERROR: \(errorDetail)")
        }
        if !modelID.isEmpty {
            lines.append("  Model: \(modelID)")
        }
        lines.append("  Affected: \(affectedEmailIDs.count) email(s)")
        if undoExecuted {
            lines.append("  [UNDONE]")
        }
        return lines.joined(separator: "\n")
    }
}
