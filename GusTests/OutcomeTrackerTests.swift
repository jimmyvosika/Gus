import Testing
import Foundation
import SwiftData
@testable import Gus

struct OutcomeTrackerTests {

    // MARK: - OutcomeSignal

    @Test func outcomeSignalRawValues() {
        #expect(OutcomeSignal.accepted.rawValue == "accepted")
        #expect(OutcomeSignal.reopened.rawValue == "reopened")
        #expect(OutcomeSignal.corrected.rawValue == "corrected")
        #expect(OutcomeSignal.edited.rawValue == "edited")
        #expect(OutcomeSignal.ignored.rawValue == "ignored")
    }

    @Test func outcomeSignalQualityScores() {
        #expect(OutcomeSignal.accepted.qualityScore == 100.0)
        #expect(OutcomeSignal.edited.qualityScore == 60.0)
        #expect(OutcomeSignal.ignored.qualityScore == 50.0)
        #expect(OutcomeSignal.corrected.qualityScore == 30.0)
        #expect(OutcomeSignal.reopened.qualityScore == 10.0)
    }

    // MARK: - OutcomeRecord

    @Test func outcomeRecordDefaultsAreClean() {
        let record = OutcomeRecord()
        #expect(record.signalRaw == "accepted")
        #expect(record.weight == 1.0)
        #expect(record.isAggregated == false)
        #expect(record.modelID == "")
        #expect(record.roleSlug == "")
        #expect(record.projectScope == nil)
    }

    @Test func outcomeRecordSignalRoundTrip() {
        let record = OutcomeRecord()
        record.signal = .corrected
        #expect(record.signal == .corrected)
        #expect(record.signalRaw == "corrected")
    }

    @Test func outcomeRecordSignalDefaultsToAcceptedForUnknownRaw() {
        let record = OutcomeRecord()
        record.signalRaw = "not_a_real_signal"
        #expect(record.signal == .accepted)
    }

    // MARK: - CalibrationMatrix blending

    @Test func blendedScoreIsNilUnderMinOutcomes() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 75.0
        matrix.feedbackScore = 90.0
        matrix.feedbackCount = 9  // one below threshold
        matrix.recomputeBlendedScore()
        #expect(matrix.blendedScore == nil)
    }

    @Test func blendedScoreAppliedAtMinOutcomes() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 75.0
        matrix.feedbackScore = 100.0
        matrix.feedbackCount = 10  // exactly at threshold
        matrix.recomputeBlendedScore()
        // feedbackWeight = min(0.6, 10/100) = 0.1
        // blended = 0.1 * 100 + 0.9 * 75 = 10 + 67.5 = 77.5
        let blended = matrix.blendedScore
        #expect(blended != nil)
        #expect(abs(blended! - 77.5) < 0.01)
    }

    @Test func blendedScoreCapsAt60Percent() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 50.0
        matrix.feedbackScore = 100.0
        matrix.feedbackCount = 200  // well above 100 cap
        matrix.recomputeBlendedScore()
        // feedbackWeight = min(0.6, 200/100) = 0.6
        // blended = 0.6 * 100 + 0.4 * 50 = 60 + 20 = 80.0
        let blended = matrix.blendedScore
        #expect(blended != nil)
        #expect(abs(blended! - 80.0) < 0.01)
    }

    @Test func blendedScoreIsNilWhenFeedbackScoreIsNil() {
        let matrix = CalibrationMatrix()
        matrix.compositeMean = 75.0
        matrix.feedbackScore = nil
        matrix.feedbackCount = 50
        matrix.recomputeBlendedScore()
        #expect(matrix.blendedScore == nil)
    }

    @Test func effectiveScorePrefersBlendedScore() {
        let matrix = CalibrationMatrix()
        matrix.lastCalibrated = Date()  // fresh — stalenessDiscount = 1.0
        matrix.compositeMean = 60.0
        matrix.feedbackScore = 90.0
        matrix.feedbackCount = 20
        matrix.recomputeBlendedScore()
        // feedbackWeight = min(0.6, 20/100) = 0.2
        // blended = 0.2 * 90 + 0.8 * 60 = 18 + 48 = 66.0
        // effectiveScore = blendedScore * 1.0 = 66.0
        #expect(abs(matrix.effectiveScore - 66.0) < 0.01)
    }
}
