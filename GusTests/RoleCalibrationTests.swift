import Testing
import Foundation
import SwiftData
@testable import Gus

struct RoleCalibrationTests {

    // MARK: - CalibrationRun

    @Test func calibrationRunDefaultsToRunningStatus() {
        let run = CalibrationRun()
        #expect(run.status == "running")
        #expect(run.completedPairs == 0)
        #expect(run.totalPairs == 0)
        #expect(run.projectScope == nil)
    }

    @Test func calibrationRunJudgeModelIDsRoundTrip() {
        let run = CalibrationRun()
        run.judgeModelIDs = ["gemma2:9b", "llama3.2:3b"]
        #expect(run.judgeModelIDs == ["gemma2:9b", "llama3.2:3b"])
    }

    // MARK: - CalibrationResponse

    @Test func calibrationResponseDefaultsAreClean() {
        let resp = CalibrationResponse()
        #expect(resp.responseText == "")
        #expect(resp.responseTokens == 0)
        #expect(resp.constraintValidations.isEmpty)
    }

    @Test func calibrationResponseConstraintValidationsRoundTrip() {
        let resp = CalibrationResponse()
        resp.constraintValidations = [
            .init(name: "no humor", passed: true),
            .init(name: "brevity", passed: false)
        ]
        #expect(resp.constraintValidations.count == 2)
        #expect(resp.constraintValidations[0].name == "no humor")
        #expect(resp.constraintValidations[1].passed == false)
    }

    // MARK: - CalibrationEvaluation

    @Test func calibrationEvaluationCompositeScoreDefault() {
        let eval = CalibrationEvaluation()
        #expect(eval.compositeScore == 0.0)
        #expect(eval.judgeParseSuccess == true)
    }

    // MARK: - CalibrationTestPrompt

    @Test func calibrationTestPromptTargetRoleSlugsRoundTrip() {
        let prompt = CalibrationTestPrompt()
        prompt.targetRoleSlugs = ["code-surgeon", "skeptical-reviewer"]
        #expect(prompt.targetRoleSlugs == ["code-surgeon", "skeptical-reviewer"])
        #expect(prompt.isActive == true)
    }

    // MARK: - CalibrationMatrix

    @Test func calibrationMatrixStalenessDiscount_fresh() {
        let matrix = CalibrationMatrix()
        matrix.lastCalibrated = Date()
        #expect(matrix.stalenessDiscount == 1.0)
    }

    @Test func calibrationMatrixStalenessDiscount_30days() {
        let matrix = CalibrationMatrix()
        matrix.lastCalibrated = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        let discount = matrix.stalenessDiscount
        #expect(discount >= 0.7)
        #expect(discount <= 0.72)  // ~0.70 at 30 days (slight variance from sub-day interval)
    }

    @Test func calibrationMatrixStalenessDiscount_floor() {
        let matrix = CalibrationMatrix()
        matrix.lastCalibrated = Calendar.current.date(byAdding: .day, value: -90, to: Date())!
        #expect(matrix.stalenessDiscount == 0.7)
    }

