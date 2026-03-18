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

@MainActor
struct OutcomeTrackerActorTests {

    private func makeTracker() -> (OutcomeTracker, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let schema = Schema([OutcomeRecord.self, CalibrationMatrix.self, AuditEvent.self])
        let container = try! ModelContainer(for: schema, configurations: config)
        let ctx = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: ctx)
        let tracker = OutcomeTracker(modelContext: ctx, auditLedger: ledger)
        return (tracker, ctx)
    }

    @Test func recordOutcomeCreatesRecord() async throws {
        let (tracker, ctx) = makeTracker()
        await tracker.recordOutcome(
            taskID: UUID(),
            modelID: "llama3.2",
            roleSlug: "software-engineer",
            signal: .accepted
        )
        let records = try ctx.fetch(FetchDescriptor<OutcomeRecord>())
        #expect(records.count == 1)
        #expect(records[0].signalRaw == "accepted")
        #expect(records[0].modelID == "llama3.2")
        #expect(records[0].isAggregated == false)
    }

    @Test func aggregateOutcomesUpdatesMatrix() async throws {
        let (tracker, ctx) = makeTracker()
        let tid = UUID()
        await tracker.recordOutcome(taskID: tid, modelID: "gemma3:12b", roleSlug: "product-manager", signal: .accepted)
        await tracker.recordOutcome(taskID: tid, modelID: "gemma3:12b", roleSlug: "product-manager", signal: .edited)

        await tracker.aggregateOutcomes()

        let matrices = try ctx.fetch(FetchDescriptor<CalibrationMatrix>())
        #expect(matrices.count == 1)
        let m = matrices[0]
        #expect(m.feedbackCount == 2)
        #expect(m.feedbackScore != nil)
        // first record: feedbackScore = 100.0
        // second record: rolling avg = 100 * (1/(1+1)) + 60 * (1/(1+1)) = 50 + 30 = 80.0
        #expect(abs(m.feedbackScore! - 80.0) < 0.01)

        let records = try ctx.fetch(FetchDescriptor<OutcomeRecord>())
        #expect(records.allSatisfy { $0.isAggregated == true })
    }

    @Test func aggregateOutcomesSkipsEmptyModelID() async throws {
        let (tracker, ctx) = makeTracker()
        // Record with empty modelID (unknown attribution)
        await tracker.recordOutcome(taskID: UUID(), modelID: "", roleSlug: "software-engineer", signal: .accepted)
        await tracker.aggregateOutcomes()

        let matrices = try ctx.fetch(FetchDescriptor<CalibrationMatrix>())
        #expect(matrices.isEmpty)

        // Record is still marked aggregated (so we don't reprocess)
        let records = try ctx.fetch(FetchDescriptor<OutcomeRecord>())
        #expect(records.allSatisfy { $0.isAggregated == true })
    }

    @Test func aggregateOutcomesIsIdempotent() async throws {
        let (tracker, ctx) = makeTracker()
        await tracker.recordOutcome(taskID: UUID(), modelID: "claude-3-5-sonnet", roleSlug: "writer", signal: .accepted)
        await tracker.aggregateOutcomes()
        await tracker.aggregateOutcomes() // second call should process nothing new

        let matrices = try ctx.fetch(FetchDescriptor<CalibrationMatrix>())
        #expect(matrices[0].feedbackCount == 1) // still 1, not 2
    }

    @Test func aggregateOutcomesComputesBlendedScoreAt10Outcomes() async throws {
        let (tracker, ctx) = makeTracker()
        // Seed a CalibrationMatrix with compositeMean=80
        let matrix = CalibrationMatrix()
        matrix.modelID = "gemma3:12b"
        matrix.roleSlug = "product-manager"
        matrix.compositeMean = 80.0
        ctx.insert(matrix)
        try ctx.save()

        // Record 10 accepted outcomes (weight 1.0, quality 100)
        for _ in 0..<10 {
            await tracker.recordOutcome(
                taskID: UUID(),
                modelID: "gemma3:12b",
                roleSlug: "product-manager",
                signal: .accepted
            )
        }
        await tracker.aggregateOutcomes()

        let matrices = try ctx.fetch(FetchDescriptor<CalibrationMatrix>())
        let m = matrices.first { $0.roleSlug == "product-manager" }!
        #expect(m.feedbackCount == 10)
        #expect(m.blendedScore != nil)
        // feedbackWeight = min(0.6, 10/100) = 0.1
        // blended = 0.1 * 100 + 0.9 * 80 = 10 + 72 = 82.0
        #expect(abs(m.blendedScore! - 82.0) < 0.01)
    }
}
