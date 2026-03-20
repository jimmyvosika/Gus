import Foundation
import SwiftData

@Model
final class AutomationTriggerReceipt {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var providerMessageID: String = ""
    var ruleID: UUID = UUID()
    var triggerPhase: String = ""
    var runID: UUID?
    var createdAt: Date = Date()

    init() {}
}
