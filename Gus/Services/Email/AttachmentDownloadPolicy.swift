// Gus/Services/Email/AttachmentDownloadPolicy.swift
import Foundation

struct AttachmentDownloadPolicy {
    /// 2MB threshold for auto-download of neutral-sender attachments
    static let autoDownloadThreshold: Int = 2 * 1024 * 1024

    static func decide(
        threatCategory: ThreatCategory?,
        senderTrust: TrustLevel,
        fileSize: Int,
        hasAutomationRule: Bool
    ) -> AttachmentDownloadStatus {
        // Blocked senders: always quarantine
        if senderTrust == .blocked || senderTrust == .phishingReported {
            return .quarantined
        }

        // Threat-based decisions
        if let threat = threatCategory {
            switch threat {
            case .phishing, .highRisk:
                return .quarantined
            case .spam:
                return .quarantined
            case .suspicious:
                return senderTrust == .trusted ? .downloaded : .notDownloaded
            case .safe, .bulk:
                break // Fall through to trust-based logic
            }
        }

        // Trusted senders: always download
        if senderTrust == .trusted {
            return .downloaded
        }

        // Automation rule override: download regardless of size
        if hasAutomationRule {
            return .downloaded
        }

        // Neutral sender, safe email: size-based threshold
        return fileSize <= autoDownloadThreshold ? .downloaded : .notDownloaded
    }
}
