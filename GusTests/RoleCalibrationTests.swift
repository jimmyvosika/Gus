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
}
