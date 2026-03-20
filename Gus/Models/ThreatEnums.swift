import Foundation

// MARK: - Threat Category

enum ThreatCategory: String, Codable, CaseIterable, Sendable {
    case safe
    case bulk
    case spam
    case suspicious
    case phishing
    case highRisk = "high_risk"
}

// MARK: - Threat Action

enum ThreatAction: String, Codable, CaseIterable, Sendable {
    case inbox
    case inboxLow = "inbox_low"
    case junk
    case warn
    case quarantine
    case quarantineHard = "quarantine_hard"
}

// MARK: - Email Intent

enum EmailIntent: String, Codable, CaseIterable, Sendable {
    case newsletter
    case notification
    case personal
    case billing
    case securityAlert = "security_alert"
    case credentialHarvest = "credential_harvest"
    case paymentFraud = "payment_fraud"
    case bec
    case malwareLure = "malware_lure"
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
    case phishingReported = "phishing_reported"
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

// MARK: - GUS Email Category

enum GusEmailCategory: String, Codable, CaseIterable, Sendable {
    case inbox
    case newsletters
    case orders
    case offers
    case junk
    case phishing
    case archived

    var label: String {
        switch self {
        case .inbox: "Inbox"
        case .newsletters: "Newsletters"
        case .orders: "Orders"
        case .offers: "Offers"
        case .junk: "Junk"
        case .phishing: "Phishing"
        case .archived: "Archived"
        }
    }

    var icon: String {
        switch self {
        case .inbox: "tray"
        case .newsletters: "newspaper"
        case .orders: "shippingbox"
        case .offers: "tag"
        case .junk: "xmark.bin"
        case .phishing: "exclamationmark.shield"
        case .archived: "archivebox"
        }
    }

    var color: String {
        switch self {
        case .inbox: "#2D7FF9"      // blue
        case .newsletters: "#29C07F" // green
        case .orders: "#8B6CFF"      // violet
        case .offers: "#F6B73C"      // amber
        case .junk: "#E44BD8"        // magenta
        case .phishing: "#E44B4B"    // red
        case .archived: "#888888"    // gray
        }
    }

    /// Derive the GUS category from threat assessment + email classification
    static func categorize(threatCategory: ThreatCategory?, emailType: EmailType?, isSpam: Bool, isOrderConfirmation: Bool) -> GusEmailCategory {
        // Threat-driven categories take priority
        if let threat = threatCategory {
            switch threat {
            case .phishing, .highRisk:
                return .phishing
            case .suspicious:
                // Suspicious ≠ phishing. Leave in inbox with a warning badge.
                // User can manually move if it really is phishing.
                return .inbox
            case .spam:
                return .junk
            case .safe, .bulk:
                break // Fall through to email type classification
            }
        }

        // Legacy spam flag
        if isSpam { return .junk }

        // Email type classification
        if isOrderConfirmation { return .orders }
        if let type = emailType {
            switch type {
            case .newsletter, .marketing: return .newsletters
            case .order: return .orders
            case .spam: return .junk
            case .personal, .business, .notification, .social: return .inbox
            }
        }

        return .inbox
    }
}

// MARK: - Autonomy Tier

enum AutonomyTier: String, Codable, Sendable {
    case suggest           // Default — classify + move to GUS folder, wait for confirm
    case autoAct           // Move silently, appears in daily digest
    case fullyAutonomous   // Move silently, no digest (explicit rule promotion only)
}
