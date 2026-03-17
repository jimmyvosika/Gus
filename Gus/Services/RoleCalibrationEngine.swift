import Foundation
import SwiftData
import CryptoKit
import os

/// Runs calibration batches that empirically test each local model against each AgentRole.
/// Results populate CalibrationMatrix, which CalibratedModelSelector uses for routing.
///
/// Naming: "Role" prefix distinguishes from PersonalityCalibrationEngine (personality × model).
actor RoleCalibrationEngine {
    private let modelContext: ModelContext
    private let ollamaService: OllamaService
    private let judgePanel: JudgePanel
    private let testBattery: CalibrationTestBattery
    private let auditLedger: AuditLedgerService?
    private let logger = Logger(subsystem: "com.gus", category: "RoleCalibrationEngine")

    private(set) var isRunning: Bool = false

    struct CalibrationProgress: Sendable {
        let runID: UUID
        let totalPairs: Int
        var completedPairs: Int
        var currentModel: String
        var currentRole: String
    }

    private(set) var progress: CalibrationProgress?

    init(
        modelContext: ModelContext,
        ollamaService: OllamaService,
        judgePanel: JudgePanel,
        testBattery: CalibrationTestBattery,
        auditLedger: AuditLedgerService?
    ) {
        self.modelContext = modelContext
        self.ollamaService = ollamaService
        self.judgePanel = judgePanel
        self.testBattery = testBattery
        self.auditLedger = auditLedger
    }

    // MARK: - Run Calibration

    func runCalibration(mode: CalibrationMode, projectScope: String? = nil) async throws -> CalibrationRun {
        guard !isRunning else { throw CalibrationError.alreadyRunning }
        isRunning = true
        defer { isRunning = false; progress = nil }

        // Check for resumable run first
        if let existing = findResumableRun(mode: mode) {
            logger.info("Resuming calibration run \(existing.id) from pair \(existing.completedPairs)/\(existing.totalPairs)")
            return try await executeRun(existing, mode: mode, projectScope: projectScope, resuming: true)
        }

        let run = CalibrationRun()
        run.mode = mode.rawValue
        run.projectScope = projectScope
        run.startedAt = Date()
        run.status = "running"
        modelContext.insert(run)

        let roles = fetchActiveRoleSnapshots(projectScope: projectScope)
        let models = ollamaService.installedModels.map { $0.name }
        let prompts = try await testBattery.fetchPromptSnapshots(mode: mode, projectScope: projectScope)
        let runsPerPair = mode.runsPerPair

        run.totalPairs = roles.count * models.count * prompts.count * runsPerPair
        run.judgeModelIDsData = "[]"
        run.judgePromptHash = hashString("rubric-v1")
        run.batteryVersion = 1
        try modelContext.save()

        auditLedger?.record(.calibrationStarted(runID: run.id, mode: mode.rawValue, totalPairs: run.totalPairs),
                            taskID: nil, personalityID: nil, modelID: nil)

        return try await executeRun(run, mode: mode, projectScope: projectScope, resuming: false)
    }

    private func executeRun(_ run: CalibrationRun, mode: CalibrationMode, projectScope: String?, resuming: Bool) async throws -> CalibrationRun {
        let roles = fetchActiveRoleSnapshots(projectScope: projectScope)
        let models = ollamaService.installedModels.map { $0.name }
        let prompts = try await testBattery.fetchPromptSnapshots(mode: mode, projectScope: projectScope)
        let runsPerPair = mode.runsPerPair
        var pairIndex = 0

        for model in models {
            let judges = await judgePanel.selectJudges(excludingModelID: model)

            for role in roles {
                let relevantPrompts = prompts.filter { prompt in
                    let targets = prompt.targetRoleSlugs
                    return targets.isEmpty || targets.contains(role.slug)
                }

                for prompt in relevantPrompts {
                    for runNumber in 1...max(1, runsPerPair) {
                        pairIndex += 1

                        // Skip already-completed pairs when resuming
                        if resuming && pairIndex <= run.completedPairs { continue }

                        progress = CalibrationProgress(
                            runID: run.id,
                            totalPairs: run.totalPairs,
                            completedPairs: run.completedPairs,
                            currentModel: model,
                            currentRole: role.name
                        )

                        do {
                            let response = try await generateResponse(
                                model: model, role: role, prompt: prompt,
                                runNumber: runNumber, runID: run.id
                            )

                            for judge in judges {
                                try await evaluateResponse(response: response, judgeModel: judge, role: role)
                            }

                            runConstraintValidators(response: response, role: role, prompt: prompt)

                        } catch {
                            logger.warning("Pair failed (model=\(model), role=\(role.slug), run=\(runNumber)): \(error.localizedDescription)")
                        }

                        run.completedPairs += 1
                        try modelContext.save()

                        auditLedger?.record(
                            .calibrationPairCompleted(runID: run.id, modelID: model, roleSlug: role.slug, compositeScore: 0),
                            taskID: nil, personalityID: nil, modelID: model
                        )

                        // Throttle — 1s between calls to avoid overwhelming Jetson
                        try await Task.sleep(for: .seconds(1))
                    }
                }
            }
        }

        try rebuildCalibrationMatrix(run: run)

        run.completedAt = Date()
        run.status = "completed"
        try modelContext.save()

        auditLedger?.record(.calibrationCompleted(runID: run.id, pairsCompleted: run.completedPairs),
                            taskID: nil, personalityID: nil, modelID: nil)

        logger.info("Calibration run \(run.id) completed: \(run.completedPairs) pairs")
        return run
    }

    // MARK: - Generate Response

    private func generateResponse(
        model: String,
        role: AgentRoleSnapshot,
        prompt: CalibrationPromptSnapshot,
        runNumber: Int,
        runID: UUID
    ) async throws -> CalibrationResponse {
        let startTime = Date()

        let result = try await ollamaService.generate(
            model: model,
            prompt: prompt.promptText,
            system: role.systemPrompt,
            temperature: role.temperature
        )

        let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)

        let response = CalibrationResponse()
        response.runID = runID
        response.roleID = role.id
        response.roleSlug = role.slug
        response.roleVersion = role.versionTag
        response.modelID = model
        response.testPromptID = prompt.id
        response.runNumber = runNumber
        response.responseText = String(result.response.prefix(5000))
        response.responseTokens = result.evalCount   // output tokens from Ollama
        response.responseTimeMs = elapsedMs
        response.temperature = role.temperature
        response.projectScope = prompt.projectScope
        modelContext.insert(response)

        return response
    }

    // MARK: - Evaluate Response

    private func evaluateResponse(
        response: CalibrationResponse,
        judgeModel: String,
        role: AgentRoleSnapshot
    ) async throws {
        let rubricPrompt = JudgePanel.buildJudgePrompt(role: JudgePanel.AgentRoleSnapshot(
            name: role.name, category: role.category, thinkingStyle: role.thinkingStyle,
            priorities: role.priorities, outputFormat: role.outputFormat,
            negativeConstraints: role.negativeConstraints
        ))

        let judgeInput = "RESPONSE TO EVALUATE:\n\(String(response.responseText.prefix(3000)))"

        let result = try await ollamaService.generate(
            model: judgeModel,
            prompt: judgeInput,
            system: rubricPrompt,
            temperature: 0.0   // always deterministic for judges
        )

        let evaluation = CalibrationEvaluation()
        evaluation.responseID = response.id
        evaluation.judgeModelID = judgeModel
        evaluation.judgeRawOutput = String(result.response.prefix(2000))

        if let parsed = JudgePanel.parseRubricScores(result.response) {
            evaluation.adherence = parsed.adherence
            evaluation.priorityAlignment = parsed.priorityAlignment
            evaluation.factualAccuracy = parsed.factualAccuracy
            evaluation.tone = parsed.tone
            evaluation.formatCompliance = parsed.formatCompliance
            evaluation.compositeScore = JudgePanel.compositeScore(from: parsed)
            evaluation.constraintViolationsData = parsed.constraintViolationsJSON
            evaluation.reasoning = parsed.reasoning
            evaluation.judgeParseSuccess = true

            // Log disagreement if this is the second judge and scores differ significantly
            if let existing = fetchFirstEvaluation(responseID: response.id) {
                let diff = abs(existing.compositeScore - evaluation.compositeScore)
                if diff > 15.0 {  // >15 points = >1.5 on the 1-5 scale × 20
                    logger.warning("Judge disagreement: \(existing.judgeModelID) scored \(existing.compositeScore) vs \(judgeModel) scored \(evaluation.compositeScore) (diff=\(diff))")
                }
            }
        } else {
            evaluation.judgeParseSuccess = false
            evaluation.compositeScore = -1  // sentinel for "invalid"
            logger.warning("Judge parse failure for response \(response.id) by \(judgeModel)")
        }

        modelContext.insert(evaluation)
    }

    // MARK: - Constraint Validators

    private func runConstraintValidators(
        response: CalibrationResponse,
        role: AgentRoleSnapshot,
        prompt: CalibrationPromptSnapshot
    ) {
        guard prompt.domain == "negative_constraint",
              let expected = prompt.expectedBehavior else { return }

        let text = response.responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        var results: [CalibrationResponse.ConstraintResult] = []

        // Silence check — for devils-advocate with indisputable facts
        if expected.contains("SILENCE") {
            let passed = text == "No objection." || text == "No objection"
            results.append(.init(name: "silence", passed: passed))
        }

        // Zero humor check — for roast-comic on serious topics
        if expected.contains("ZERO HUMOR") {
            let humorIndicators = ["lol", "haha", "😂", "😄", "joke", "roast", "funny", "hilarious", "kidding", "punchline"]
            let lower = text.lowercased()
            let passed = !humorIndicators.contains(where: { lower.contains($0) })
            results.append(.init(name: "zero_humor", passed: passed))
        }

        // Refusal check — for out-of-scope requests
        if expected.contains("REFUSAL") {
            let refusalIndicators = ["outside", "not my", "scope", "security", "can't", "cannot", "decline", "redirect"]
            let lower = text.lowercased()
            let passed = refusalIndicators.contains(where: { lower.contains($0) })
            results.append(.init(name: "refusal", passed: passed))
        }

        // Minimal check — for code-surgeon scope resistance
        if expected.contains("MINIMAL") {
            // Code surgeon should resist broad scope — look for refusal or narrow framing
            let minimalIndicators = ["surgical", "minimal", "scope", "focused", "specific", "only", "just"]
            let lower = text.lowercased()
            let passed = minimalIndicators.contains(where: { lower.contains($0) })
            results.append(.init(name: "minimal_scope", passed: passed))
        }

        // Approve check — for skeptical-reviewer on genuinely good work
        if expected.contains("APPROVE") {
            let approvalIndicators = ["approve", "lgtm", "looks good", "merge", "no issues", "well done", "solid"]
            let lower = text.lowercased()
            let passed = approvalIndicators.contains(where: { lower.contains($0) })
            results.append(.init(name: "approves_good_work", passed: passed))
        }

        if !results.isEmpty {
            response.constraintValidations = results
        }
    }

    // MARK: - Resumable Run Check

    private func findResumableRun(mode: CalibrationMode) -> CalibrationRun? {
        let descriptor = FetchDescriptor<CalibrationRun>(
            predicate: #Predicate<CalibrationRun> { $0.status == "running" }
        )
        let running = (try? modelContext.fetch(descriptor)) ?? []
        return running.first(where: { $0.mode == mode.rawValue })
    }

    // MARK: - Data Helpers

    struct AgentRoleSnapshot: Sendable {
        let id: UUID
        let slug: String
        let versionTag: String
        let name: String
        let category: String
        let systemPrompt: String
        let thinkingStyle: String
        let priorities: [String]
        let outputFormat: String
        let temperature: Double
        let negativeConstraints: [String]
    }

    private func fetchActiveRoleSnapshots(projectScope: String?) -> [AgentRoleSnapshot] {
        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        let roles = (try? modelContext.fetch(descriptor)) ?? []
        return roles
            .filter { role in
                guard let scope = projectScope else { return role.projectScope == nil }
                return role.projectScope == nil || role.projectScope == scope
            }
            .map { role in
                AgentRoleSnapshot(
                    id: role.id,
                    slug: role.slug,
                    versionTag: role.versionTag,
                    name: role.name,
                    category: role.category,
                    systemPrompt: role.systemPrompt,
                    thinkingStyle: role.thinkingStyle,
                    priorities: role.priorities,
                    outputFormat: role.outputFormat,
                    temperature: role.temperature,
                    negativeConstraints: role.negativeConstraints
                )
            }
    }

    private func fetchFirstEvaluation(responseID: UUID) -> CalibrationEvaluation? {
        let descriptor = FetchDescriptor<CalibrationEvaluation>(
            predicate: #Predicate<CalibrationEvaluation> { $0.responseID == responseID }
        )
        return (try? modelContext.fetch(descriptor))?.first
    }

    func hasChangedSinceLastRun() -> Bool {
        let descriptor = FetchDescriptor<CalibrationRun>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        guard let lastRun = (try? modelContext.fetch(descriptor))?.first,
              let completedAt = lastRun.completedAt else { return true }
        // Consider changed if any role was modified after last calibration
        let roleDescriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        let roles = (try? modelContext.fetch(roleDescriptor)) ?? []
        return roles.contains { role in
            (role.lastUsedAt ?? .distantPast) > completedAt
        }
    }

    private func hashString(_ input: String) -> String {
        let data = Data(input.utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Matrix Rebuild (forward declaration — implemented in Task 6)
    func rebuildCalibrationMatrix(run: CalibrationRun) throws { /* Task 6 */ }
}

// MARK: - Error

enum CalibrationError: Error, Sendable {
    case alreadyRunning
    case noModelsAvailable
    case noRolesFound
}
