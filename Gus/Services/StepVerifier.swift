import Foundation
import SwiftData
import os

struct VerificationResult: Sendable {
    enum Verdict: String, Sendable {
        case pass, warn, fail
    }
    let verdict: Verdict
    let issues: [String]
    let verifierModel: String
}

final class StepVerifier: @unchecked Sendable {
    private let ollamaService: OllamaService?
    private let logger = Logger(subsystem: "com.gus.app", category: "StepVerifier")

    init(ollamaService: OllamaService? = nil) {
        self.ollamaService = ollamaService
    }

    /// Run evidence-based verification on a completed step.
    /// Evidence replaces the old Phase A structural checks.
    /// Phase B (LLM content verification) receives structured evidence summary.
    func verify(
        stepInstruction: String,
        stepOutput: String,
        artifactPaths: [String],
        commandResults: [AgentPipeline.CommandResult],
        evidence: [EvidenceEntry] = []
    ) async -> VerificationResult {
        var issues: [String] = []

        // Step 1: Quick structural verdict from evidence
        let structuralIssues = checkEvidenceForIssues(evidence)
        issues.append(contentsOf: structuralIssues)

        // If evidence shows hard failures (exit != 0 or tests failed), fail immediately
        let hasHardFail = evidence.contains { entry in
            switch entry.evidence {
            case .commandOutput(_, let exitCode, _): return exitCode != 0
            case .testResults(_, let failed, _): return failed > 0
            default: return false
            }
        }
        // Also check commandResults directly for backwards compatibility (when evidence is empty)
        let hasLegacyFail = commandResults.contains { !$0.succeeded }

        if hasHardFail || hasLegacyFail {
            // If no evidence-based issues were found but commandResults failed, add legacy issues
            if structuralIssues.isEmpty && hasLegacyFail {
                for cmd in commandResults where !cmd.succeeded {
                    issues.append("Command failed (exit \(cmd.exitCode)): \(cmd.command)")
                }
            }
            return VerificationResult(verdict: .fail, issues: issues, verifierModel: "evidence-check")
        }

        // Step 2: Phase B — Content verification via local Ollama (if available)
        if let ollama = ollamaService, ollama.isRunning {
            let evidenceSummary = evidence.isEmpty
                ? "No structured evidence available."
                : EvidenceCollector.formatSummary(entries: evidence)

            let contentResult = await runContentVerification(
                stepInstruction: stepInstruction,
                evidenceSummary: evidenceSummary,
                stepOutput: stepOutput,
                artifactPaths: artifactPaths
            )
            issues.append(contentsOf: contentResult.issues)

            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else {
                verdict = contentResult.verdict
            }

            return VerificationResult(verdict: verdict, issues: issues, verifierModel: contentResult.verifierModel)
        } else {
            // No Ollama — evidence-based structural checks only
            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else if !issues.isEmpty {
                verdict = .warn
            } else {
                verdict = .pass
            }
            return VerificationResult(verdict: verdict, issues: issues, verifierModel: "evidence-only")
        }
    }

    // MARK: - Evidence Issue Extraction

    private func checkEvidenceForIssues(_ evidence: [EvidenceEntry]) -> [String] {
        var issues: [String] = []
        for entry in evidence {
            switch entry.evidence {
            case .commandOutput(let cmd, let exitCode, _) where exitCode != 0:
                issues.append("Command failed (exit \(exitCode)): \(cmd)")
            case .testResults(_, let failed, _) where failed > 0:
                issues.append("Tests failed: \(failed) failure(s)")
            case .textSnippet(let label, let content) where label == "invalid-file" || label == "missing-file" || label == "empty-file":
                issues.append(content)
            default:
                break
            }
        }
        return issues
    }

    // MARK: - Phase B: Content Verification

    private func runContentVerification(
        stepInstruction: String,
        evidenceSummary: String,
        stepOutput: String,
        artifactPaths: [String]
    ) async -> VerificationResult {
        try? await ollamaService?.refreshInstalledModels()
        guard let verifierModel = ollamaService?.installedModels.min(by: { $0.sizeGB < $1.sizeGB }) else {
            logger.info("No Ollama models available for verification — skipping content check")
            return VerificationResult(verdict: .pass, issues: [], verifierModel: "none")
        }

        let prompt = """
        You are a quality verification agent. Check whether this task step's output satisfies its requirements.

        EVIDENCE COLLECTED:
        \(evidenceSummary)

        STEP INSTRUCTION:
        \(stepInstruction)

        STEP OUTPUT (first 2000 chars):
        \(stepOutput.prefix(2000))

        Respond with ONLY a JSON object (no markdown, no explanation):
        {"verdict": "pass" or "warn" or "fail", "issues": ["issue 1", "issue 2"]}

        Rules:
        - "fail" = output does NOT satisfy the instruction requirements, or evidence shows failures
        - "warn" = output mostly satisfies requirements but has minor concerns
        - "pass" = output fully satisfies requirements
        - Empty issues array for "pass"
        """

        guard let generateResult = try? await ollamaService?.generate(
            model: verifierModel.name,
            prompt: prompt,
            system: "You are a strict quality checker. Output only valid JSON."
        ) else {
            logger.warning("Ollama generation failed for verification")
            return VerificationResult(verdict: .warn, issues: ["Ollama verification unavailable"], verifierModel: verifierModel.name)
        }

        return parseVerificationResponse(generateResult.response, verifierModel: verifierModel.name)
    }

    private func parseVerificationResponse(_ response: String, verifierModel: String) -> VerificationResult {
        let cleaned = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8) else {
            logger.warning("Could not parse verification response as UTF-8")
            return VerificationResult(verdict: .warn, issues: ["Verification response unparseable"], verifierModel: verifierModel)
        }

        struct VerdictJSON: Decodable {
            let verdict: String
            let issues: [String]
        }

        guard let parsed = try? JSONDecoder().decode(VerdictJSON.self, from: data) else {
            logger.warning("Could not decode verification JSON: \(cleaned.prefix(200))")
            return VerificationResult(verdict: .warn, issues: ["Verification response unparseable"], verifierModel: verifierModel)
        }

        let verdict: VerificationResult.Verdict
        switch parsed.verdict.lowercased() {
        case "pass": verdict = .pass
        case "fail": verdict = .fail
        default: verdict = .warn
        }

        return VerificationResult(verdict: verdict, issues: parsed.issues, verifierModel: verifierModel)
    }
}
