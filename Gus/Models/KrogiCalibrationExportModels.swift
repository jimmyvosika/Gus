import Foundation

// MARK: - Manifest

/// Top-level index written as `manifest.json` for Krogi import.
struct KrogiCalibrationManifest: Codable {
    var gusExportVersion: Int
    var generatedAt: Date
    var gitCommit: String?
    var note: String
    var files: [ManifestFileEntry]
}

struct ManifestFileEntry: Codable {
    var filename: String
    var description: String
}

// MARK: - Role calibration prompts

struct KrogiRoleCalibrationPromptExport: Codable {
    /// Stable id (SHA-256 prefix of normalized prompt text).
    var stableId: String
    var calibrationTrack: String
    var domain: String
    var promptText: String
    var expectedBehavior: String?
    var targetRoleSlugs: [String]
    var projectScope: String?
    var difficulty: Int
}

// MARK: - Agent roles (seed definitions)

struct KrogiAgentRoleSeedExport: Codable {
    var slug: String
    var name: String
    var summary: String
    var roleDescription: String
    var category: String
    var systemPrompt: String
    var thinkingStyle: String
    var priorities: [String]
    var outputFormat: String
    var temperature: Double
    var negativeConstraints: [String]
    var pipelinePhases: [String]
    var promptHash: String
    var projectScope: String?
    var domain: String?
}

// MARK: - Role judge contract

struct KrogiRoleJudgeDimension: Codable {
    var key: String
    var label: String
    var weight: Double
}

struct KrogiRoleJudgeContractExport: Codable {
    var description: String
    var scoringScalePerDimension: String
    var compositeFormulaHumanReadable: String
    var compositeImplementationNote: String
    var jsonOutputKeys: [String]
    var dimensions: [KrogiRoleJudgeDimension]
    var constraintViolationsSchemaNote: String
    /// Full rubric + JSON instruction block (identical to `JudgePanel.roleCalibrationJudgeRubricSuffix`).
    var judgeRubricSuffix: String
    /// How to build the role-specific prefix (field names match `JudgePanel.AgentRoleSnapshot`).
    var roleSpecificationFieldHints: [String]
    /// Example assembled judge user message (optional illustration).
    var exampleJudgeUserMessageForSampleRole: String?
}

// MARK: - Personality calibration pack

struct KrogiPersonalityJudgeExampleExport: Codable {
    var personalityId: String
    var personalityName: String
    var judgeSystemPrompt: String
}

struct KrogiPersonalityCalibrationPromptsExport: Codable {
    var calibrationTrack: String
    var sharedUserPrompt: String
    var scoringScale: String
    var judgeOutputSchema: String
    var judgeOutputParsingNote: String
    /// One full judge system prompt per built-in personality (Gus `PersonalityCalibrationPrompts.judgeSystemPrompt`).
    var judgeSystemPromptsByPersonality: [KrogiPersonalityJudgeExampleExport]
}
