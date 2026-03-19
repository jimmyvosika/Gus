import Foundation
import SwiftData

@Model
final class EmailMessage {
    var id: UUID = UUID()
    /// Provider-specific message ID for deduplication
    var providerMessageID: String = ""
    var threadID: String = ""
    var accountID: UUID = UUID()
    var fromAddress: String = ""
    var fromName: String = ""
    /// JSON-encoded array of email addresses
    var toAddressesData: Data? = nil
    /// JSON-encoded array of CC addresses
    var ccAddressesData: Data? = nil
    var subject: String = ""
    var bodyText: String = ""
    var bodyHTML: String = ""
    var snippet: String = ""
    var isRead: Bool = false
    var isStarred: Bool = false
    var isArchived: Bool = false
    var hasAttachments: Bool = false
    var emailTypeRaw: String = ""
    var toneRaw: String = ""
    var urgencyRaw: String = ""
    var isSpam: Bool = false
    var hasUnsubscribeLink: Bool = false
    var unsubscribeURL: String = ""
    var isOrderConfirmation: Bool = false
    var receivedAt: Date = Date()
    var classifiedAt: Date? = nil

    // MARK: - Threat Assessment

    var threatCategoryRaw: String = ""
    var riskScore: Int = 0
    var threatConfidence: Double = 0.0
    var threatReasonsData: Data? = nil
    var ruleHitsData: Data? = nil
    var hardFloor: Int = 0
    var recommendedActionRaw: String = ""

    // AI second-pass
    var aiIntentRaw: String = ""
    var aiSocialSignalsData: Data? = nil
    var aiConfidenceMalicious: Double = 0.0
    var aiConfidenceBulk: Double = 0.0
    var aiConfidencePersonal: Double = 0.0

    // Assessment metadata
    var threatAssessedAt: Date? = nil
    var threatVersion: Int = 0

    // MARK: - Smart Folder / Server Tracking

    /// Outlook server folder ID where this message lives
    var serverFolderID: String = ""
    /// Human-readable name of the server folder
    var serverFolderName: String = ""
    /// GUS smart folder assignment (derived from threat + classification)
    var gusCategoryRaw: String = ""
    /// Whether user has explicitly confirmed this classification
    var userConfirmedCategory: Bool = false

    var emailType: EmailType? {
        get { emailTypeRaw.isEmpty ? nil : EmailType(rawValue: emailTypeRaw) }
        set { emailTypeRaw = newValue?.rawValue ?? "" }
    }

    var tone: EmailTone? {
        get { toneRaw.isEmpty ? nil : EmailTone(rawValue: toneRaw) }
        set { toneRaw = newValue?.rawValue ?? "" }
    }

    var urgency: EmailUrgency? {
        get { urgencyRaw.isEmpty ? nil : EmailUrgency(rawValue: urgencyRaw) }
        set { urgencyRaw = newValue?.rawValue ?? "" }
    }

    var toAddresses: [String] {
        get {
            guard let data = toAddressesData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }
        set { toAddressesData = try? JSONEncoder().encode(newValue) }
    }

    var ccAddresses: [String] {
        get {
            guard let data = ccAddressesData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }
        set { ccAddressesData = try? JSONEncoder().encode(newValue) }
    }

    /// Whether this message has been classified by AI
    var isClassified: Bool { classifiedAt != nil }

    var threatCategory: ThreatCategory? {
        get { threatCategoryRaw.isEmpty ? nil : ThreatCategory(rawValue: threatCategoryRaw) }
        set { threatCategoryRaw = newValue?.rawValue ?? "" }
    }

    var recommendedAction: ThreatAction? {
        get { recommendedActionRaw.isEmpty ? nil : ThreatAction(rawValue: recommendedActionRaw) }
        set { recommendedActionRaw = newValue?.rawValue ?? "" }
    }

    var aiIntent: EmailIntent? {
        get { aiIntentRaw.isEmpty ? nil : EmailIntent(rawValue: aiIntentRaw) }
        set { aiIntentRaw = newValue?.rawValue ?? "" }
    }

    var threatReasons: [String] {
        get {
            guard let data = threatReasonsData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }
        set { threatReasonsData = try? JSONEncoder().encode(newValue) }
    }

    var ruleHits: [String] {
        get {
            guard let data = ruleHitsData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }
        set { ruleHitsData = try? JSONEncoder().encode(newValue) }
    }

    var aiSocialSignals: [String] {
        get {
            guard let data = aiSocialSignalsData else { return [] }
            return (try? JSONDecoder().decode([String].self, from: data)) ?? []
        }
        set { aiSocialSignalsData = try? JSONEncoder().encode(newValue) }
    }

    var isThreatAssessed: Bool { threatAssessedAt != nil }

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    /// Assign smart folder category based on current threat + classification state
    func assignGusCategory() {
        let category = GusEmailCategory.categorize(
            threatCategory: threatCategory,
            emailType: emailType,
            isSpam: isSpam,
            isOrderConfirmation: isOrderConfirmation
        )
        gusCategoryRaw = category.rawValue
    }

    init(providerMessageID: String, accountID: UUID) {
        self.id = UUID()
        self.providerMessageID = providerMessageID
        self.accountID = accountID
        self.receivedAt = Date()
    }
}
