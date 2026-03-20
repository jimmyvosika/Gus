// Gus/Services/Email/EmailSkillRouter.swift
import Foundation
import OSLog

/// Fast-path pattern matcher for common email commands.
///
/// Before hitting the LLM, the router checks incoming commands against a list of
/// "skills" — regex patterns mapped to intent templates. Built-in skills cover
/// frequent phrases like "mark as junk", "archive this", "unsubscribe".
///
/// **Learning loop:** When the LLM successfully interprets a command and the user
/// doesn't undo it, the router records it as a new learned skill. Next time a
/// similar phrase is used, it resolves instantly without the LLM.
///
/// Skills are stored as JSON at `~/.gus/email-skills.json` and loaded at init.
@MainActor
final class EmailSkillRouter {
    private static let schemaVersion = 2

    // MARK: - Types

    struct Skill: Codable, Identifiable {
        let id: UUID
        let pattern: String          // Regex pattern (case-insensitive)
        let intents: [IntentTemplate] // What to produce
        let source: SkillSource
        var hitCount: Int = 0
        let createdAt: Date
    }

    enum SkillSource: String, Codable {
        case builtIn   // Hardcoded, never deleted
        case learned   // Created from successful LLM interpretations
    }

    struct IntentTemplate: Codable, Equatable {
        let type: String       // "archive", "delete", "markJunk", "unsubscribe", "markRead", "moveToFolder"
        let target: String     // "selected", "all"
        let folder: String?    // For moveToFolder
    }

    private struct SkillStore: Codable {
        let schemaVersion: Int
        let skills: [Skill]
    }

    // MARK: - State

    private(set) var skills: [Skill] = []
    private let logger = Logger(subsystem: "com.gus", category: "EmailSkillRouter")
    private let skillsFileURL: URL

    // MARK: - Init

    init(skillsFileURL: URL? = nil) {
        if let skillsFileURL {
            self.skillsFileURL = skillsFileURL
            let parent = skillsFileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        } else {
            let gusDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gus")
            try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
            self.skillsFileURL = gusDir.appendingPathComponent("email-skills.json")
        }

        loadSkills()
        seedBuiltInSkills()
    }

    struct RouteResult {
        let intents: [EmailCommandIntent]
        let matchedPattern: String
        let source: SkillSource
    }

    // MARK: - Route

    /// Try to match the command against known skills. Returns intents if matched, nil if the LLM should handle it.
    func routeWithDetails(command: String, selectedEmailID: String?, visibleEmailIDs: [String]) -> RouteResult? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count <= 50 else { return nil }

        for i in skills.indices {
            guard let regex = try? NSRegularExpression(pattern: skills[i].pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            guard regex.firstMatch(in: trimmed, range: range) != nil else { continue }

            let intents = skills[i].intents.compactMap { template -> EmailCommandIntent? in
                resolveTemplate(template, selectedEmailID: selectedEmailID, visibleEmailIDs: visibleEmailIDs)
            }
            guard !intents.isEmpty else { continue }

            skills[i].hitCount += 1
            saveSkills()

            let matchedPattern = self.skills[i].pattern
            let matchedHits = self.skills[i].hitCount
            let source = self.skills[i].source
            logger.info("Skill router matched: '\(matchedPattern)' (hits: \(matchedHits))")
            return RouteResult(intents: intents, matchedPattern: matchedPattern, source: source)
        }
        return nil
    }

    /// Convenience: returns just intents (backward compat)
    func route(command: String, selectedEmailID: String?, visibleEmailIDs: [String]) -> [EmailCommandIntent]? {
        routeWithDetails(command: command, selectedEmailID: selectedEmailID, visibleEmailIDs: visibleEmailIDs)?.intents
    }

    // MARK: - Learning

    /// Record a successful LLM interpretation as a new skill for future fast-path routing.
    /// Called after execution completes and the user doesn't undo within a few seconds.
    func learn(command: String, intents: [EmailCommandIntent]) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Don't learn very short or very long commands (likely too specific or too vague)
        guard trimmed.count >= 4, trimmed.count <= 80 else { return }

        // Don't learn if it already matches an existing skill
        if route(command: command, selectedEmailID: "probe", visibleEmailIDs: ["probe"]) != nil { return }

        // Build templates from the intents
        let templates = normalizeTemplates(intents.compactMap { intentToTemplate($0) })
        guard !templates.isEmpty else { return }

        // Create a regex that matches the exact phrase (escaped) or close variants
        let escaped = NSRegularExpression.escapedPattern(for: trimmed)
        let pattern = "^\\s*\(escaped)\\s*$"
        if skills.contains(where: { $0.pattern == pattern && $0.intents == templates }) {
            return
        }
        let skill = Skill(
            id: UUID(),
            pattern: pattern,
            intents: templates,
            source: .learned,
            hitCount: 0,
            createdAt: Date()
        )

