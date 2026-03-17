import Testing
import Foundation
import SwiftData
@testable import Gus

struct ParallelSubtaskTests {

    // MARK: - ProjectTask Schema

    @Test func parentTaskIDDefaultsToNil() {
        let task = ProjectTask(title: "Test", project: makeProject())
        #expect(task.parentTaskID == nil)
        #expect(task.childTaskIDs.isEmpty)
        #expect(task.isSubtask == false)
        #expect(task.hasSubtasks == false)
    }

    @Test func childTaskIDsRoundTrip() {
        let task = ProjectTask(title: "Parent", project: makeProject())
        let id1 = UUID()
        let id2 = UUID()
        task.childTaskIDs = [id1, id2]
        #expect(task.childTaskIDs == [id1, id2])
        #expect(task.hasSubtasks == true)
    }

    @Test func parentTaskIDRoundTrip() {
        let parentID = UUID()
        let task = ProjectTask(title: "Child", project: makeProject())
        task.parentTaskID = parentID
        #expect(task.parentTaskID == parentID)
        #expect(task.isSubtask == true)
    }

    // MARK: - AuditEvent + Cost Rollup

    @Test func auditEventParentTaskIDDefaultsToNil() {
        let event = AuditEvent(kind: .taskCreated(projectID: nil, source: "test"), taskID: UUID(), personalityID: nil, modelID: nil)
        #expect(event.parentTaskID == nil)
    }

    @Test func auditEventStoresParentTaskID() {
        let parentID = UUID()
        let event = AuditEvent(kind: .taskCreated(projectID: nil, source: "subtask"), taskID: UUID(), personalityID: nil, modelID: nil, parentTaskID: parentID)
        #expect(event.parentTaskID == parentID)
    }

    @Test func totalCostForTaskTreeSumsParentAndChildCosts() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AuditEvent.self, configurations: config)
        let context = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: context)

        let parentID = UUID()
        let childID = UUID()

        ledger.record(
            .stepCompleted(stepID: UUID(), inputTokens: 100, outputTokens: 50, costCents: 10, durationSeconds: 1.0),
            taskID: parentID, personalityID: nil, modelID: nil
        )
        ledger.record(
            .stepCompleted(stepID: UUID(), inputTokens: 200, outputTokens: 100, costCents: 25, durationSeconds: 2.0),
            taskID: childID, personalityID: nil, modelID: nil,
            parentTaskID: parentID
        )

        let total = ledger.totalCost(forTaskTree: parentID)
        #expect(total == 35)
    }

    @Test func totalCostForTaskTreeReturnsZeroForEmptyTree() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AuditEvent.self, configurations: config)
        let context = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: context)

        let total = ledger.totalCost(forTaskTree: UUID())
        #expect(total == 0)
    }

    // MARK: - Helpers

    private func makeProject() -> Project {
        Project(name: "Test Project", colorHex: "#000000", weeklyGoalMinutes: 60)
    }
}
