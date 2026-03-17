import Foundation
import os

/// Evaluates a step's output using a different model and the verify-phase role's system prompt.
/// Returns a score (0.0–1.0) and textual feedback. The score becomes the step's rawConfidence.
struct RefinementEvaluator: Sendable {
    let roleSystemPrompt: String
    let roleName: String
    let threshold: Double

    private static let logger = Logger(subsystem: "com.gus", category: "RefinementEvaluator")

    struct Evaluation: Sendable {
        let score: Double
        let feedback: String
        let evaluatorModel: String
        let passed: Bool
    }

    init(roleSystemPrompt: String, roleName: String, threshold: Double = 0.7) {
        self.roleSystemPrompt = roleSystemPrompt
        self.roleName = roleName
        self.threshold = threshold
    }

    // MARK: - Evaluate

    /// Evaluate a step's output using a model different from the producer.
    func evaluate(
        stepInstruction: String,
        stepOutput: String,
        producerModelID: String,
        ollamaService: OllamaService?,
        fallbackExecutor: FallbackChainExecutor?
    ) async -> Evaluation {
        let userPrompt = buildEvaluationPrompt(instruction: stepInstruction, output: stepOutput)

        // 1. Try a different local model first (cost-efficient, different model family)
        if let ollama = ollamaService, ollama.isRunning {
            let producerModelName = producerModelID.split(separator: ":").dropFirst().joined(separator: ":")
            let candidates = ollama.installedModels.filter { installed in
                // Exclude the producer model
                installed.name != producerModelName &&
                !installed.name.hasPrefix(producerModelName.split(separator: "-").first.map(String.init) ?? "")
            }
            // Prefer different model family; fall back to any non-producer model
            let evaluatorModel = candidates.first ?? ollama.installedModels.first(where: { $0.name != producerModelName })

            if let model = evaluatorModel {
                do {
                    let response = try await ollama.generate(
                        model: model.name,
                        prompt: userPrompt,
                        system: roleSystemPrompt,
                        temperature: 0.3
                    )
                    let parsed = parseScore(from: response.response)
                    let evaluatorID = "ollama:\(model.name)"
                    Self.logger.info("Refinement evaluation by \(evaluatorID): score=\(parsed.score), passed=\(parsed.score >= self.threshold)")
                    return Evaluation(
                        score: parsed.score,
                        feedback: parsed.feedback,
                        evaluatorModel: evaluatorID,
                        passed: parsed.score >= threshold
                    )
                } catch {
                    Self.logger.warning("Local evaluation failed (\(model.name)): \(error.localizedDescription)")
                    // Fall through to cloud fallback
                }
            }
        }

        // 2. Fall back to cloud via FallbackChainExecutor (embeds system prompt in prompt string)
        // Note: cloud fallback does not exclude the producer model — FallbackChainExecutor has no
        // model-exclusion API. In practice this only fires when no local models are available.
        if let executor = fallbackExecutor {
            let producerModelName = producerModelID.split(separator: ":").dropFirst().joined(separator: ":")
            let combinedPrompt = roleSystemPrompt + "\n\n" + userPrompt
            do {
                let result = try await executor.execute(
                    prompt: combinedPrompt,
                    stepType: .analysis,
                    label: "refinement-eval",
                    skipQualityGate: true
                )
                let evaluatorID = "\(result.provider.label):\(result.model)"
                if evaluatorID.contains(producerModelName) {
                    Self.logger.warning("Cloud evaluator '\(evaluatorID)' may be same model as producer '\(producerModelID)' — cross-model guarantee not enforced at cloud tier")
                }
                let parsed = parseScore(from: result.output)
                Self.logger.info("Refinement evaluation by \(evaluatorID) (cloud fallback): score=\(parsed.score)")
                return Evaluation(
                    score: parsed.score,
                    feedback: parsed.feedback,
                    evaluatorModel: evaluatorID,
                    passed: parsed.score >= threshold
                )
            } catch {
                Self.logger.warning("Cloud evaluation fallback failed: \(error.localizedDescription)")
            }
        }

        // 3. No evaluator available — pass with default score
        Self.logger.warning("No evaluator model available — skipping refinement evaluation")
        return Evaluation(score: 0.5, feedback: "No evaluator model available", evaluatorModel: "none", passed: false)
    }

    // MARK: - Prompt

    private func buildEvaluationPrompt(instruction: String, output: String) -> String {
        """
        Evaluate this output against its requirements.

        TASK INSTRUCTION:
        \(String(instruction.prefix(3000)))

        OUTPUT TO EVALUATE:
        \(String(output.prefix(5000)))

        Score 0.0-1.0 where:
        - 0.0-0.3: Fundamentally wrong, missing key requirements
        - 0.4-0.6: Partially meets requirements, significant gaps
        - 0.7-0.8: Meets requirements with minor issues
        - 0.9-1.0: Excellent, fully meets or exceeds requirements

        Output ONLY: {"score": N.N, "feedback": "specific issues or praise"}
        """
    }

    // MARK: - Parsing

    /// Parse score from evaluator response. JSON first, regex fallback, default 0.5.
    static func parseScore(from response: String) -> (score: Double, feedback: String) {
        let cleaned = response
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Try JSON parse
        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let score = json["score"] as? Double {
            let feedback = json["feedback"] as? String ?? "No feedback"
            return (score: min(max(score, 0.0), 1.0), feedback: feedback)
        }

        // 2. Regex fallback — use NSRegularExpression to extract capture group
        if let regex = try? NSRegularExpression(pattern: #""score"\s*:\s*([\d.]+)"#),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           match.numberOfRanges > 1,
           let captureRange = Range(match.range(at: 1), in: cleaned) {
            let numStr = String(cleaned[captureRange])
            if let score = Double(numStr) {
                return (score: min(max(score, 0.0), 1.0), feedback: "Parsed via regex fallback")
            }
        }

        // 3. Default
        logger.warning("Could not parse refinement score from response: \(String(response.prefix(200)))")
        return (score: 0.5, feedback: "Score parsing failed — defaulting to 0.5")
    }

    private func parseScore(from response: String) -> (score: Double, feedback: String) {
        Self.parseScore(from: response)
    }
}
