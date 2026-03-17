import Foundation
import SwiftData

@Model
final class BudgetAlertRecord {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var threshold: Int = 0
    var firedAt: Date = Date()

    init(taskID: UUID, threshold: Int) {
        self.id = UUID()
        self.taskID = taskID
        self.threshold = threshold
        self.firedAt = Date()
    }
}
