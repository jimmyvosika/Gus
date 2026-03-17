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

    // MARK: - Helpers

    private func makeProject() -> Project {
        Project(name: "Test Project", colorHex: "#000000", weeklyGoalMinutes: 60)
    }
}
