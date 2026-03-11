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

    /// Run structural + content verification on a completed step.
    func verify(
        stepInstruction: String,
        stepOutput: String,
        artifactPaths: [String],
        commandResults: [AgentPipeline.CommandResult]
    ) async -> VerificationResult {
        var issues: [String] = []

        // Phase A: Structural checks (no LLM)
        let structuralIssues = runStructuralChecks(artifactPaths: artifactPaths, commandResults: commandResults)
        issues.append(contentsOf: structuralIssues)

        // If structural checks found hard failures, skip LLM verification
        let hasHardFail = commandResults.contains { !$0.succeeded }
        if hasHardFail {
            return VerificationResult(verdict: .fail, issues: issues, verifierModel: "structural-check")
        }

        // Phase B: Content verification via local Ollama (if available)
        if let ollama = ollamaService, ollama.isRunning {
            let contentResult = await runContentVerification(
                stepInstruction: stepInstruction,
                stepOutput: stepOutput,
                artifactPaths: artifactPaths,
                structuralIssues: structuralIssues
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
            // No Ollama — structural checks only
            let verdict: VerificationResult.Verdict
            if !structuralIssues.isEmpty {
                verdict = .fail
            } else if !issues.isEmpty {
                verdict = .warn
            } else {
                verdict = .pass
            }
            return VerificationResult(verdict: verdict, issues: issues, verifierModel: "structural-only")
        }
    }

    // MARK: - Phase A: Structural Checks

    private func runStructuralChecks(artifactPaths: [String], commandResults: [AgentPipeline.CommandResult]) -> [String] {
        var issues: [String] = []

        // Check command exit codes
        for cmd in commandResults where !cmd.succeeded {
            issues.append("Command failed (exit \(cmd.exitCode)): \(cmd.command)")
        }

        // Check artifact files
        for path in artifactPaths {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                issues.append("File missing: \(url.lastPathComponent)")
                continue
            }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? UInt64, size > 0 else {
                issues.append("File is empty: \(url.lastPathComponent)")
                continue
            }

            // Magic byte validation for images
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "gif", "webp", "pdf"].contains(ext) {
                if let data = FileManager.default.contents(atPath: path), data.count >= 4 {
                    let bytes = [UInt8](data.prefix(min(data.count, 12)))
                    let valid: Bool
                    switch ext {
                    case "jpg", "jpeg": valid = bytes[0] == 0xFF && bytes[1] == 0xD8
                    case "png": valid = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
                    case "gif": valid = bytes.count >= 4 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 // GIF8
                    case "webp": valid = bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 // RIFF....WEBP
                    case "pdf": valid = bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46
                    default: valid = true
                    }
                    if !valid {
                        issues.append("File has invalid magic bytes for .\(ext): \(url.lastPathComponent) (likely corrupt or wrong format)")
                    }
                    // Check if it's actually HTML (common download failure)
                    if data.count < 1000, let text = String(data: data.prefix(200), encoding: .utf8),
                       text.lowercased().contains("<html") || text.lowercased().contains("<!doctype") {
                        issues.append("File appears to be HTML, not .\(ext): \(url.lastPathComponent) (download likely failed)")
                    }
                }
            }
        }

        return issues
    }

    // MARK: - Phase B: Content Verification

    private func runContentVerification(
        stepInstruction: String,
        stepOutput: String,
        artifactPaths: [String],
        structuralIssues: [String]
    ) async -> VerificationResult {
        // Get smallest available model for cheap/fast verification
        try? await ollamaService?.refreshInstalledModels()
        guard let verifierModel = ollamaService?.installedModels.min(by: { $0.sizeGB < $1.sizeGB }) else {
            logger.info("No Ollama models available for verification — skipping content check")
            if structuralIssues.isEmpty {
                return VerificationResult(verdict: .pass, issues: [], verifierModel: "none")
            } else {
                return VerificationResult(verdict: .warn, issues: structuralIssues, verifierModel: "structural-check")
            }
        }

        // Gather artifact metadata
        var artifactInfo = ""
        for path in artifactPaths {
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let size = attrs[.size] as? UInt64 {
                artifactInfo += "- \(name): \(size) bytes"
                let ext = url.pathExtension.lowercased()
                if ["jpg", "jpeg", "png", "gif", "webp"].contains(ext) {
                    // Get image dimensions via sips
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
                    proc.arguments = ["-g", "pixelWidth", "-g", "pixelHeight", path]
                    let pipe = Pipe()
                    proc.standardOutput = pipe
                    proc.standardError = Pipe()
                    try? proc.run()
                    proc.waitUntilExit() // Sync call is acceptable here — sips is sub-second for metadata
                    if let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) {
                        let dims = output.components(separatedBy: .newlines)
                            .filter { $0.contains("pixel") }
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .joined(separator: ", ")
                        if !dims.isEmpty { artifactInfo += " (\(dims))" }
                    }
                }
                artifactInfo += "\n"
            }
        }

        let structuralNote = structuralIssues.isEmpty
            ? "No structural issues found."
            : "Structural issues found:\n" + structuralIssues.map { "- \($0)" }.joined(separator: "\n")

        let prompt = """
        You are a quality verification agent. Check whether this task step's output satisfies its requirements.

        TASK INSTRUCTION:
        \(stepInstruction)

        STEP OUTPUT:
        \(stepOutput.prefix(2000))

        ARTIFACTS PRODUCED:
        \(artifactInfo.isEmpty ? "None" : artifactInfo)

        \(structuralNote)

        Respond with ONLY a JSON object (no markdown, no explanation):
        {"verdict": "pass" or "warn" or "fail", "issues": ["issue 1", "issue 2"]}

        Rules:
        - "fail" = output does NOT satisfy the instruction requirements, or files are corrupt/missing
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
            return VerificationResult(verdict: .warn, issues: structuralIssues.isEmpty ? ["Ollama verification unavailable"] : structuralIssues, verifierModel: verifierModel.name)
        }

        // Parse JSON response
        return parseVerificationResponse(generateResult.response, verifierModel: verifierModel.name)
    }

    private func parseVerificationResponse(_ response: String, verifierModel: String) -> VerificationResult {
        // Try to extract JSON from response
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
