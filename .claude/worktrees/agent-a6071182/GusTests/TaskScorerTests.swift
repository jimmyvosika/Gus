import XCTest
import SwiftData
@testable import Gus

final class TaskScorerTests: XCTestCase {
    func testUrgentTaskScoresHigher() {
        let urgent = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: true, createdAt: Date(),
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let normal = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        XCTAssertGreaterThan(TaskScorer.score(urgent), TaskScorer.score(normal))
    }

    func testOlderTaskScoresHigher() {
        let old = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false,
            createdAt: Date().addingTimeInterval(-86400 * 7), // 7 days ago
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let new = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 30, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        XCTAssertGreaterThan(TaskScorer.score(old), TaskScorer.score(new))
    }

    func testLightweightBonusDuringDay() {
        let light = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 10, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let heavy = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 10, projectPriorityBoost: 0,
            resourceWeight: .heavyweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let dayHour = 14
        XCTAssertGreaterThan(
            TaskScorer.score(light, currentHour: dayHour),
            TaskScorer.score(heavy, currentHour: dayHour)
        )
    }

    func testHeavyweightBonusDuringNight() {
        let heavy = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 10, projectPriorityBoost: 0,
            resourceWeight: .heavyweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let nightScore = TaskScorer.score(heavy, currentHour: 3)
        let dayScore = TaskScorer.score(heavy, currentHour: 14)
        XCTAssertGreaterThan(nightScore, dayScore)
    }

    func testQuickWinsPreferred() {
        let quick = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 5, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        let slow = TaskScorer.ScorableTask(
            taskID: UUID(), isUrgent: false, createdAt: Date(),
            estimatedMinutes: 120, projectPriorityBoost: 0,
            resourceWeight: .lightweight, ownerRaw: "ai", progressRaw: "fresh"
        )
        XCTAssertGreaterThan(TaskScorer.score(quick), TaskScorer.score(slow))
    }
}
