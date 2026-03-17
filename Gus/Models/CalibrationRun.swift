import Foundation
import SwiftData

@Model
final class CalibrationRun {
    var id: UUID = UUID()
    var mode: String = "standard"           // "quick", "standard", "full", "projectScoped"
    var startedAt: Date = Date()
    var completedAt: Date? = nil
    var judgeModelIDsData: String = "[]"    // JSON [String]
    var judgePromptHash: String = ""
    var batteryVersion: Int = 1
    var totalPairs: Int = 0
    var completedPairs: Int = 0
    var status: String = "running"          // "running", "completed", "failed", "cancelled"
    var projectScope: String? = nil
    var configSnapshot: String = "{}"

    init() {}

    var judgeModelIDs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: Data(judgeModelIDsData.utf8))) ?? [] }
        set { judgeModelIDsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}
