import Foundation
import SwiftData
import Testing
@testable import Gus

/// Phase E Slice 3B.1: `calibratedConfidence` uses `normalizedEffectiveQuality` / `ScoreNormalization`.
struct CalibratedModelSelectorTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([CalibrationMatrix.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func insertEntry(
        context: ModelContext,
        modelID: String,
        compositeMean: Double,
        lastCalibrated: Date = Date()
    ) {
        let m = CalibrationMatrix()
        m.roleSlug = "test-role"
        m.modelID = modelID
        m.compositeMean = compositeMean
        m.lastCalibrated = lastCalibrated
        m.constraintPassRate = 100
        m.compositeStddev = 5
        context.insert(m)
    }

    @Test func calibratedConfidenceMidScale() async throws {
        let container = try makeContainer()
        let ctx = ModelContext(container)
        insertEntry(context: ctx, modelID: "m50", compositeMean: 50)
        try ctx.save()

        let selector = CalibratedModelSelector(modelContext: ctx)
        let c = await selector.calibratedConfidence(modelID: "m50", roleSlug: "test-role", projectScope: nil)
        #expect(c != nil)
        #expect(abs(c! - 0.5) < 0.02)
    }

    @Test func calibratedConfidenceZeroAndFullScale() async throws {
        let container = try makeContainer()
        let ctx = ModelContext(container)
        insertEntry(context: ctx, modelID: "m0", compositeMean: 0)
        insertEntry(context: ctx, modelID: "m100", compositeMean: 100)
        try ctx.save()

        let selector = CalibratedModelSelector(modelContext: ctx)
        let c0 = await selector.calibratedConfidence(modelID: "m0", roleSlug: "test-role", projectScope: nil)
        let c100 = await selector.calibratedConfidence(modelID: "m100", roleSlug: "test-role", projectScope: nil)
        #expect(c0 == 0.0)
        #expect(c100 != nil && c100! >= 0.999)
    }

    @Test func calibratedConfidenceClampsAbove100() async throws {
        let container = try makeContainer()
        let ctx = ModelContext(container)
        insertEntry(context: ctx, modelID: "mHigh", compositeMean: 130)
        try ctx.save()

        let selector = CalibratedModelSelector(modelContext: ctx)
        let c = await selector.calibratedConfidence(modelID: "mHigh", roleSlug: "test-role", projectScope: nil)
        #expect(c == 1.0)
    }

    @Test func calibratedConfidenceClampsBelowZero() async throws {
        let container = try makeContainer()
        let ctx = ModelContext(container)
        insertEntry(context: ctx, modelID: "mNeg", compositeMean: -20)
        try ctx.save()

        let selector = CalibratedModelSelector(modelContext: ctx)
        let c = await selector.calibratedConfidence(modelID: "mNeg", roleSlug: "test-role", projectScope: nil)
        #expect(c == 0.0)
    }

    @Test func calibratedConfidenceNilWhenMissing() async throws {
        let container = try makeContainer()
        let ctx = ModelContext(container)
        let selector = CalibratedModelSelector(modelContext: ctx)
        let c = await selector.calibratedConfidence(modelID: "none", roleSlug: "test-role", projectScope: nil)
        #expect(c == nil)
    }

    @Test func selectModelRankingUnchangedBySlice() async throws {
        let container = try makeContainer()
        let ctx = ModelContext(container)
        let now = Date()
        insertEntry(context: ctx, modelID: "weaker", compositeMean: 50, lastCalibrated: now)
        insertEntry(context: ctx, modelID: "stronger", compositeMean: 85, lastCalibrated: now)
        try ctx.save()

        let selector = CalibratedModelSelector(modelContext: ctx)
        let rec = await selector.selectModel(roleSlug: "test-role", projectScope: nil, excludeModels: [], preferLoaded: [])
        #expect(rec != nil)
        #expect(rec?.modelID == "stronger")
        #expect(rec?.score ?? 0 > 70)
    }
}
