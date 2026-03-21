import Foundation
import SwiftData
import Testing
@testable import Gus

struct ScoreNormalizationTests {

    // MARK: - Percent 0–100 → 0–1

    @Test func percent100Anchors() {
        #expect(ScoreNormalization.unitIntervalFromPercent100(100) == 1.0)
        #expect(ScoreNormalization.unitIntervalFromPercent100(50) == 0.5)
        #expect(ScoreNormalization.unitIntervalFromPercent100(0) == 0.0)
    }

    @Test func percent100Clamps() {
        #expect(ScoreNormalization.unitIntervalFromPercent100(150) == 1.0)
        #expect(ScoreNormalization.unitIntervalFromPercent100(-10) == 0.0)
    }

    @Test func optionalPercent100() {
        #expect(ScoreNormalization.unitIntervalFromOptionalPercent100(nil) == nil)
        #expect(ScoreNormalization.unitIntervalFromOptionalPercent100(80)! == 0.8)
    }

    @Test func percent100Monotonic() {
        let inputs: [Double] = [0, 10, 25, 50, 75, 100]
        var last = -1.0
        for x in inputs {
            let y = ScoreNormalization.unitIntervalFromPercent100(x)
            #expect(y >= last)
            last = y
        }
    }

    // MARK: - Judge 1–10 → 0–1

    @Test func judge1To10Endpoints() {
        #expect(ScoreNormalization.unitIntervalFromJudgeScore1To10(1) == 0.0)
        #expect(ScoreNormalization.unitIntervalFromJudgeScore1To10(10) == 1.0)
        let mid = ScoreNormalization.unitIntervalFromJudgeScore1To10(5)
        #expect(abs(mid - 4.0 / 9.0) < 1e-9)
    }

    @Test func judge1To10Clamps() {
        #expect(ScoreNormalization.unitIntervalFromJudgeScore1To10(0) == 0.0)
        #expect(ScoreNormalization.unitIntervalFromJudgeScore1To10(11) == 1.0)
    }

    @Test func judge1To10Monotonic() {
        var last = -1.0
        for s in 1...10 {
            let y = ScoreNormalization.unitIntervalFromJudgeScore1To10(s)
            #expect(y >= last)
            last = y
        }
    }

    // MARK: - Rubric 1–5 → 0–1

    @Test func rubric1To5Endpoints() {
        #expect(ScoreNormalization.unitIntervalFromRubric1To5(1.0) == 0.0)
        #expect(ScoreNormalization.unitIntervalFromRubric1To5(5.0) == 1.0)
        #expect(ScoreNormalization.unitIntervalFromRubric1To5(3.0) == 0.5)
    }

    @Test func rubric1To5Clamps() {
        #expect(ScoreNormalization.unitIntervalFromRubric1To5(0.0) == 0.0)
        #expect(ScoreNormalization.unitIntervalFromRubric1To5(6.0) == 1.0)
    }

    // MARK: - OutcomeSignal

    @Test func outcomeSignalQualityUnitInterval() {
        #expect(OutcomeSignal.accepted.qualityUnitInterval == 1.0)
        #expect(OutcomeSignal.ignored.qualityUnitInterval == 0.5)
        #expect(OutcomeSignal.reopened.qualityUnitInterval == 0.1)
    }

    // MARK: - CalibrationScore

    @Test func calibrationScoreNormalizedJudge() {
        let low = CalibrationScore(
            id: UUID(), personalityID: "p", modelID: "m", score: 1,
            testResponse: "", judgeResponse: "", testedAt: Date()
        )
        let high = CalibrationScore(
            id: UUID(), personalityID: "p", modelID: "m", score: 10,
            testResponse: "", judgeResponse: "", testedAt: Date()
        )
        #expect(low.normalizedJudgeScore == 0.0)
        #expect(high.normalizedJudgeScore == 1.0)
    }

    // MARK: - CalibrationMatrix (in-memory, no persistence)

    @Test func calibrationMatrixNormalizedEffectiveQuality() {
        let m = CalibrationMatrix()
        m.compositeMean = 80
        m.blendedScore = nil
        m.lastCalibrated = Date()
        let n = m.normalizedEffectiveQuality
        #expect(abs(n - 0.8 * m.stalenessDiscount) < 0.02)
    }

    @Test func calibrationMatrixNormalizedOptionalFields() {
        let m = CalibrationMatrix()
        m.feedbackScore = 40
        m.constraintPassRate = 90
        #expect(m.normalizedFeedbackQuality == 0.4)
        #expect(m.normalizedConstraintPassRate == 0.9)
    }

    // MARK: - CalibrationEvaluation

    @Test func calibrationEvaluationNormalizedComposite() {
        let e = CalibrationEvaluation()
        e.compositeScore = 25
        #expect(e.normalizedCompositeScore == 0.25)
    }

    @Test func calibrationEvaluationRubricDimensions() {
        let e = CalibrationEvaluation()
        e.adherence = 1
        e.priorityAlignment = 5
        e.factualAccuracy = 3
        #expect(e.normalizedAdherence == 0.0)
        #expect(e.normalizedPriorityAlignment == 1.0)
        #expect(e.normalizedFactualAccuracy == 0.5)
    }
}
