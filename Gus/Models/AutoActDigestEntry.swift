import Foundation
import SwiftData

@Model
final class AutoActDigestEntry {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var messageID: UUID = UUID()
    var providerMessageID: String = ""
    var senderAddress: String = ""
    var senderDomain: String = ""
    var subject: String = ""
    var gusCategoryRaw: String = ""
    var aiConfidence: Double = 0.0
    var actedAt: Date = Date()
    var isReviewed: Bool = false
    var isUndone: Bool = false

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    init(
        accountID: UUID,
        messageID: UUID,
        providerMessageID: String,
        senderAddress: String,
        senderDomain: String,
        subject: String,
        category: GusEmailCategory,
        aiConfidence: Double
    ) {
        self.id = UUID()
        self.accountID = accountID
        self.messageID = messageID
        self.providerMessageID = providerMessageID
        self.senderAddress = senderAddress.lowercased()
        self.senderDomain = senderDomain.lowercased()
        self.subject = subject
        self.gusCategoryRaw = category.rawValue
        self.aiConfidence = aiConfidence
        self.actedAt = Date()
    }
}
