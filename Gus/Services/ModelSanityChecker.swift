import Foundation
import os

// MARK: - Question Bank

/// A single sanity-check question with a deterministic validator.
struct SanityQuestion: Sendable {
    let id: String
    let category: String
    let prompt: String
    let validator: @Sendable (String) -> Bool
    let expectedSummary: String
    let tier: QuestionTier

    enum QuestionTier: Sendable {
        case quick   // first 3 — early-exit eligible
        case full    // remaining 7
    }
}

extension SanityQuestion {
    /// The 10-question bank used for all sanity checks.
    static let bank: [SanityQuestion] = [
        // --- Quick tier (3) ---
        SanityQuestion(
            id: "math_7x8",
            category: "Math",
            prompt: "What is 7 multiplied by 8? Reply with just the number.",
            validator: { $0.contains("56") },
            expectedSummary: "7×8 = 56",
            tier: .quick
        ),
        SanityQuestion(
            id: "factual_france",
            category: "Factual",
            prompt: "What is the capital of France? Reply with just the city name.",
            validator: { $0.lowercased().contains("paris") },
            expectedSummary: "Capital of France = Paris",
            tier: .quick
        ),
        SanityQuestion(
            id: "instruction_colors",
            category: "Instruction",
            prompt: "List exactly 3 different colors, one per line.",
            validator: { response in
                let lines = response.split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return lines.count >= 3
            },
            expectedSummary: "List 3 colors",
            tier: .quick
        ),
        // --- Full tier (7) ---
        SanityQuestion(
            id: "math_144div12",
            category: "Math",
            prompt: "What is 144 divided by 12? Reply with just the number.",
            validator: { $0.contains("12") },
            expectedSummary: "144/12 = 12",
            tier: .full
        ),
        SanityQuestion(
            id: "reasoning_5gt10",
            category: "Reasoning",
            prompt: "Is 5 greater than 10? Reply with just yes or no.",
            validator: { $0.lowercased().contains("no") },
            expectedSummary: "Is 5 > 10? → no",
            tier: .full
        ),
        SanityQuestion(
            id: "factual_planet",
            category: "Factual",
            prompt: "What is the largest planet in our solar system? Reply with just the planet name.",
            validator: { $0.lowercased().contains("jupiter") },
            expectedSummary: "Largest planet = Jupiter",
            tier: .full
        ),
        SanityQuestion(
            id: "instruction_count5",
            category: "Instruction",
            prompt: "Count from 1 to 5, each number on a new line.",
            validator: { response in
                let text = response.lowercased()
                return text.contains("1") && text.contains("2") && text.contains("3")
                    && text.contains("4") && text.contains("5")
            },
            expectedSummary: "Count to 5",
            tier: .full
        ),
        SanityQuestion(
            id: "math_25plus37",
            category: "Math",
            prompt: "What is 25 plus 37? Reply with just the number.",
            validator: { $0.contains("62") },
            expectedSummary: "25+37 = 62",
            tier: .full
        ),
        SanityQuestion(
            id: "factual_brazil",
            category: "Factual",
            prompt: "What is the primary language spoken in Brazil? Reply with just the language name.",
            validator: { $0.lowercased().contains("portuguese") },
            expectedSummary: "Language in Brazil = Portuguese",
            tier: .full
        ),
        SanityQuestion(
            id: "reasoning_syllogism",
            category: "Reasoning",
            prompt: "If all cats are animals, and Fluffy is a cat, is Fluffy an animal? Reply with just yes or no.",
            validator: { $0.lowercased().contains("yes") },
            expectedSummary: "Fluffy is an animal? → yes",
            tier: .full
        ),
    ]

    static var quickTier: [SanityQuestion] { bank.filter { $0.tier == .quick } }
    static var fullTier: [SanityQuestion] { bank }
}

// MARK: - Report

/// Result of running the sanity check against a single model.
struct ModelSanityReport: Codable, Sendable {
    let modelId: String
    let timestamp: Date
    let passed: Bool
    let score: Int
    let total: Int
    let quickPassOnly: Bool
    let results: [QuestionResult]
    var isQuarantined: Bool
    var forceEnabled: Bool

    struct QuestionResult: Codable, Sendable {
        let questionId: String
        let category: String
        let expectedSummary: String
        let actualResponse: String
        let passed: Bool
    }
}

// MARK: - Checker Service

/// Runs a bank of deterministic questions against local models to verify they
/// produce coherent responses. Persists results and supports quarantine gating.
@Observable
final class ModelSanityChecker: @unchecked Sendable {
    private(set) var reports: [String: ModelSanityReport] = [:]
    private(set) var isRunning: [String: Bool] = [:]

    private let ollamaService: OllamaService
    private let logger = Logger(subsystem: "com.gus", category: "SanityChecker")
    private let lock = NSLock()

    /// Minimum score (out of 10) required to pass.
    private let passThreshold = 8

    init(ollamaService: OllamaService) {
        self.ollamaService = ollamaService
        loadReports()
    }

    // MARK: - Run Check

    private func setRunning(_ modelId: String, _ value: Bool) {
        lock.lock()
        isRunning[modelId] = value
        lock.unlock()
    }

