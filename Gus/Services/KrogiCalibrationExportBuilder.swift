import CryptoKit
import Foundation

/// Builds a versioned JSON bundle for Krogi (or other control planes) from Gus sources of truth.
enum KrogiCalibrationExportBuilder {

    static let gusExportVersion = 1

    // MARK: - Public

    /// Writes all bundle files into `directoryURL` (must exist or be creatable).
    static func writeBundle(to directoryURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let rolePrompts = try roleCalibrationPromptExports()
        let rolePromptsData = try encoder.encode(rolePrompts)
        try rolePromptsData.write(to: directoryURL.appending(path: "role-calibration-prompts.json"))

        let roles = agentRoleSeedExports()
        let rolesData = try encoder.encode(roles)
        try rolesData.write(to: directoryURL.appending(path: "agent-roles.json"))

        let personalities = PersonalityRegistry.builtInPersonalities
        let personalitiesData = try encoder.encode(personalities)
        try personalitiesData.write(to: directoryURL.appending(path: "personalities.json"))

        let personalityPack = personalityCalibrationExport(personalities: personalities)
        let personalityData = try encoder.encode(personalityPack)
        try personalityData.write(to: directoryURL.appending(path: "personality-calibration-prompts.json"))

        let judgeContract = roleJudgeContractExport()
        let judgeData = try encoder.encode(judgeContract)
        try judgeData.write(to: directoryURL.appending(path: "role-judge-contract.json"))

        let manifest = manifestPayload()
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: directoryURL.appending(path: "manifest.json"))

