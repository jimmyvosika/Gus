import Foundation
import SwiftData

@Model
final class PersonalityBudget {
    var id: UUID = UUID()
    var personalityID: String = ""
    var monthlyLimitCents: Int = 0
    var softWarningPercent: Int = 80
    var currentMonthSpendCents: Int = 0
    var lastResetDate: Date = Date()
    var isPaused: Bool = false

    init(personalityID: String, monthlyLimitCents: Int = 0) {
        self.id = UUID()
        self.personalityID = personalityID
        self.monthlyLimitCents = monthlyLimitCents
        self.lastResetDate = Date()
    }
}
