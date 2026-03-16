import Foundation
import SwiftData

@Model
final class EmailContact {
    var id: UUID = UUID()
    var emailAddress: String = ""
    var displayName: String = ""
    var isWhitelisted: Bool = false
    var isBlacklisted: Bool = false
    var lastContactedAt: Date? = nil
    var contactCount: Int = 0
    var createdAt: Date = Date()

    // MARK: - Threat Reputation

    var senderDomainSeenCount: Int = 0
    var averageThreatScore: Double = 0.0
    var lastThreatCategory: String = ""
    var userTrustLevelRaw: String = ""
    var behavioralBaselineData: Data? = nil

    init(emailAddress: String) {
        self.id = UUID()
        self.emailAddress = emailAddress
        self.createdAt = Date()
    }

    var userTrustLevel: TrustLevel? {
        get { userTrustLevelRaw.isEmpty ? nil : TrustLevel(rawValue: userTrustLevelRaw) }
        set { userTrustLevelRaw = newValue?.rawValue ?? "" }
    }

    var senderBaseline: SenderBaseline? {
        get {
            guard let data = behavioralBaselineData else { return nil }
            return try? JSONDecoder().decode(SenderBaseline.self, from: data)
        }
        set { behavioralBaselineData = try? JSONEncoder().encode(newValue) }
    }
}