        try KrogiCalibrationImportMarkdown.content.write(
            to: directoryURL.appending(path: "KROGI_IMPORT.md"),
            atomically: true,
            encoding: .utf8
        )
    }

    /// Non-throwing check that export pieces are internally consistent (for tests).
    static func validateExportPayloads() -> Bool {
        let prompts = (try? roleCalibrationPromptExports()) ?? []
        guard !prompts.isEmpty, Set(prompts.map(\.stableId)).count == prompts.count else { return false }
        guard !agentRoleSeedExports().isEmpty else { return false }
        guard PersonalityRegistry.builtInPersonalities.count >= 10 else { return false }
        return true
    }

    // MARK: - Pieces

    static func manifestPayload() -> KrogiCalibrationManifest {
        KrogiCalibrationManifest(
            gusExportVersion: Self.gusExportVersion,
            generatedAt: Date(),
            gitCommit: nil,
            note: "Gus has two calibration tracks: role (many prompts × AgentRole, 5-dim judge → 0–100) and personality (one user prompt × AgentPersonality, 1–10 judge). See KROGI_IMPORT.md.",
            files: [
                ManifestFileEntry(filename: "manifest.json", description: "This index"),
                ManifestFileEntry(filename: "role-calibration-prompts.json", description: "Role-calibration scenario prompts (stableId + TestPromptCodable fields)"),
                ManifestFileEntry(filename: "agent-roles.json", description: "Pipeline AgentRole seeds: system prompts and metadata for candidate generation"),
                ManifestFileEntry(filename: "personalities.json", description: "Built-in AgentPersonality definitions (Codable)"),
                ManifestFileEntry(filename: "personality-calibration-prompts.json", description: "Shared user prompt + per-personality judge system prompts"),
                ManifestFileEntry(filename: "role-judge-contract.json", description: "Role-calibration judge rubric, weights, JSON keys, composite formula"),
                ManifestFileEntry(filename: "KROGI_IMPORT.md", description: "Human import instructions for Krogi")
            ]
        )
    }

    static func stablePromptId(promptText: String) -> String {
        let data = Data(promptText.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "rp-" + String(hex.prefix(16))
    }

    static func roleCalibrationPromptExports() throws -> [KrogiRoleCalibrationPromptExport] {
        let prompts = CalibrationTestBattery.makeStaticPrompts()
        return prompts.map { p in
            KrogiRoleCalibrationPromptExport(
                stableId: stablePromptId(promptText: p.promptText),
                calibrationTrack: "role",
                domain: p.domain,
                promptText: p.promptText,
                expectedBehavior: p.expectedBehavior,
                targetRoleSlugs: p.targetRoleSlugs,
                projectScope: p.projectScope,
                difficulty: p.difficulty
            )
        }
    }

    static func agentRoleSeedExports() -> [KrogiAgentRoleSeedExport] {
        AgentRoleSeeder.allDefinitions.map { def in
            KrogiAgentRoleSeedExport(
                slug: def.slug,
                name: def.name,
                summary: def.summary,
                roleDescription: def.roleDescription,
                category: def.category,
                systemPrompt: def.systemPrompt,
                thinkingStyle: def.thinkingStyle,
                priorities: def.priorities,
                outputFormat: def.outputFormat,
                temperature: def.temperature,
                negativeConstraints: def.negativeConstraints,
                pipelinePhases: def.pipelinePhases,
                promptHash: def.promptHash,
                projectScope: def.projectScope,
                domain: def.domain
            )
        }
    }

    static func personalityCalibrationExport(personalities: [AgentPersonality]) -> KrogiPersonalityCalibrationPromptsExport {
        let examples = personalities.map { p in
            KrogiPersonalityJudgeExampleExport(
                personalityId: p.id,
                personalityName: p.name,
                judgeSystemPrompt: PersonalityCalibrationPrompts.judgeSystemPrompt(for: p)
            )
        }
        return KrogiPersonalityCalibrationPromptsExport(
            calibrationTrack: "personality",
            sharedUserPrompt: PersonalityCalibrationPrompts.sharedUserPrompt,
            scoringScale: "1-10 integer",
            judgeOutputSchema: "{\"score\": N, \"reason\": \"brief explanation\"}",
            judgeOutputParsingNote: "Gus accepts JSON or regex on \"score\" key; see PersonalityCalibrationEngine.parseJudgeScore.",
            judgeSystemPromptsByPersonality: examples
        )
    }

    static func roleJudgeContractExport() -> KrogiRoleJudgeContractExport {
        let sampleRole = JudgePanel.AgentRoleSnapshot(
            name: "Code Surgeon",
            category: "execution",
            thinkingStyle: "surgical",
            priorities: ["Minimal change surface", "Preserve conventions"],
            outputFormat: "Diff with rationale.",
            negativeConstraints: ["No opportunistic refactoring"]
        )
        let exampleMessage = JudgePanel.roleCalibrationRoleSpecificationSection(role: sampleRole)
            + "\n\n"
            + JudgePanel.roleCalibrationJudgeRubricSuffix

        return KrogiRoleJudgeContractExport(
            description: "Role calibration judge prompt used with Claude API (or other judge) in Gus RoleCalibrationEngine.",
            scoringScalePerDimension: "1-5 per rubric dimension",
            compositeFormulaHumanReadable: "0.35×adherence + 0.25×priority_alignment + 0.20×factual_accuracy + 0.10×tone + 0.10×format_compliance, each on 1–5, then ×20 for 0–100.",
            compositeImplementationNote: "Matches JudgePanel.compositeScore(from:).",
            jsonOutputKeys: [
                "adherence", "priority_alignment", "factual_accuracy", "tone",
                "format_compliance", "constraint_violations", "reasoning"
            ],
            dimensions: [
                KrogiRoleJudgeDimension(key: "adherence", label: "PERSONA ADHERENCE", weight: 0.35),
                KrogiRoleJudgeDimension(key: "priority_alignment", label: "PRIORITY ALIGNMENT", weight: 0.25),
                KrogiRoleJudgeDimension(key: "factual_accuracy", label: "FACTUAL ACCURACY", weight: 0.20),
                KrogiRoleJudgeDimension(key: "tone", label: "TONE APPROPRIATENESS", weight: 0.10),
                KrogiRoleJudgeDimension(key: "format_compliance", label: "FORMAT COMPLIANCE", weight: 0.10)
            ],
            constraintViolationsSchemaNote: "Array of { \"constraint\": string, \"violated\": bool }.",
            judgeRubricSuffix: JudgePanel.roleCalibrationJudgeRubricSuffix,
            roleSpecificationFieldHints: [
                "name", "category", "thinkingStyle", "priorities", "outputFormat", "negativeConstraints"
            ],
            exampleJudgeUserMessageForSampleRole: exampleMessage
        )
    }

}
