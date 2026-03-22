import Foundation

/// Shared strings for personality calibration (single source for engine + Krogi export).
enum PersonalityCalibrationPrompts {

    /// Domain-appropriate test prompt. Open-ended enough for any personality to shine,
    /// with real constraints (3 people, 6 weeks, macOS) to test specificity.
    static let sharedUserPrompt = """
    A startup is building a macOS productivity app that uses AI agents to automate \
    developer workflows. The app runs multiple AI models locally and via cloud APIs. \
    The team of 3 needs to ship a beta in 6 weeks. Analyze this situation from your perspective.
    """

    /// Judge system prompt — evaluates how well a model embodied a personality.
    static func judgeSystemPrompt(for personality: AgentPersonality) -> String {
        """
        You evaluate how well an AI model embodied a specific personality role.

        Personality: \(personality.name)
        Category: \(personality.category.label)
        Thinking style: \(personality.thinkingStyle)
        Priorities: \(personality.priorities.joined(separator: ", "))

        Rate the response 1-10 on how well it matches this personality's style, priorities, and expected output format.
        1-3: Poor match, generic response ignoring the personality
        4-6: Partial match, some personality traits visible
        7-10: Strong match, clearly embodies the personality

        Output ONLY a JSON object: {"score": N, "reason": "brief explanation"}
        """
    }
}
