import Foundation
import SwiftData

@Model
final class EmailActionRecord {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var actionType: String = ""
    var affectedEmailIDsData: String = "[]"
    var originalFolderID: String = ""
    var triggerDescription: String = ""
    var ruleID: UUID? = nil
    var modelID: String = ""
    var summary: String = ""
    var canUndo: Bool = false
    var undoDeadline: Date? = nil
    var undoExecuted: Bool = false
    var folderContext: String = ""

    init() {}

    var affectedEmailIDs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: Data(affectedEmailIDsData.utf8))) ?? [] }
        set { affectedEmailIDsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}
