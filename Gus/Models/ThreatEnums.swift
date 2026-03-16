import Foundation

// MARK: - Threat Category

enum ThreatCategory: String, Codable, CaseIterable, Sendable {
    case safe
    case bulk
    case spam
    case suspicious
    case phishing
    case high_risk
}

// MARK: - Threat Action

enum ThreatAction: String, Codable, CaseIterable, Sendable {
    case inbox
    case inbox_low
    case junk
    case warn
    case quarantine
    case quarantine_hard
}

// MARK: - Email Intent

enum EmailIntent: String, Codable, CaseIterable, Sendable {
    case newsletter
    case notification
    case personal
    case billing
    case security_alert
    case credential_harvest
    case payment_fraud
    case bec
    case malware_lure
    case unknown
}

// MARK: - Auth Result

enum AuthResult: String, Codable, CaseIterable, Sendable {
    case pass
    case fail
    case neutral
    case none
    case unknown
}

// MARK: - Trust Level

enum TrustLevel: String, Codable, CaseIterable, Sendable {
    case trusted
    case neutral
    case blocked
    case phishing_reported
}

// MARK: - Threat Feedback

enum ThreatFeedback: String, Codable, CaseIterable, Sendable {
    case markSafe
    case markJunk
    case markPhishing
    case alwaysTrustSender
    case alwaysBlockSender
    case trustThread
}

// MARK: - Rule Category

enum RuleCategory: String, Codable, CaseIterable, Sendable {
    case authentication
    case identity
    case links
    case attachments
    case content
    case history
}

// MARK: - Sender Baseline

struct SenderBaseline: Codable, Sendable {
    var typicalSubjectPatterns: [String] = []
    var typicalLinkDomains: Set<String> = []
    var typicalAttachmentTypes: Set<String> = []
    var typicalRequestTypes: Set<String> = []
    var messageCount: Int = 0
}
