import Foundation
import os

/// Detects gaps in council expertise and discovers new specialist personalities via LLM.
///
/// Triggers when council decisions score poorly (< 5.0) or when humans repeatedly
/// override decisions in the same domain (3+ overrides in 7 days). Runs a 5-stage
/// pipeline: gap detection, candidate generation, benchmark, scoring, registry addition.
@Observable
final class PersonalityDiscovery: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "PersonalityDiscovery")
    private let registry: PersonalityRegistry
    private(set) var isRunning = false
    private let budgetLimitCents = 50

    // LLM access — owns references directly (CouncilOrchestrator may not exist yet)
    var ollamaService: OllamaService?
    var fallbackExecutor: FallbackChainExecutor?

    init(registry: PersonalityRegistry) {
        self.registry = registry
    }

    // MARK: - Trigger Check

    /// Returns true if the decision's final score indicates a gap in expertise.
    static func shouldTrigger(decision: CouncilDecision) -> Bool {
        decision.finalScore < 5.0
    }

    /// Returns true if there are 3+ human overrides in the given domain within the last N days.
    static func shouldTriggerFromOverrides(decisions: [CouncilDecision], domain: String, days: Int = 7) -> Bool {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let recentOverrides = decisions.filter {
            $0.humanOverride != nil
                && $0.timestamp > cutoff
                && $0.question.lowercased().contains(domain.lowercased())
        }
        return recentOverrides.count >= 3
    }

    // MARK: - Gap Description

    /// Generates a human-readable description of the missing expertise area.
    static func generateGapDescription(taskDescription: String, existingCategories: Set<PersonalityCategory>) -> String {
        "Missing expertise for: \(taskDescription). Current categories cover: \(existingCategories.map(\.label).joined(separator: ", "))"
    }

    // MARK: - Discovery Pipeline

    /// Run the full 5-stage discovery pipeline. Returns the new personality if one passes benchmarking.
    ///
    /// Stages:
    /// 1. Gap detection — ask LLM what expertise is missing
    /// 2. Candidate generation — parse structured JSON personality spec
    /// 3. Benchmark — run 3 test prompts with the candidate's system prompt
    /// 4. Scoring — average heuristic scores from benchmark responses
    /// 5. Registry addition — add to registry if score >= 4.0
    func runDiscovery(taskDescription: String) async -> AgentPersonality? {
        guard !isRunning else { return nil }
        guard registry.discoveredPersonalities.count < 10 else {
            logger.info("Discovery skipped: max discovered personalities reached")
            return nil
        }
        isRunning = true
        defer { isRunning = false }

        logger.info("Starting personality discovery for: \(taskDescription)")

        // Stage 1: Gap detection
        let gapPrompt = """
        A team of AI specialists failed to produce good results for this task:
        "\(taskDescription)"

        The current specialists cover these areas:
        \(registry.allPersonalities.map { "- \($0.name): \($0.mission)" }.joined(separator: "\n"))

        What specific expertise is missing? Respond with:
        1. A kebab-case ID for the new specialist (e.g., "sports-nutrition-advisor")
        2. The specialist's name
        3. Their mission (one sentence)
        4. Their thinking style (one sentence)
        5. Their top 3 priorities
        6. Which category fits best: ideation, engineering, research, strategy, quality_control

        Respond in JSON:
        {"id": "...", "name": "...", "mission": "...", "thinking_style": "...", "priorities": ["...", "...", "..."], "category": "..."}
        """

        guard let gapResult = await callLLM(prompt: gapPrompt) else {
            logger.warning("Discovery failed: could not identify gap")
            return nil
        }

        // Stage 2: Parse candidate
        guard let candidate = Self.parseCandidate(from: gapResult) else {
            logger.warning("Discovery failed: could not parse candidate from LLM response")
            return nil
        }

        // Stage 3-4: Benchmark (run 3 test prompts, score heuristically)
        let testPrompts = [
            "Given your expertise, how would you approach: \(taskDescription)",
            "What are the top 3 risks or pitfalls when dealing with \(taskDescription)?",
            "Propose a step-by-step plan for: \(taskDescription)",
        ]

        var totalScore = 0.0
        for testPrompt in testPrompts {
            let fullPrompt = "\(candidate.systemPrompt)\n\n\(testPrompt)"
            if let response = await callLLM(prompt: fullPrompt) {
                let hasStructure = response.contains("1.") || response.contains("- ")
                let lengthScore = min(10.0, Double(response.count) / 100.0)
                let structureBonus = hasStructure ? 2.0 : 0.0
                totalScore += min(10.0, lengthScore + structureBonus)
            }
        }
        let avgScore = totalScore / Double(testPrompts.count)

        // Stage 5: Add to registry if score is acceptable
        guard avgScore >= 4.0 else {
            logger.info("Discovery candidate \(candidate.name) scored too low: \(avgScore)")
            return nil
        }

        var finalCandidate = candidate
        finalCandidate.confidence = min(1.0, avgScore / 10.0)
        registry.addDiscovered(finalCandidate)
        logger.info("Discovered new personality: \(finalCandidate.name) (confidence: \(finalCandidate.confidence))")
        return finalCandidate
    }

    // MARK: - Parsing (static for testability)

    /// Parse a candidate personality from LLM JSON output.
    static func parseCandidate(from output: String) -> AgentPersonality? {
        guard let jsonStart = output.firstIndex(of: "{"),
              let jsonEnd = output.lastIndex(of: "}") else { return nil }
        let jsonStr = String(output[jsonStart...jsonEnd])
        guard let data = jsonStr.data(using: .utf8) else { return nil }

        struct RawCandidate: Decodable {
            let id: String
            let name: String
            let mission: String
            let thinking_style: String // swiftlint:disable:this identifier_name
            let priorities: [String]
            let category: String
        }

        guard let raw = try? JSONDecoder().decode(RawCandidate.self, from: data) else { return nil }
        let cat = PersonalityCategory(rawValue: raw.category) ?? .research

        var p = AgentPersonality.builtIn(
            id: raw.id, name: raw.name, category: cat,
            mission: raw.mission, thinkingStyle: raw.thinking_style,
            priorities: raw.priorities
        )
        p.isBuiltIn = false
        return p
    }

    // MARK: - LLM Helper

    /// Try FallbackChainExecutor first, then OllamaService as fallback.
    private func callLLM(prompt: String) async -> String? {
        // Try cloud/fallback chain first
        if let executor = fallbackExecutor {
            if let result = try? await executor.execute(
                prompt: prompt, stepType: .analysis, preferred: nil,
                label: "personality-discovery", skipQualityGate: true
            ) {
                return result.output
            }
        }
        // Fall back to local Ollama
        if let ollama = ollamaService, ollama.isRunning,
           let model = ollama.installedModels.first {
            if let response = try? await ollama.generate(model: model.name, prompt: prompt) {
                return response.response
            }
        }
        return nil
    }
}
