import XCTest
import SwiftData
@testable import Gus

final class ConfirmationPatternTests: XCTestCase {

    func testAutonomyTierRawValues() {
        XCTAssertEqual(AutonomyTier.suggest.rawValue, "suggest")
        XCTAssertEqual(AutonomyTier.autoAct.rawValue, "autoAct")
        XCTAssertEqual(AutonomyTier.fullyAutonomous.rawValue, "fullyAutonomous")
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([ConfirmationPattern.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testRecordConfirmationIncrementsScoreByConfidence() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)
        pattern.recordConfirmation(aiConfidence: 0.9)
        XCTAssertEqual(pattern.confirmationCount, 1)
        XCTAssertEqual(pattern.weightedScore, 0.9, accuracy: 0.001)
        XCTAssertNotNil(pattern.lastConfirmedAt)
        pattern.recordConfirmation(aiConfidence: 0.8)
        XCTAssertEqual(pattern.confirmationCount, 2)
        XCTAssertEqual(pattern.weightedScore, 1.7, accuracy: 0.001)
    }

    func testRecordConfirmationFallsBackTo05WhenZero() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)
        pattern.recordConfirmation(aiConfidence: 0.0)
        XCTAssertEqual(pattern.weightedScore, 0.5, accuracy: 0.001)
    }

    func testUndoConfirmationDecrementsAndFloorsAtZero() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)
        pattern.recordConfirmation(aiConfidence: 0.8)
        pattern.undoConfirmation(aiConfidence: 0.8)
        XCTAssertEqual(pattern.confirmationCount, 0)
        XCTAssertEqual(pattern.weightedScore, 0.0, accuracy: 0.001)
        pattern.undoConfirmation(aiConfidence: 0.5)
        XCTAssertEqual(pattern.confirmationCount, 0)
        XCTAssertEqual(pattern.weightedScore, 0.0, accuracy: 0.001)
    }

    func testAutonomyTierBasedOnWeightedScore() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)
        XCTAssertEqual(pattern.autonomyTier, .suggest)
        pattern.weightedScore = 2.9
        XCTAssertEqual(pattern.autonomyTier, .suggest)
        pattern.weightedScore = 3.0
        XCTAssertEqual(pattern.autonomyTier, .autoAct)
        pattern.weightedScore = 5.0
        XCTAssertEqual(pattern.autonomyTier, .autoAct)
    }

    func testGusCategoryComputedProperty() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "test@example.com", senderDomain: "example.com", category: .newsletters)
        context.insert(pattern)
        XCTAssertEqual(pattern.gusCategory, .newsletters)
        pattern.gusCategory = .junk
        XCTAssertEqual(pattern.gusCategoryRaw, "junk")
    }
}
