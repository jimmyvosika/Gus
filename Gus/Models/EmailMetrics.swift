import Foundation
import SwiftData

@Model
final class EmailMetrics {
    var id: UUID = UUID()
    var date: Date = Date()
    var accountID: UUID = UUID()
    var totalReceived: Int = 0
    var totalRead: Int = 0
    var totalReplied: Int = 0
    var totalArchived: Int = 0
    var totalDeleted: Int = 0
    var totalSpam: Int = 0
    /// JSON-encoded [String: Int] mapping email type raw values to counts
    var byTypeData: Data = Data()
    /// Average response time in minutes
    var avgResponseMinutes: Double = 0

    var byType: [String: Int] {
        get { (try? JSONDecoder().decode([String: Int].self, from: byTypeData)) ?? [:] }
        set { byTypeData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    init(date: Date, accountID: UUID) {
        self.id = UUID()
        self.date = date
        self.accountID = accountID
    }
}