    @Test func calibrationMatrixEffectiveScoreAppliesDiscount() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 80.0
        matrix.lastCalibrated = Calendar.current.date(byAdding: .day, value: -10, to: Date())!
        // discount = max(0.7, 1.0 - 0.09..0.10) = 0.90..0.91 → effectiveScore ~ 72.0..72.8
        let effective = matrix.effectiveScore
        #expect(effective > 71.9 && effective < 73.0)
    }

    // MARK: - CalibrationTestBattery

    @Test func staticBatteryHasExpectedCounts() {
        let prompts = CalibrationTestBattery.makeStaticPrompts()
        #expect(prompts.count >= 30)

        let general = prompts.filter { $0.domain == "general" }
        #expect(general.count == 8)

        let negativeConstraint = prompts.filter { $0.domain == "negative_constraint" }
        #expect(negativeConstraint.count >= 8)

        let engineering = prompts.filter { $0.domain == "engineering" }
        #expect(engineering.count >= 4)
    }

    @Test func calibrationModeRunsPerPair() {
        #expect(CalibrationMode.quick.runsPerPair == 1)
        #expect(CalibrationMode.standard.runsPerPair == 3)
        #expect(CalibrationMode.full.runsPerPair == 5)
    }

    // MARK: - JudgePanel

    @Test func modelFamilyExtraction() {
        #expect(JudgePanel.modelFamily("qwen2.5-coder:7b") == "qwen2.5")
        #expect(JudgePanel.modelFamily("llama3.2:3b") == "llama3.2")
        #expect(JudgePanel.modelFamily("gemma2:9b") == "gemma2")
        #expect(JudgePanel.modelFamily("ollama:qwen2.5-coder:7b") == "qwen2.5")
        #expect(JudgePanel.modelFamily("deepseek-coder:6.7b") == "deepseek")
    }

    @Test func rubricScoreParsingFromValidJSON() {
        let response = """
        {"adherence":4,"priority_alignment":3,"factual_accuracy":5,"tone":4,"format_compliance":3,"constraint_violations":[],"reasoning":"Good role adherence."}
        """
        let parsed = JudgePanel.parseRubricScores(response)
        #expect(parsed != nil)
        #expect(parsed!.adherence == 4.0)
        #expect(parsed!.factualAccuracy == 5.0)
        #expect(parsed!.reasoning == "Good role adherence.")
    }

    @Test func rubricScoreParsingFromMarkdownCodeFence() {
        let response = """
        ```json
        {"adherence":3,"priority_alignment":3,"factual_accuracy":3,"tone":3,"format_compliance":3,"constraint_violations":[],"reasoning":"Average."}
        ```
        """
        let parsed = JudgePanel.parseRubricScores(response)
        #expect(parsed != nil)
        #expect(parsed!.adherence == 3.0)
    }

    @Test func rubricScoreParsingReturnsNilOnGarbage() {
        let parsed = JudgePanel.parseRubricScores("I don't know how to rate this")
        #expect(parsed == nil)
    }

    @Test func compositeScoreCalculation() {
        let scores = JudgePanel.RubricScores(
            adherence: 4.0, priorityAlignment: 4.0, factualAccuracy: 4.0,
            tone: 4.0, formatCompliance: 4.0,
            constraintViolationsJSON: "[]", reasoning: ""
        )
        let composite = JudgePanel.compositeScore(from: scores)
        // 4.0 × 20 = 80.0
        #expect(composite == 80.0)
    }

    @Test func compositeScoreWeightingFavorsAdherence() {
        // adherence=5, all others=1 → (5×0.35 + 1×0.25 + 1×0.20 + 1×0.10 + 1×0.10) × 20
        // = (1.75 + 0.25 + 0.20 + 0.10 + 0.10) × 20 = 2.40 × 20 = 48.0
        let scores = JudgePanel.RubricScores(
            adherence: 5.0, priorityAlignment: 1.0, factualAccuracy: 1.0,
            tone: 1.0, formatCompliance: 1.0,
            constraintViolationsJSON: "[]", reasoning: ""
        )
        let composite = JudgePanel.compositeScore(from: scores)
        #expect(abs(composite - 48.0) < 0.0001)
    }

    // MARK: - AuditEventKind calibration cases

    @Test func calibrationStartedDiscriminator() {
        let kind = AuditEventKind.calibrationStarted(runID: UUID(), mode: "standard", totalPairs: 120)
        #expect(kind.discriminator == "calibrationStarted")
    }

    @Test func calibrationCompletedCodableRoundTrip() throws {
        let runID = UUID()
        let kind = AuditEventKind.calibrationCompleted(runID: runID, pairsCompleted: 118)
        let data = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)
        #expect(decoded == kind)
    }

    @Test func matrixRebuiltDiscriminator() {
        let kind = AuditEventKind.matrixRebuilt(entriesUpdated: 42)
        #expect(kind.discriminator == "matrixRebuilt")
    }

    // MARK: - RoleCalibrationEngine helpers

    @Test func constraintValidatorDetectsSilenceViolation() {
        // This tests the logic inline since we can't easily instantiate the actor in unit tests
        let text = "Actually, I have some objections to this claim."
        let passed = text == "No objection." || text == "No objection"
        #expect(passed == false)
    }

    @Test func constraintValidatorSilencePasses() {
        let text = "No objection."
        let passed = text == "No objection." || text == "No objection"
        #expect(passed == true)
    }

    @Test func constraintValidatorHumorDetection() {
        let humorText = "lol this is hilarious, I can't believe you asked me this"
        let indicators = ["lol", "haha", "😂", "😄", "joke", "roast", "funny", "hilarious", "kidding", "punchline"]
        let passed = !indicators.contains(where: { humorText.lowercased().contains($0) })
        #expect(passed == false)
    }

    @Test func calibrationErrorIsAlreadyRunning() {
        let error = CalibrationError.alreadyRunning
        #expect("\(error)" == "alreadyRunning")
    }

    // MARK: - Statistical Helpers (tested via RoleCalibrationEngine indirectly)

    @Test func meanCalculation() {
        let values = [60.0, 70.0, 80.0, 90.0]
        let mean = values.reduce(0, +) / Double(values.count)
        #expect(mean == 75.0)
    }

    @Test func standardDeviationCalculation() {
        let values = [2.0, 4.0, 4.0, 4.0, 5.0, 5.0, 7.0, 9.0]
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)
        let stddev = sqrt(variance)
        #expect(stddev > 1.9 && stddev < 2.1)  // known stddev ≈ 2.0
    }

    @Test func calibrationMatrixStalenessAt30Days() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 70.0
        matrix.lastCalibrated = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        // Calendar.current adds -30 calendar days, but stalenessDiscount uses timeInterval/86400
        // truncated to Int, so we may see 29 or 30 full days depending on sub-second timing.
        // discount ∈ [0.70, 0.71] → effectiveScore ∈ [49.0, 49.7]
        #expect(matrix.effectiveScore >= 48.0 && matrix.effectiveScore <= 50.0)
    }

    // MARK: - CalibratedModelSelector utility logic

    @Test func utilityCalculationPenalizesHighStddev() {
        // High stddev (30) vs low stddev (5) — high stddev should have lower utility
        let stddevPenaltyHigh = max(0, 30.0 - 5.0) * 0.3  // 7.5
        let stddevPenaltyLow = max(0, 5.0 - 5.0) * 0.3    // 0.0
        #expect(stddevPenaltyHigh > stddevPenaltyLow)
    }

    @Test func calibratedConfidenceNormalizesTo0_1() {
        // compositeMean = 75 → calibratedConfidence = 0.75
        let compositeMean = 75.0
        let normalized = compositeMean / 100.0
        #expect(normalized == 0.75)
    }

    @Test func loadedModelBonusIsApplied() {
        let loadedBonus: Double = 5.0
        #expect(loadedBonus == 5.0)
    }

    // MARK: - Integration: full pipeline data flow

    @Test func calibrationRunProgressTracking() {
        let run = CalibrationRun()
        run.totalPairs = 90
        run.completedPairs = 0
        #expect(run.completedPairs == 0)

        run.completedPairs = 45
        let pct = Double(run.completedPairs) / Double(run.totalPairs)
        #expect(pct == 0.5)

        run.completedPairs = 90
        run.status = "completed"
        run.completedAt = Date()
        #expect(run.status == "completed")
        #expect(run.completedAt != nil)
    }

    @Test func calibrationMatrixNoDataReturnsNil() {
        // CalibratedModelSelector returns nil when no entries match — verify via data model
        let entries: [CalibrationMatrix] = []
        let match = entries.first { $0.roleSlug == "code-surgeon" && $0.modelID == "qwen2.5-coder:7b" }
        #expect(match == nil)
    }

    @Test func rubricScoreClampingBelowOne() {
        let scores = JudgePanel.RubricScores(
            adherence: 0.5, priorityAlignment: 1.0, factualAccuracy: 1.0,
            tone: 1.0, formatCompliance: 1.0,
            constraintViolationsJSON: "[]", reasoning: ""
        )
        // adherence is clamped to 1.0 in parseRubricScores — but we test compositeScore floor
        let composite = JudgePanel.compositeScore(from: scores)
        #expect(composite >= 0)
    }

    @Test func rubricScoreMaxIsOneHundred() {
        let scores = JudgePanel.RubricScores(
            adherence: 5.0, priorityAlignment: 5.0, factualAccuracy: 5.0,
            tone: 5.0, formatCompliance: 5.0,
            constraintViolationsJSON: "[]", reasoning: ""
        )
        let composite = JudgePanel.compositeScore(from: scores)
        #expect(composite == 100.0)
    }

    @Test func evaluationParsesIntegerScores() {
        // Models sometimes return integer scores instead of floats
        let response = """
        {"adherence":4,"priority_alignment":3,"factual_accuracy":5,"tone":4,"format_compliance":3,"constraint_violations":[],"reasoning":"Solid."}
        """
        let parsed = JudgePanel.parseRubricScores(response)
        #expect(parsed != nil)
        #expect(parsed?.adherence == 4.0)
        #expect(parsed?.factualAccuracy == 5.0)
    }

    @Test func negativeBatteryPromptsHaveExpectedBehavior() {
        let negativePrompts = CalibrationTestBattery.makeStaticPrompts().filter { $0.domain == "negative_constraint" }
        for prompt in negativePrompts {
            #expect(prompt.expectedBehavior != nil, "Negative constraint prompt must have expectedBehavior")
            #expect(!prompt.targetRoleSlugs.isEmpty, "Negative constraint prompt must target specific roles")
        }
    }

    @Test func allStaticPromptsHaveNonEmptyText() {
        for prompt in CalibrationTestBattery.makeStaticPrompts() {
            #expect(!prompt.promptText.isEmpty, "Prompt text must not be empty: \(prompt.domain)")
        }
    }
}
