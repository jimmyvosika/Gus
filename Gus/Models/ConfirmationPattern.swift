import Foundation
import SwiftData

@Model
final class ConfirmationPattern {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var senderAddress: String = ""
    var senderDomain: String = ""
    var gusCategoryRaw: String = ""
    var confirmationCount: Int = 0
    var weightedScore: Double = 0.0
    var lastConfirmedAt: Date? = nil
    var suggestionDismissedAt: Date? = nil
    var createdAt: Date = Date()

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    var autonomyTier: AutonomyTier {
        weightedScore >= 3.0 ? .autoAct : .suggest
    }

    init(accountID: UUID, senderAddress: String, senderDomain: String, category: GusEmailCategory) {
        self.id = UUID()
        self.accountID = accountID
        self.senderAddress = senderAddress.lowercased()
        self.senderDomain = senderDomain.lowercased()
        self.gusCategoryRaw = category.rawValue
        self.createdAt = Date()
    }

    func recordConfirmation(aiConfidence: Double) {
        let confidence = aiConfidence > 0 ? aiConfidence : 0.5
        confirmationCount += 1
        weightedScore += confidence
        lastConfirmedAt = Date()
    }

    func undoConfirmation(aiConfidence: Double) {
        let confidence = aiConfidence > 0 ? aiConfidence : 0.5
        confirmationCount = max(0, confirmationCount - 1)
        weightedScore = max(0.0, weightedScore - confidence)
    }
}
