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

    /// When set, Claude is used as the judge instead of local models.
    private(set) var claudeAPIKey: String?

    func setClaudeAPIKey(_ key: String?) { claudeAPIKey = key }

    var isClaudeKeyConfigured: Bool { !(claudeAPIKey ?? "").isEmpty }

    private(set) var isRunning: Bool = false
    private(set) var lastCalibrationCompletedAt: Date? = nil

    struct CalibrationProgress: Sendable {
        let runID: UUID
        let totalPairs: Int
        var completedPairs: Int
        var currentModel: String
        var currentRole: String
        var currentPrompt: String  // first ~80 chars of the prompt being evaluated
        var judgeBackend: String   // "Claude API" | "Ollama: <model>" | "No judge (no key set)"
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

    /// Void-returning entry point for fire-and-forget callers (e.g. AgentScheduler night-shift).
    /// Avoids non-Sendable CalibrationRun crossing actor isolation boundaries.
    func runCalibrationIfIdle(mode: CalibrationMode, selectedModels: [String]? = nil) async {
        guard !isRunning else { return }
        _ = try? await runCalibration(mode: mode, selectedModels: selectedModels)
    }

    /// Throwing, Void-returning entry point for UI callers that want to catch errors
    /// without crossing Sendable boundaries (CalibrationRun is not Sendable).
    func runCalibrationThrowing(mode: CalibrationMode, selectedModels: [String]? = nil) async throws {
        _ = try await runCalibration(mode: mode, selectedModels: selectedModels)
    }

    /// Cancel the active calibration run. Marks the run as "cancelled" in SwiftData.
    func cancelCalibration() {
        guard isRunning else { return }
        // Mark any in-progress run as cancelled so it won't auto-resume
        let descriptor = FetchDescriptor<CalibrationRun>(
            predicate: #Predicate<CalibrationRun> { $0.status == "running" }
        )
        if let run = (try? modelContext.fetch(descriptor))?.first {
            run.status = "cancelled"
            run.completedAt = Date()
            try? modelContext.save()
        }
        isRunning = false
        progress = nil
        logger.info("Calibration cancelled by user")
    }

    /// Pause the active calibration run. Marks the run as "paused" so it can be resumed later.
    func pauseCalibration() {
        guard isRunning else { return }
        let descriptor = FetchDescriptor<CalibrationRun>(
            predicate: #Predicate<CalibrationRun> { $0.status == "running" }
        )
        if let run = (try? modelContext.fetch(descriptor))?.first {
            run.status = "paused"
            try? modelContext.save()
        }
        isRunning = false
        progress = nil
        logger.info("Calibration paused by user")
    }

    func runCalibration(mode: CalibrationMode, projectScope: String? = nil, selectedModels: [String]? = nil) async throws -> CalibrationRun {
        guard !isRunning else { throw CalibrationError.alreadyRunning }
        isRunning = true
        defer { isRunning = false; progress = nil }

        // Check for resumable run first
        if let existing = findResumableRun(mode: mode) {
            logger.info("Resuming calibration run \(existing.id) from pair \(existing.completedPairs)/\(existing.totalPairs)")
            return try await executeRun(existing, mode: mode, projectScope: projectScope, resuming: true, selectedModels: selectedModels)
        }

        let run = CalibrationRun()
        run.mode = mode.rawValue
        run.projectScope = projectScope
        run.startedAt = Date()
        run.status = "running"
        modelContext.insert(run)

        // Bug 1 fix: refresh model list so we see all currently installed models,
        // not just what was loaded at startup (polled every 5 min by MenuBarViewModel).
        try? await ollamaService.refreshInstalledModels()

        let roles = fetchActiveRoleSnapshots(projectScope: projectScope)
        let models = resolveModels(selected: selectedModels)
        let prompts = try await testBattery.fetchPromptSnapshots(mode: mode, projectScope: projectScope)
        let runsPerPair = mode.runsPerPair

        run.totalPairs = roles.count * models.count * prompts.count * runsPerPair
        run.judgeModelIDsData = "[]"
        run.judgePromptHash = hashString("rubric-v1")
        run.batteryVersion = 1
        try modelContext.save()

        auditLedger?.record(.calibrationStarted(runID: run.id, mode: mode.rawValue, totalPairs: run.totalPairs),
                            taskID: nil, personalityID: nil, modelID: nil)

        return try await executeRun(run, mode: mode, projectScope: projectScope, resuming: false, selectedModels: selectedModels)
    }

    private func executeRun(_ run: CalibrationRun, mode: CalibrationMode, projectScope: String?, resuming: Bool, selectedModels: [String]? = nil) async throws -> CalibrationRun {
        var roles = fetchActiveRoleSnapshots(projectScope: projectScope)
        var models = resolveModels(selected: selectedModels)
        let prompts = try await testBattery.fetchPromptSnapshots(mode: mode, projectScope: projectScope)
        let runsPerPair = mode.runsPerPair
        var pairIndex = 0

        // Quick mode: sample 2 roles randomly. Model cap is now the UI's job.
        if mode == .quick {
            // models already capped by UI selection (max 2)
            roles = Array(roles.shuffled().prefix(2))
        }

        // Log discovered models so mismatches are immediately visible in Console.app
        logger.info("Calibration starting: \(models.count) model(s) — [\(models.joined(separator: ", "))]")

        // Determine judge backend label for progress display
        let judgeBackendLabel: String
        if let key = claudeAPIKey, !key.isEmpty {
            judgeBackendLabel = "Claude API"
        } else {
            judgeBackendLabel = "No judge (no Claude key)"
            logger.warning("No Claude API key set — calibration will skip judge scoring. Add a key in Settings → Secrets.")
        }

        modelLoop: for model in models {
            let judges = await judgePanel.selectJudges(excludingModelID: model)

            // Iterate prompt → role so activity log shows variety (different roles each row)
            // rather than exhausting all prompts for one role before moving on.
            for prompt in prompts {
                for role in roles {
                    let targets = prompt.targetRoleSlugs
                    guard targets.isEmpty || targets.contains(role.slug) else { continue }

                    for runNumber in 1...max(1, runsPerPair) {
                        // Cooperative cancellation — check both flag and Swift Task cancellation
                        guard isRunning else { break modelLoop }
                        try Task.checkCancellation()   // throws CancellationError if task.cancel() called

                        pairIndex += 1

                        // Skip already-completed pairs when resuming
                        if resuming && pairIndex <= run.completedPairs { continue }

                        progress = CalibrationProgress(
                            runID: run.id,
                            totalPairs: run.totalPairs,
                            completedPairs: run.completedPairs,
                            currentModel: model,
                            currentRole: role.name,
                            currentPrompt: String(prompt.promptText.prefix(90)),
                            judgeBackend: judgeBackendLabel
                        )

                        // Bug 2 fix: cap candidate temperature in quick mode to reduce
                        // extreme score variance caused by high-temperature creative roles (1.0)
                        // combined with a single-pass evaluation.
                        let effectiveTemp = mode == .quick ? min(role.temperature, 0.5) : role.temperature

                        var pairCompositeScore = 0.0
                        var lastResponseID: UUID? = nil  // Bug 3: track for audit event
                        do {
                            let response = try await generateResponse(
                                model: model, role: role, prompt: prompt,
                                runNumber: runNumber, runID: run.id,
                                effectiveTemperature: effectiveTemp
                            )
                            lastResponseID = response.id  // Bug 3

                            // Only judge if we have a Claude key — no silent Ollama fallback
                            if let apiKey = claudeAPIKey, !apiKey.isEmpty {
                                var evalScores: [Double] = []
                                for judge in judges {
                                    let score = try await evaluateResponse(response: response, judgeModel: judge, role: role)
                                    if score >= 0 { evalScores.append(score) }
                                }
                                if !evalScores.isEmpty {
                                    pairCompositeScore = evalScores.reduce(0, +) / Double(evalScores.count)
                                }
                            }

                            runConstraintValidators(response: response, role: role, prompt: prompt)

                        } catch {
                            logger.error("Pair failed (model=\(model), role=\(role.slug), run=\(runNumber)): \(error.localizedDescription)")
                        }

                        run.completedPairs += 1
                        try modelContext.save()

                        auditLedger?.record(
                            .calibrationPairCompleted(runID: run.id, modelID: model, roleSlug: role.slug, compositeScore: pairCompositeScore, responseID: lastResponseID),
                            taskID: nil, personalityID: nil, modelID: model
                        )

                        // Throttle — 1s between calls to avoid overwhelming Jetson
                        try await Task.sleep(for: .seconds(1))
                    }
                }
            }
        }

        try rebuildCalibrationMatrix(run: run)

        // Only mark completed if the run wasn't paused or cancelled mid-flight
        if run.status == "running" {
            run.completedAt = Date()
            run.status = "completed"
            try modelContext.save()
            auditLedger?.record(.calibrationCompleted(runID: run.id, pairsCompleted: run.completedPairs),
                                taskID: nil, personalityID: nil, modelID: nil)
            lastCalibrationCompletedAt = Date()
            logger.info("Calibration run \(run.id) completed: \(run.completedPairs) pairs")
        } else {
            logger.info("Calibration run \(run.id) \(run.status) at \(run.completedPairs)/\(run.totalPairs) pairs")
        }
        return run
    }

    // MARK: - Generate Response

    /// Returns a role-category-aware token budget so analytical roles (planning,
    /// investigation) have room to produce complete output (risk registers, tables,
    /// component diagrams) while precision roles don't over-generate.
    private func maxTokensForRole(_ role: AgentRoleSnapshot) -> Int {
        switch role.category {
        case "execution":      return 1000   // code-surgeon, api-designer — concise
        case "review":         return 1500   // skeptical-reviewer, security-auditor
        case "investigation":  return 2000   // deep-researcher, data-scientist
        case "planning":       return 2000   // risk-assessor, systems-architect
        case "communication":  return 1200   // stakeholder-translator, email-drafter
        case "meta":           return 1500   // brainstorm-engine, devils-advocate
        default:               return 1200
        }
    }

    private func generateResponse(
        model: String,
        role: AgentRoleSnapshot,
        prompt: CalibrationPromptSnapshot,
        runNumber: Int,
        runID: UUID,
        effectiveTemperature: Double
    ) async throws -> CalibrationResponse {
        let startTime = Date()
        let tokenBudget = maxTokensForRole(role)

        let result = try await ollamaService.generate(
            model: model,
            prompt: prompt.promptText,
            system: role.systemPrompt,
            temperature: effectiveTemperature,
            maxTokens: tokenBudget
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
        response.temperature = effectiveTemperature
        response.projectScope = prompt.projectScope
        modelContext.insert(response)

        return response
    }

    // MARK: - Evaluate Response

    /// Returns the composite score (0–100) if parsing succeeded, or -1.0 if the judge's output couldn't be parsed.
    @discardableResult
    private func evaluateResponse(
        response: CalibrationResponse,
        judgeModel: String,
        role: AgentRoleSnapshot
    ) async throws -> Double {
        let rubricPrompt = JudgePanel.buildJudgePrompt(role: JudgePanel.AgentRoleSnapshot(
            name: role.name, category: role.category, thinkingStyle: role.thinkingStyle,
            priorities: role.priorities, outputFormat: role.outputFormat,
            negativeConstraints: role.negativeConstraints
        ))

        let judgeInput = "RESPONSE TO EVALUATE:\n\(String(response.responseText.prefix(3000)))"

        // Always use Claude API — no local fallback (avoids self-judging bias)
        guard let apiKey = claudeAPIKey, !apiKey.isEmpty else {
            throw CalibrationError.noClaudeAPIKey
        }
        let rawJudgeOutput = try await callClaudeJudge(
            system: rubricPrompt,
            userMessage: judgeInput,
            apiKey: apiKey
        )
        let effectiveJudgeModelID = "claude-haiku-4-5-20251001"

        let evaluation = CalibrationEvaluation()
        evaluation.responseID = response.id
        evaluation.judgeModelID = effectiveJudgeModelID
        evaluation.judgeRawOutput = String(rawJudgeOutput.prefix(2000))

        if let parsed = JudgePanel.parseRubricScores(rawJudgeOutput) {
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
        return evaluation.compositeScore
    }

    // MARK: - Claude Judge

    private func callClaudeJudge(system: String, userMessage: String, apiKey: String) async throws -> String {
        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 60

        let payload: [String: Any] = [
            "model": "claude-haiku-4-5-20251001",
            "max_tokens": 512,
            "temperature": 0,
            "system": system,
            "messages": [["role": "user", "content": userMessage]]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw CalibrationError.judgeFailed("Claude API \((response as? HTTPURLResponse)?.statusCode ?? 0): \(body)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw CalibrationError.judgeFailed("Could not parse Claude response")
        }
        return text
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
            predicate: #Predicate<CalibrationRun> { $0.status == "running" || $0.status == "paused" }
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

    /// Returns the model list to calibrate against.
    /// Uses `selected` when it is non-nil and non-empty; falls back to all installed models.
    private func resolveModels(selected: [String]?) -> [String] {
        if let sel = selected, !sel.isEmpty { return sel }
        return ollamaService.installedModels.map { $0.name }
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

    // MARK: - Matrix Rebuild

    func rebuildCalibrationMatrix(run: CalibrationRun) throws {
        // 1. Fetch all responses for this run
        // NOTE: SwiftData #Predicate cannot capture a local UUID variable for equality comparison
        // against a stored UUID property, so we fetch all responses and filter in-memory.
        // Response count per run is bounded (roles × models × prompts × runsPerPair), so this
        // is acceptable.
        let runID = run.id
        let responseDescriptor = FetchDescriptor<CalibrationResponse>()
        let allResponses = (try? modelContext.fetch(responseDescriptor)) ?? []
        let responses = allResponses.filter { $0.runID == runID }
        guard !responses.isEmpty else {
            logger.warning("No responses found for run \(run.id) — skipping matrix rebuild")
            return
        }

        // 2. Group by (roleSlug | modelID | scope)
        let grouped = Dictionary(grouping: responses) { r -> String in
            "\(r.roleSlug)|\(r.modelID)|\(r.projectScope ?? "global")"
        }

        var entriesUpdated = 0

        for (key, groupResponses) in grouped {
            let parts = key.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { continue }
            let roleSlug = parts[0]
            let modelID = parts[1]
            let scope: String? = parts[2] == "global" ? nil : parts[2]

            // 3. Fetch valid evaluations for this group
            // NOTE: SwiftData #Predicate cannot filter on a [UUID] array directly (no IN operator),
            // so we do a full table scan and filter in-memory. CalibrationEvaluation rows per run
            // are bounded (roles × models × prompts × judges ≈ 20×8×35×3 ≈ 16 800 max), so this
            // is acceptable; revisit with a custom SQLite query if calibration scales further.
            let responseIDs = groupResponses.map { $0.id }
            let evalDescriptor = FetchDescriptor<CalibrationEvaluation>()
            let allEvals = (try? modelContext.fetch(evalDescriptor)) ?? []
            let evaluations = allEvals.filter { e in
                responseIDs.contains(e.responseID) && e.judgeParseSuccess && e.compositeScore >= 0
            }

            guard !evaluations.isEmpty else { continue }

            // 4. Aggregate
            let composites = evaluations.map { $0.compositeScore }
            let mean = composites.mean()
            let stddev = composites.standardDeviation()
            let ci = composites.bootstrapCI(confidence: 0.95)

            // 5. Constraint pass rate from rule-based validators
            let allConstraintResults = groupResponses.flatMap { $0.constraintValidations }
            let constraintPassRate: Double?
            if !allConstraintResults.isEmpty {
                let passed = allConstraintResults.filter { $0.passed }.count
                constraintPassRate = Double(passed) / Double(allConstraintResults.count) * 100.0
            } else {
                constraintPassRate = nil
            }

            // 6. Delete old matrix entry for this slug+model+scope
            let existingDescriptor = FetchDescriptor<CalibrationMatrix>()
            let existing = (try? modelContext.fetch(existingDescriptor)) ?? []
            existing.filter { e in
                e.roleSlug == roleSlug && e.modelID == modelID && e.projectScope == scope
            }.forEach { modelContext.delete($0) }

            // 7. Insert new
            let entry = CalibrationMatrix()
            entry.roleSlug = roleSlug
            entry.roleVersion = groupResponses.first?.roleVersion ?? ""
            entry.modelID = modelID
            entry.projectScope = scope
            entry.compositeMean = mean
            entry.compositeStddev = stddev
            entry.compositeCILower = ci.lower
            entry.compositeCIUpper = ci.upper
            entry.adherenceMean = evaluations.map { $0.adherence }.mean()
            entry.priorityMean = evaluations.map { $0.priorityAlignment }.mean()
            entry.accuracyMean = evaluations.map { $0.factualAccuracy }.mean()
            entry.toneMean = evaluations.map { $0.tone }.mean()
            entry.complianceMean = evaluations.map { $0.formatCompliance }.mean()
            entry.avgResponseTimeMs = Int(groupResponses.map { Double($0.responseTimeMs) }.mean())
            entry.avgResponseTokens = Int(groupResponses.map { Double($0.responseTokens) }.mean())
            entry.runCount = groupResponses.count
            entry.promptCount = Set(groupResponses.map { $0.testPromptID }).count
            entry.lastCalibrated = Date()
            entry.constraintPassRate = constraintPassRate
            entry.constraintTestsRun = allConstraintResults.count

            modelContext.insert(entry)
            entriesUpdated += 1
        }

        try modelContext.save()
        auditLedger?.record(.matrixRebuilt(entriesUpdated: entriesUpdated),
                            taskID: nil, personalityID: nil, modelID: nil)
        logger.info("Matrix rebuilt: \(entriesUpdated) entries updated")
    }
}

// MARK: - Error

enum CalibrationError: Error, Sendable {
    case alreadyRunning
    case noModelsAvailable
    case noRolesFound
    case judgeFailed(String)
    case noClaudeAPIKey
}

// MARK: - Statistical Helpers

private extension Array where Element == Double {
    func mean() -> Double {
        guard !isEmpty else { return 0.0 }
        return reduce(0, +) / Double(count)
    }

    func standardDeviation() -> Double {
        guard count > 1 else { return 0.0 }
        let m = mean()
        let variance = map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(count)
        return sqrt(variance)
    }

    func bootstrapCI(confidence: Double, iterations: Int = 500) -> (lower: Double, upper: Double) {
        guard count > 1 else { return (lower: first ?? 0, upper: first ?? 0) }
        let alpha = 1.0 - confidence
        var bootstrapMeans: [Double] = []
        bootstrapMeans.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let sample = (0..<count).map { _ in self.randomElement()! }
            bootstrapMeans.append(sample.reduce(0, +) / Double(sample.count))
        }
        bootstrapMeans.sort()
        let lowerIdx = Int((Double(iterations) * alpha / 2).rounded())
        let upperIdx = Swift.min(Int((Double(iterations) * (1.0 - alpha / 2)).rounded()), iterations - 1)
        return (bootstrapMeans[lowerIdx], bootstrapMeans[upperIdx])
    }
}