        skills.append(skill)
        saveSkills()
        logger.info("Learned new skill from command: '\(trimmed)' → \(templates.count) template(s)")
    }

    // MARK: - Persistence

    private func loadSkills() {
        guard FileManager.default.fileExists(atPath: skillsFileURL.path) else { return }
        do {
            let data = try Data(contentsOf: skillsFileURL)
            if let store = try? JSONDecoder().decode(SkillStore.self, from: data) {
                skills = store.skills
                logger.info("Loaded \(store.skills.count) email skill(s) from schema v\(store.schemaVersion)")
            } else {
                let loaded = try JSONDecoder().decode([Skill].self, from: data)
                skills = loaded
                logger.info("Loaded \(loaded.count) email skill(s) from legacy schema")
            }
        } catch {
            logger.warning("Failed to load email skills: \(error.localizedDescription)")
        }
    }

    private func saveSkills() {
        do {
            let data = try JSONEncoder().encode(SkillStore(schemaVersion: Self.schemaVersion, skills: skills))
            try data.write(to: skillsFileURL, options: .atomic)
        } catch {
            logger.warning("Failed to save email skills: \(error.localizedDescription)")
        }
    }

    private func seedBuiltInSkills() {
        // Remove all old built-in skills and re-seed (patterns may have changed)
        skills.removeAll { $0.source == .builtIn }
        let builtInIDs = Set<String>() // Always seed all — we just cleared them

        // IMPORTANT: All patterns MUST be anchored with ^ and $ to prevent
        // matching natural language sentences that happen to contain keywords.
        // e.g. "this is certainly not junk" must NOT match the junk pattern.
        //
        // Connectors: "and", "&", "+", "in", ",", "then", "also", "/"
        let conn = "(and|&|\\+|,|then|also|/|in|\\.)\\s*"

        let defaults: [(String, [IntentTemplate])] = [
            // Junk / spam — anchored: "junk", "mark junk", "mark as junk", "send to junk", "move to junk"
            ("^(mark\\s*(it\\s+|this\\s+)?(as\\s+)?|send\\s+(it\\s+)?to\\s+|move\\s+(it\\s+)?to\\s+)?junk(\\s+mail)?\\.?$", [IntentTemplate(type: "markJunk", target: "selected", folder: nil)]),
            ("^(mark\\s*(it\\s+|this\\s+)?(as\\s+)?|send\\s+(it\\s+)?to\\s+|move\\s+(it\\s+)?to\\s+)?spam\\.?$", [IntentTemplate(type: "markJunk", target: "selected", folder: nil)]),

            // Archive
            ("^archive(\\s+(this|it))?\\.?$", [IntentTemplate(type: "archive", target: "selected", folder: nil)]),
            ("^archive\\s+all\\.?$", [IntentTemplate(type: "archive", target: "all", folder: nil)]),

            // Delete
            ("^delete(\\s+(this|it))?\\.?$", [IntentTemplate(type: "delete", target: "selected", folder: nil)]),
            ("^delete\\s+all\\.?$", [IntentTemplate(type: "delete", target: "all", folder: nil)]),
            ("^trash(\\s+(this|it))?\\.?$", [IntentTemplate(type: "delete", target: "selected", folder: nil)]),

            // Unsubscribe (alone)
            ("^unsub(scribe)?\\.?$", [IntentTemplate(type: "unsubscribe", target: "selected", folder: nil)]),

            // Compound: unsubscribe + junk (either order, many connector words)
            ("^unsub(scribe)?\\s+\(conn)(mark\\s*(it\\s+|this\\s+)?(as\\s+)?)?junk\\.?$", [
                IntentTemplate(type: "unsubscribe", target: "selected", folder: nil),
                IntentTemplate(type: "markJunk", target: "selected", folder: nil),
            ]),
            ("^(mark\\s*(it\\s+|this\\s+)?(as\\s+)?)?junk\\s+\(conn)unsub(scribe)?\\.?$", [
                IntentTemplate(type: "markJunk", target: "selected", folder: nil),
                IntentTemplate(type: "unsubscribe", target: "selected", folder: nil),
            ]),

            // Compound: unsubscribe + spam (either order)
            ("^unsub(scribe)?\\s+\(conn)(mark\\s*(it\\s+|this\\s+)?(as\\s+)?)?spam\\.?$", [
                IntentTemplate(type: "unsubscribe", target: "selected", folder: nil),
                IntentTemplate(type: "markJunk", target: "selected", folder: nil),
            ]),

            // Compound: unsubscribe + archive
            ("^unsub(scribe)?\\s+\(conn)archive\\.?$", [
                IntentTemplate(type: "unsubscribe", target: "selected", folder: nil),
                IntentTemplate(type: "archive", target: "selected", folder: nil),
            ]),

            // Compound: unsubscribe + delete
            ("^unsub(scribe)?\\s+\(conn)delete\\.?$", [
                IntentTemplate(type: "unsubscribe", target: "selected", folder: nil),
                IntentTemplate(type: "delete", target: "selected", folder: nil),
            ]),

            // Compound: junk + unsubscribe + block (kitchen sink)
            ("^(junk|spam)\\s+\(conn)unsub(scribe)?\\s+\(conn)block\\.?$", [
                IntentTemplate(type: "markJunk", target: "selected", folder: nil),
                IntentTemplate(type: "unsubscribe", target: "selected", folder: nil),
                IntentTemplate(type: "block", target: "selected", folder: nil),
            ]),

            // Mark read
            ("^mark\\s*(it\\s+|this\\s+)?(as\\s+)?read\\.?$", [IntentTemplate(type: "markRead", target: "selected", folder: nil)]),
            ("^read$", [IntentTemplate(type: "markRead", target: "selected", folder: nil)]),

            // Not junk / block / star mapped to deterministic actions currently available.
            ("^not\\s+junk\\.?$", [IntentTemplate(type: "moveToFolder", target: "selected", folder: "inbox")]),
            ("^block(\\s+(this\\s+)?sender)?\\.?$", [IntentTemplate(type: "markJunk", target: "selected", folder: nil)]),
            ("^(star|flag)(\\s+(this|it))?\\.?$", [IntentTemplate(type: "markRead", target: "selected", folder: nil)]),
        ]

        for (pattern, templates) in defaults {
            guard !builtInIDs.contains(pattern) else { continue }
            skills.append(Skill(
                id: UUID(),
                pattern: pattern,
                intents: templates,
                source: .builtIn,
                hitCount: 0,
                createdAt: Date()
            ))
        }

        saveSkills()
    }

    private func normalizeTemplates(_ templates: [IntentTemplate]) -> [IntentTemplate] {
        var seen = Set<String>()
        var normalized: [IntentTemplate] = []
        for template in templates {
            let key = "\(template.type)|\(template.target)|\(template.folder ?? "")"
            if seen.contains(key) { continue }
            seen.insert(key)
            normalized.append(template)
        }
        return normalized
    }

    // MARK: - Template Resolution

    private func resolveTemplate(_ template: IntentTemplate, selectedEmailID: String?, visibleEmailIDs: [String]) -> EmailCommandIntent? {
        let targets: [String]
        switch template.target {
        case "all":
            targets = visibleEmailIDs
        default: // "selected"
            if let sel = selectedEmailID {
                targets = [sel]
            } else {
                return nil // No email selected
            }
        }

        guard !targets.isEmpty else { return nil }

        switch template.type {
        case "archive":
            return .bulkAction(emailIDs: targets, action: .archive, excludeIDs: [])
        case "delete":
            return .bulkAction(emailIDs: targets, action: .delete, excludeIDs: [])
        case "permanentDelete":
            return .bulkAction(emailIDs: targets, action: .permanentDelete, excludeIDs: [])
        case "markRead":
            return .bulkAction(emailIDs: targets, action: .markRead, excludeIDs: [])
        case "markJunk":
            return .bulkAction(emailIDs: targets, action: .moveToFolder(name: "junkemail"), excludeIDs: [])
        case "unsubscribe":
            return .unsubscribe(emailIDs: targets)
        case "moveToFolder":
            if let folder = template.folder {
                return .bulkAction(emailIDs: targets, action: .moveToFolder(name: folder), excludeIDs: [])
            }
            return nil
        default:
            return nil
        }
    }

    private func intentToTemplate(_ intent: EmailCommandIntent) -> IntentTemplate? {
        switch intent {
        case .bulkAction(_, let action, _):
            switch action {
            case .archive:
                return IntentTemplate(type: "archive", target: "selected", folder: nil)
            case .delete:
                return IntentTemplate(type: "delete", target: "selected", folder: nil)
            case .permanentDelete:
                return IntentTemplate(type: "permanentDelete", target: "selected", folder: nil)
            case .markRead:
                return IntentTemplate(type: "markRead", target: "selected", folder: nil)
            case .moveToFolder(let name):
                if name == "junkemail" {
                    return IntentTemplate(type: "markJunk", target: "selected", folder: nil)
                }
                return IntentTemplate(type: "moveToFolder", target: "selected", folder: name)
            }
        case .unsubscribe:
            return IntentTemplate(type: "unsubscribe", target: "selected", folder: nil)
        default:
            return nil // Can't templatize complex intents (rules, search, etc.)
        }
    }
}
