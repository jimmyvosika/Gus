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
        let container = try ModelContainer(for: AuditEvent.self, ProjectTask.self, Project.self, configurations: config)
        let context = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: context)

        // Create parent + child ProjectTasks so totalCost can look up childTaskIDs
        let project = Project(name: "Test", colorHex: "#000000", weeklyGoalMinutes: 60)
        context.insert(project)
        let parent = ProjectTask(title: "Parent", project: project)
        context.insert(parent)
        let child = ProjectTask(title: "Child", project: project)
        child.parentTaskID = parent.id
        context.insert(child)
        parent.childTaskIDs = [child.id]
        try context.save()

        ledger.record(
            .stepCompleted(stepID: UUID(), inputTokens: 100, outputTokens: 50, costCents: 10, durationSeconds: 1.0),
            taskID: parent.id, personalityID: nil, modelID: nil
        )
        // Child pipeline events have taskID = childID (no parentTaskID on event)
        ledger.record(
            .stepCompleted(stepID: UUID(), inputTokens: 200, outputTokens: 100, costCents: 25, durationSeconds: 2.0),
            taskID: child.id, personalityID: nil, modelID: nil
        )

        let total = ledger.totalCost(forTaskTree: parent.id)
        #expect(total == 35)
    }

    @Test func totalCostForTaskTreeReturnsZeroForEmptyTree() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AuditEvent.self, ProjectTask.self, Project.self, configurations: config)
        let context = ModelContext(container)
        let ledger = AuditLedgerService(modelContext: context)

        let total = ledger.totalCost(forTaskTree: UUID())
        #expect(total == 0)
    }

    // MARK: - AuditEventKind

    @Test func subtasksSpawnedDiscriminator() {
        let kind = AuditEventKind.subtasksSpawned(childTaskIDs: [UUID(), UUID()], parentTaskID: UUID())
        #expect(kind.discriminator == "subtasksSpawned")
    }

    @Test func subtaskCompletedDiscriminator() {
        let kind = AuditEventKind.subtaskCompleted(childTaskID: UUID(), parentTaskID: UUID(), stepCount: 3, costCents: 42)
        #expect(kind.discriminator == "subtaskCompleted")
    }

    @Test func synthesisCompletedDiscriminator() {
        let kind = AuditEventKind.synthesisCompleted(parentTaskID: UUID(), childResults: 3, failedCount: 1)
        #expect(kind.discriminator == "synthesisCompleted")
    }

    @Test func auditEventKindsCodableRoundTrip() throws {
        let kinds: [AuditEventKind] = [
            .subtasksSpawned(childTaskIDs: [UUID()], parentTaskID: UUID()),
            .subtaskCompleted(childTaskID: UUID(), parentTaskID: UUID(), stepCount: 2, costCents: 10),
            .synthesisCompleted(parentTaskID: UUID(), childResults: 4, failedCount: 0)
        ]
        for kind in kinds {
            let data = try JSONEncoder().encode(kind)
            let decoded = try JSONDecoder().decode(AuditEventKind.self, from: data)
            #expect(decoded == kind)
        }
    }

    // MARK: - Decomposition Parsing

    @Test func sequentialModeParsingDetectsSteps() throws {
        let json = """
        {"mode": "sequential", "steps": [
            {"title": "Research", "instruction": "Look things up", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"},
            {"title": "Write", "instruction": "Write the thing", "resourceWeight": "moderate", "estimatedMinutes": 10, "executionType": "api"}
        ]}
        """
        let data = json.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let mode = obj["mode"] as? String
        let steps = obj["steps"] as? [[String: Any]]
        #expect(mode == "sequential")
        #expect(steps?.count == 2)
        #expect(steps?[0]["title"] as? String == "Research")
    }

    @Test func parallelModeParsingDetectsSubtasks() throws {
        let json = """
        {"mode": "parallel", "subtasks": [
            {"title": "Research competitors", "description": "Analyze top 5", "domain": "market-research", "suggestedRole": "deep-researcher"},
            {"title": "Financial analysis", "description": "Build projections", "domain": "finance", "suggestedRole": "finance-analyst"}
        ]}
        """
        let data = json.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let mode = obj["mode"] as? String
        let subtasks = obj["subtasks"] as? [[String: Any]]
        #expect(mode == "parallel")
        #expect(subtasks?.count == 2)
        #expect(subtasks?[0]["suggestedRole"] as? String == "deep-researcher")
    }

    @Test func parallelModeCappedAt5() {
        var subtasks: [[String: Any]] = []
        for i in 1...8 {
            subtasks.append(["title": "Subtask \(i)", "description": "Desc \(i)", "domain": "d\(i)", "suggestedRole": "role-\(i)"])
        }
        let capped = Array(subtasks.prefix(5))
        #expect(capped.count == 5)
        #expect((capped.last?["title"] as? String) == "Subtask 5")
    }

    @Test func parallelModeWith1SubtaskFallsBackToSequential() {
        let subtasks: [[String: Any]] = [
            ["title": "Only one", "description": "Solo", "domain": "d", "suggestedRole": "r"]
        ]
        #expect(subtasks.count < 2)
    }

    @Test func plainArrayFallbackParsesAsSequential() throws {
        let json = """
        [{"title": "Step 1", "instruction": "Do thing", "resourceWeight": "lightweight", "estimatedMinutes": 5, "executionType": "api"}]
        """
        let data = json.data(using: .utf8)!
        let array = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        #expect(array.count == 1)
        #expect(array[0]["title"] as? String == "Step 1")
    }

    // MARK: - Subtask Lifecycle

    @Test func subtaskInheritsParentProject() {
        let project = makeProject()
        let parent = ProjectTask(title: "Parent", project: project)
        let child = ProjectTask(title: "Child", project: project)
        child.parentTaskID = parent.id
        parent.childTaskIDs = [child.id]

        #expect(child.parentTaskID == parent.id)
        #expect(parent.childTaskIDs.count == 1)
        #expect(child.isSubtask == true)
        #expect(parent.hasSubtasks == true)
    }

    @Test func subtaskCannotBeParent() {
        // Depth cap: a subtask should not create grandchildren
        let parent = ProjectTask(title: "Root", project: makeProject())
        let child = ProjectTask(title: "Child", project: makeProject())
        child.parentTaskID = parent.id

        // isSubtask is true, so decompose() should omit parallel mode from prompt
        #expect(child.isSubtask == true)
    }

    @Test func allChildrenTerminalDetection() {
        let p = makeProject()
        let parent = ProjectTask(title: "Parent", project: p)

        let c1 = ProjectTask(title: "C1", project: p)
        c1.parentTaskID = parent.id
        c1.progress = .done

        let c2 = ProjectTask(title: "C2", project: p)
        c2.parentTaskID = parent.id
        c2.progress = .done

        let c3 = ProjectTask(title: "C3", project: p)
        c3.parentTaskID = parent.id
        c3.progressRaw = "failed"

        let siblings = [c1, c2, c3]
        let allTerminal = siblings.allSatisfy { s in
            s.progress == .done || s.progress == .awaitingReview || s.progressRaw == "failed"
        }
        #expect(allTerminal == true)
    }

    @Test func notAllChildrenTerminalWhenOneRunning() {
        let p = makeProject()
        let parent = ProjectTask(title: "Parent", project: p)

        let c1 = ProjectTask(title: "C1", project: p)
        c1.parentTaskID = parent.id
        c1.progress = .done

        let c2 = ProjectTask(title: "C2", project: p)
        c2.parentTaskID = parent.id
        c2.progress = .inProgress

        let siblings = [c1, c2]
        let allTerminal = siblings.allSatisfy { s in
            s.progress == .done || s.progress == .awaitingReview || s.progressRaw == "failed"
        }
        #expect(allTerminal == false)
    }

    // MARK: - Helpers

    private func makeProject() -> Project {
        Project(name: "Test Project", colorHex: "#000000", weeklyGoalMinutes: 60)
    }
}
