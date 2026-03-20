import Foundation

/// Typed skill definition for the unified skill engine.
/// Wraps existing EmailSkillRouter patterns with cognitive metadata.
struct SkillDefinition: Sendable {
    let id: String
    let pattern: String
    let intents: [EmailCommandIntent]
    let source: SkillSource
    let confidence: Double
    let hitCount: Int
    
    enum SkillSource: String, Sendable {
        case builtIn
        case learned
        case cognitive  // Future: AI-discovered skills
    }
    
    init(
        id: String,
        pattern: String,
        intents: [EmailCommandIntent],
        source: SkillSource,
        confidence: Double = 1.0,
        hitCount: Int = 0
    ) {
        self.id = id
        self.pattern = pattern
        self.intents = intents
        self.source = source
        self.confidence = confidence
        self.hitCount = hitCount
    }
}
