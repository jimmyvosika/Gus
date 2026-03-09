import Foundation
import SwiftData

@Model
final class EmailWritingStyle {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    /// JSON-encoded style profile (greeting patterns, sign-offs, tone, etc.)
    var styleProfileData: Data = Data()
    var sampleCount: Int = 0
    var lastUpdatedAt: Date = Date()
    var createdAt: Date = Date()

    struct StyleProfile: Codable {
        var commonGreetings: [String] = []
        var commonSignOffs: [String] = []
        var averageSentenceLength: Int = 0
        var preferredTone: String = "neutral"
        var usesEmojis: Bool = false
        var formalityLevel: String = "moderate" // casual, moderate, formal
    }

    var styleProfile: StyleProfile {
        get { (try? JSONDecoder().decode(StyleProfile.self, from: styleProfileData)) ?? StyleProfile() }
        set { styleProfileData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    init(accountID: UUID) {
        self.id = UUID()
        self.accountID = accountID
        self.createdAt = Date()
        self.lastUpdatedAt = Date()
    }
}
