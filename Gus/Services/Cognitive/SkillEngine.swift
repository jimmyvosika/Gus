import Foundation
import OSLog

/// Thin adapter wrapping EmailSkillRouter for the cognitive layer.
/// Provides typed SkillDefinition interface.
@MainActor
final class SkillEngine: @unchecked Sendable {
    private let skillRouter: EmailSkillRouter
    private let logger = Logger(subsystem: "com.gus", category: "SkillEngine")
    
    init(skillRouter: EmailSkillRouter) {
        self.skillRouter = skillRouter
    }
    
    /// Try to match a command against known skills.
    /// Returns a SkillDefinition if matched, nil if LLM should handle it.
    func tryMatch(
        command: String,
        selectedEmailID: String?,
        visibleEmailIDs: [String]
    ) -> SkillDefinition? {
        guard let result = skillRouter.routeWithDetails(
            command: command,
            selectedEmailID: selectedEmailID,
            visibleEmailIDs: visibleEmailIDs
        ) else {
            return nil
        }
        
        return SkillDefinition(
            id: UUID().uuidString,
            pattern: result.matchedPattern,
            intents: result.intents,
            source: result.source == .builtIn ? .builtIn : .learned,
            confidence: 1.0,
            hitCount: 0  // Would need to track this separately
        )
    }
    
    /// Learn a new skill from a successful interpretation.
    func learn(command: String, intents: [EmailCommandIntent]) {
        skillRouter.learn(command: command, intents: intents)
    }
}
