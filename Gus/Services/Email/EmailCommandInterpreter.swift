// Gus/Services/Email/EmailCommandInterpreter.swift
import Foundation
import OSLog

final class EmailCommandInterpreter: @unchecked Sendable {
    private let ollamaService: OllamaService
    private let logger = Logger(subsystem: "com.gus", category: "EmailCommandInterpreter")

    init(ollamaService: OllamaService) {
        self.ollamaService = ollamaService
    }

    // MARK: - Interpret

    func interpret(command: String, context: EmailCommandContext, modelID: String) async -> [EmailCommandIntent] {
        let system = Self.buildSystemPrompt(context: context)
        return await interpretWithSystemPrompt(command: command, systemPrompt: system, modelID: modelID)
    }

    func interpretWithSystemPrompt(command: String, systemPrompt: String, modelID: String) async -> [EmailCommandIntent] {
        let system = systemPrompt
        do {
            let result = try await ollamaService.generate(
                model: modelID,
                prompt: command,
                system: system,
                temperature: 0.0,
                maxTokens: 512
            )
            logger.info("Interpreter: raw LLM output [\(modelID)]: \(result.response)")
            let intents = Self.parseIntents(from: result.response)
            logger.info("Interpreter: parsed \(intents.count) intent(s) from command")
            for (idx, intent) in intents.enumerated() {
                logger.info("  Intent[\(idx)]: \(String(describing: intent))")
            }
            return intents
        } catch {
            logger.error("Interpreter: OllamaService error — \(error.localizedDescription)")
            let desc = error.localizedDescription
            let message: String
            if desc.contains("not found") {
                message = "Model '\(modelID)' not found. Check Settings → Local Models."
            } else {
                message = "I couldn't reach the local model. Is Ollama running?"
            }
            return [.clarify(question: message, options: [])]
        }
    }

    // MARK: - Static helpers (testable without OllamaService)

    static func buildSystemPrompt(context: EmailCommandContext) -> String {
        var lines = [String]()
        lines.append("You are an email assistant embedded in a macOS app called GUS.")
        lines.append("The user is currently viewing folder: \(context.folderName) (\(context.folderEmailCount) messages).")
        if let sender = context.selectedEmailSender, let subject = context.selectedEmailSubject {
            lines.append("Selected email: from \(sender), subject: \(subject).")
        }
        if !context.visibleEmails.isEmpty {
            lines.append("Visible emails (id | sender | subject):")
            for email in context.visibleEmails.prefix(20) {
                lines.append("  \(email.id) | \(email.sender) | \(email.subject)")
            }
        }
        if !context.recentLedgerEntries.isEmpty {
            lines.append("Recent actions taken:")
            for entry in context.recentLedgerEntries {
                lines.append("  - \(entry.summary) (\"\(entry.triggerDescription)\")")
            }
        }
        lines.append("")
        lines.append("Respond ONLY with a JSON array of intent objects. No prose. No markdown fences.")
        lines.append("Available intents:")
        lines.append("""
        {"intent":"bulkAction","emailIDs":["id1"],"action":"moveToFolder","folder":"Archive","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"delete","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"permanentDelete","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"archive","excludeIDs":[]}
        {"intent":"bulkAction","emailIDs":["id1"],"action":"markRead","excludeIDs":[]}
        {"intent":"unsubscribe","emailIDs":["id1"]}
        {"intent":"createRule","fromPattern":"%amazon%","senderDomain":"amazon.com","subjectPattern":"%sign in%","action":"move","targetLabel":"Junk","description":"..."}
        {"intent":"search","query":"email from Emily with attachments"}
        {"intent":"historyQuery","filter":"amazon sign-in"}
        {"intent":"createTask","emailID":"id1","suggestedTitle":"Review Q1 documents"}
        {"intent":"keepEmail","emailID":"id1","preference":"alwaysInbox"}
        {"intent":"keepEmail","emailID":"id1","preference":"summarizeIfRelevant"}
        {"intent":"keepEmail","emailID":"id1","preference":"moveToFolder","folder":"Newsletters"}
        {"intent":"clarify","question":"...","options":["option1","option2"]}
        """)
        lines.append("Use emailIDs:[] to mean all visible emails in the current folder.")
        return lines.joined(separator: "\n")
    }

