import Foundation
import os

/// Grades LLM responses immediately after receiving them. If quality is poor,
/// requests a retry with enhanced prompting on the same model before escalating.
final class QualityGate: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "QualityGate")

    enum QualityGrade: String, Codable, Sendable {
        case pass
        case marginal
        case fail

        var ordinal: Int {
            switch self {
            case .fail:     return 0
            case .marginal: return 1
            case .pass:     return 2
            }
        }
    }

    struct Assessment: Sendable {
        let grade: QualityGrade
        let reason: String
        let stepType: ModelRouter.StepType
    }

    /// Whether marginal results should be accepted for a given step type.
    func shouldAcceptMarginal(stepType: ModelRouter.StepType) -> Bool {
        switch stepType {
        case .simple, .writing, .data: return true
        case .analysis, .code: return false
        }
    }
}

// MARK: - Grading

extension QualityGate {
    /// Grade a response using the same provider that generated it (self-eval).
    /// Returns a QualityAssessment with grade and reason.
    func grade(
        response: String,
        originalPrompt: String,
        stepType: ModelRouter.StepType,
        provider: LLMProvider,
        model: String?,
        apiKey: String
    ) async -> Assessment {
        // Build a compact grading prompt
        let criteria: String
        switch stepType {
        case .code:
            criteria = "addresses the ask, no hallucinated APIs, syntactically plausible"
        case .writing:
            criteria = "coherent, appropriate tone, answers the question"
        case .analysis:
            criteria = "has evidence/reasoning, not just assertions"
        case .simple:
            criteria = "responsive to prompt, not off-topic"
        case .data:
            criteria = "structured correctly, values plausible"
        }

        let gradingPrompt = """
        Grade this AI response. Return ONLY a JSON object, no other text.
        {"grade": "pass|marginal|fail", "reason": "one sentence explanation"}

        CRITERIA for \(stepType.rawValue) task: \(criteria)

        ORIGINAL REQUEST (first 300 chars):
        \(String(originalPrompt.prefix(300)))

        RESPONSE TO GRADE (first 500 chars):
        \(String(response.prefix(500)))

        JSON:
        """

        // For Ollama provider, skip grading (no self-eval cost)
        guard provider != .ollama else {
            return Assessment(grade: .pass, reason: "Local model — skipping self-eval", stepType: stepType)
        }

        do {
            let result = try await APIProviderExecutor.execute(
                provider: provider,
                prompt: gradingPrompt,
                model: model,
                apiKey: apiKey,
                outputPath: "",
                outputFormat: .plain,
                label: "quality-grade"
            )

            guard result.exitCode == 0 else {
                logger.warning("Quality gate call failed — accepting response as-is")
                return Assessment(grade: .pass, reason: "Grading call failed, accepting", stepType: stepType)
            }

            // Parse grade from response
            let cleaned = result.output
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let data = cleaned.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let gradeStr = json["grade"] as? String,
               let grade = QualityGrade(rawValue: gradeStr) {
                let reason = json["reason"] as? String ?? "No reason provided"
                return Assessment(grade: grade, reason: reason, stepType: stepType)
            }

            logger.warning("Could not parse quality grade — accepting response")
            return Assessment(grade: .pass, reason: "Parse failed, accepting", stepType: stepType)

        } catch {
            logger.warning("Quality gate error: \(error.localizedDescription) — accepting response")
            return Assessment(grade: .pass, reason: "Error: \(error.localizedDescription)", stepType: stepType)
        }
    }
}

// MARK: - Retry Prompting

extension QualityGate {
    /// Build an enhanced prompt for retrying the same model after a quality failure.
    func buildRetryPrompt(originalPrompt: String, failureReason: String) -> String {
        return """
        IMPORTANT: Your previous response was graded as inadequate.
        Issue: \(failureReason)

        Please be more precise and thorough in your response. Address the issue above.

        === ORIGINAL REQUEST ===
        \(originalPrompt)
        """
    }
}