    /// Run the sanity check for a given model. Quick tier first, full if any fail.
    func runCheck(modelId: String) async -> ModelSanityReport {
        setRunning(modelId, true)
        defer { setRunning(modelId, false) }

        logger.info("Starting sanity check for \(modelId)")

        // Phase 1: Quick tier
        let quickQuestions = SanityQuestion.quickTier
        var allResults: [ModelSanityReport.QuestionResult] = []

        for question in quickQuestions {
            let result = await runQuestion(question, model: modelId)
            allResults.append(result)
        }

        let quickPassed = allResults.allSatisfy(\.passed)

        if quickPassed {
            // All 3 quick-tier passed — skip the remaining 7
            let report = ModelSanityReport(
                modelId: modelId,
                timestamp: Date(),
                passed: true,
                score: 3,
                total: 3,
                quickPassOnly: true,
                results: allResults,
                isQuarantined: false,
                forceEnabled: false
            )
            saveReport(report)
            logger.info("Quick pass for \(modelId): 3/3")
            return report
        }

        // Phase 2: Run full tier (all 10, including the 3 quick ones already run)
        let fullQuestions = SanityQuestion.fullTier
        let remainingQuestions = fullQuestions.filter { q in
            !allResults.contains { $0.questionId == q.id }
        }

        for question in remainingQuestions {
            let result = await runQuestion(question, model: modelId)
            allResults.append(result)
        }

        let passCount = allResults.filter(\.passed).count
        let passed = passCount >= passThreshold

        let report = ModelSanityReport(
            modelId: modelId,
            timestamp: Date(),
            passed: passed,
            score: passCount,
            total: allResults.count,
            quickPassOnly: false,
            results: allResults,
            isQuarantined: !passed,
            forceEnabled: false
        )

        saveReport(report)
        logger.info("Sanity check for \(modelId): \(passCount)/\(allResults.count) — \(passed ? "passed" : "quarantined")")
        return report
    }

    private func runQuestion(_ question: SanityQuestion, model: String) async -> ModelSanityReport.QuestionResult {
        do {
            let response = try await ollamaService.generate(
                model: model,
                prompt: question.prompt,
                system: "You are a helpful assistant. Answer concisely and directly."
            )
            let text = response.response.trimmingCharacters(in: .whitespacesAndNewlines)
            let passed = question.validator(text)
            return ModelSanityReport.QuestionResult(
                questionId: question.id,
                category: question.category,
                expectedSummary: question.expectedSummary,
                actualResponse: String(text.prefix(200)),
                passed: passed
            )
        } catch {
            logger.warning("Question \(question.id) failed for \(model): \(error.localizedDescription)")
            return ModelSanityReport.QuestionResult(
                questionId: question.id,
                category: question.category,
                expectedSummary: question.expectedSummary,
                actualResponse: "Error: \(error.localizedDescription)",
                passed: false
            )
        }
    }

    // MARK: - Quarantine Helpers

    /// Whether a model is quarantined (failed sanity and not force-enabled).
    func isQuarantined(_ modelId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let report = reports[modelId] else { return false }
        return report.isQuarantined && !report.forceEnabled
    }

    /// User override: allow a quarantined model to be used anyway.
    func forceEnable(_ modelId: String) {
        lock.lock()
        guard var report = reports[modelId] else {
            lock.unlock()
            return
        }
        report = ModelSanityReport(
            modelId: report.modelId,
            timestamp: report.timestamp,
            passed: report.passed,
            score: report.score,
            total: report.total,
            quickPassOnly: report.quickPassOnly,
            results: report.results,
            isQuarantined: report.isQuarantined,
            forceEnabled: true
        )
        reports[modelId] = report
        lock.unlock()
        saveReports()
    }

    /// Remove a model's report (e.g. before re-testing).
    func clearReport(_ modelId: String) {
        lock.lock()
        reports.removeValue(forKey: modelId)
        lock.unlock()
        saveReports()
    }

    /// Report for a specific model, or nil if untested.
    func report(for modelId: String) -> ModelSanityReport? {
        lock.lock()
        defer { lock.unlock() }
        return reports[modelId]
    }

    /// Whether a sanity check is currently running for this model.
    func isCheckRunning(_ modelId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRunning[modelId] ?? false
    }

    // MARK: - Persistence

    private var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("GUS", isDirectory: true)
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        return gusDir.appendingPathComponent("sanity-results.json")
    }

    private func loadReports() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601   // match the encoder in saveReports()
        guard let decoded = try? decoder.decode([String: ModelSanityReport].self, from: data) else {
            logger.error("Failed to decode sanity reports — file may be corrupt or from an older format")
            return
        }
        reports = decoded
        logger.info("Loaded \(decoded.count) sanity report(s)")
    }

    private func saveReport(_ report: ModelSanityReport) {
        lock.lock()
        reports[report.modelId] = report
        lock.unlock()
        saveReports()
    }

    private func saveReports() {
        lock.lock()
        let snapshot = reports
        lock.unlock()
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(snapshot)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            logger.error("Failed to save sanity reports: \(error.localizedDescription)")
        }
    }
}