    static func parseIntents(from raw: String) -> [EmailCommandIntent] {
        let parseLogger = Logger(subsystem: "com.gus", category: "IntentParser")

        // Strip markdown fences
        var cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // If the LLM returned a single object (not wrapped in array), wrap it
        if cleaned.hasPrefix("{") && !cleaned.hasPrefix("[") {
            cleaned = "[\(cleaned)]"
        }

        guard let data = cleaned.data(using: .utf8) else {
            parseLogger.error("parseIntents: Failed to convert cleaned output to UTF-8 data")
            return [.clarify(question: "I didn't understand that — could you rephrase?", options: [])]
        }

        // Try parsing as JSON array
        if let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !array.isEmpty {
            // Success — continue with parsing below
            var results = [EmailCommandIntent]()
            for obj in array {
                if let intent = parseIntentObject(obj) {
                    results.append(intent)
                } else {
                    parseLogger.warning("parseIntents: Failed to parse intent object: \(obj)")
                }
            }
            return results.isEmpty
                ? [.clarify(question: "I didn't understand that — could you rephrase?", options: [])]
                : results
        }

        // JSON parse failed — log the raw output for debugging
        parseLogger.error("parseIntents: JSON parse failed. Cleaned output: \(cleaned.prefix(500))")

        // Last resort: try to extract JSON from prose (LLM sometimes wraps JSON in explanation)
        if let bracketStart = cleaned.firstIndex(of: "["),
           let bracketEnd = cleaned.lastIndex(of: "]") {
            let jsonSlice = String(cleaned[bracketStart...bracketEnd])
            if let sliceData = jsonSlice.data(using: .utf8),
               let array = try? JSONSerialization.jsonObject(with: sliceData) as? [[String: Any]],
               !array.isEmpty {
                parseLogger.info("parseIntents: Recovered JSON from prose wrapper")
                var results = [EmailCommandIntent]()
                for obj in array {
                    if let intent = parseIntentObject(obj) {
                        results.append(intent)
                    }
                }
                if !results.isEmpty { return results }
            }
        }

        return [.clarify(question: "I didn't understand that — could you rephrase?", options: [])]
    }

    private static func parseIntentObject(_ obj: [String: Any]) -> EmailCommandIntent? {
        guard let type = obj["intent"] as? String else { return nil }
        switch type {
        case "bulkAction":
            let emailIDs = obj["emailIDs"] as? [String] ?? []
            let excludeIDs = obj["excludeIDs"] as? [String] ?? []
            let action: BulkEmailAction
            switch obj["action"] as? String {
            case "moveToFolder":
                let folder = obj["folder"] as? String ?? "Archive"
                action = .moveToFolder(name: folder)
            case "delete": action = .delete
            case "permanentDelete": action = .permanentDelete
            case "archive": action = .archive
            case "markRead": action = .markRead
            default:
                return .clarify(
                    question: "I couldn't understand which bulk action to run. Please specify archive, delete, mark read, or move to folder.",
                    options: ["archive selected", "delete selected", "mark selected read"]
                )
            }
            return .bulkAction(emailIDs: emailIDs, action: action, excludeIDs: excludeIDs)
        case "unsubscribe":
            let ids = obj["emailIDs"] as? [String] ?? []
            return .unsubscribe(emailIDs: ids)
        case "createRule":
            let actionString = obj["action"] as? String ?? ""
            let spec = EmailRuleSpec(
                fromPattern: obj["fromPattern"] as? String,
                senderDomain: obj["senderDomain"] as? String,
                subjectPattern: obj["subjectPattern"] as? String,
                actionType: EmailFilterAction(rawValue: actionString) ?? .archive,
                targetLabel: obj["targetLabel"] as? String ?? "",
                humanDescription: obj["description"] as? String ?? ""
            )
            return .createRule(spec: spec)
        case "search":
            let q = obj["query"] as? String ?? ""
            return .search(naturalLanguageQuery: q)
        case "historyQuery":
            let f = obj["filter"] as? String ?? ""
            return .historyQuery(filter: f)
        case "createTask":
            let id = obj["emailID"] as? String ?? ""
            let title = obj["suggestedTitle"] as? String ?? ""
            return .createTask(emailID: id, suggestedTitle: title)
        case "keepEmail":
            let id = obj["emailID"] as? String ?? ""
            let pref: KeepPreference
            switch obj["preference"] as? String {
            case "alwaysInbox": pref = .alwaysInbox
            case "summarizeIfRelevant": pref = .summarizeIfRelevant
            case "moveToFolder":
                let folder = obj["folder"] as? String ?? "Archive"
                pref = .moveToFolder(name: folder)
            default: pref = .alwaysInbox
            }
            return .keepEmail(emailID: id, preference: pref)
        case "clarify":
            let q = obj["question"] as? String ?? ""
            let opts = obj["options"] as? [String] ?? []
            return .clarify(question: q, options: opts)
        default:
            return nil
        }
    }
}
