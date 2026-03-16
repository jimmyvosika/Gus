import Foundation

// MARK: - ThreatFeatures

struct ThreatFeatures: Sendable {
    // Sender identity
    var senderKnown: Bool = false
    var senderInContacts: Bool = false
    var senderDomainSeenCount: Int = 0
    var fromReplyToMismatch: Bool = false
    var displayNameImpersonation: Bool = false
    var lookalikeScore: Double = 0.0

    // Authentication
    var authFailCount: Int = 0
    var allAuthMissing: Bool = false
    var dmarcFail: Bool = false
    var authPassed: Bool = false

    // Links
    var containsLoginLink: Bool = false
    var containsMismatchedLinkText: Bool = false
    var containsIPUrl: Bool = false
    var containsShortener: Bool = false
    var containsPunycode: Bool = false
    var linkDomainUnrelatedToSender: Bool = false
    var firstTimeLinkDomain: Bool = false

    // Attachments
    var hasHighRiskAttachment: Bool = false
    var hasHTMLAttachment: Bool = false
    var hasArchiveFromUnknown: Bool = false
    var hasMacroDocument: Bool = false
    var hasPasswordProtectedArchive: Bool = false
    var hasUnexpectedInvoice: Bool = false
    var hasSafeRecurringAttachment: Bool = false
    var redirectHopCount: Int = 0

    // Content heuristics
    var containsUrgentLanguage: Bool = false
    var senderPretendsFamiliarity: Bool = false
    var containsCredentialRequest: Bool = false
    var containsPaymentRequest: Bool = false
    var containsGiftCardRequest: Bool = false
    var containsSecrecyRequest: Bool = false
    var containsGenericGreeting: Bool = false
    var containsThreatLanguage: Bool = false
    var containsRewardLanguage: Bool = false

    // Thread/history
    var threadAnomaly: Bool = false
    var senderBehaviorAnomaly: Bool = false
    var senderFrequentlySafe: Bool = false
    var userMarkedSafe: Bool = false
    var userMarkedPhishing: Bool = false

    static var clean: ThreatFeatures { ThreatFeatures() }
}

// MARK: - EmailFeatureExtractor

enum EmailFeatureExtractor {

    // MARK: - Brand List

    private static let brandDomains: [String] = [
        "paypal.com", "microsoft.com", "apple.com", "google.com", "amazon.com",
        "chase.com", "wellsfargo.com", "bankofamerica.com", "netflix.com", "facebook.com",
        "instagram.com", "linkedin.com", "twitter.com", "dropbox.com", "icloud.com",
        "outlook.com", "yahoo.com", "usps.com", "fedex.com", "ups.com",
        "dhl.com", "irs.gov", "usbank.com", "capitalone.com", "americanexpress.com",
        "discover.com", "venmo.com", "zelle.com", "coinbase.com", "binance.com"
    ]

    // Second-level domain labels extracted from brandDomains (e.g. "paypal" from "paypal.com")
    private static let brandLabels: Set<String> = {
        Set(brandDomains.map { secondLevelLabel(of: $0) })
    }()

    // MARK: - Known-safe link services

    private static let wellKnownLinkServices: Set<String> = [
        "google.com", "googleapis.com", "goo.gl", "youtube.com",
        "microsoft.com", "office.com", "outlook.com",
        "apple.com", "icloud.com",
        "amazon.com", "amazonaws.com",
        "linkedin.com", "twitter.com", "facebook.com", "instagram.com"
    ]

    // MARK: - Content Keyword Lists

    private static let urgentKeywords: [String] = [
        "urgent", "immediately", "suspended", "terminated", "unauthorized",
        "locked", "expire", "within 24 hours", "within 48 hours", "act now"
    ]

    private static let credentialKeywords: [String] = [
        "verify your account", "confirm your identity", "update your password",
        "verify your password", "login credentials", "enter your",
        "click here to verify", "confirm your account"
    ]

    private static let paymentKeywords: [String] = [
        "wire transfer", "payment required", "invoice attached",
        "overdue payment", "send payment"
    ]

    private static let giftCardKeywords: [String] = [
        "gift card", "itunes card", "google play card", "steam card"
    ]

    private static let secrecyKeywords: [String] = [
        "don't tell anyone", "keep this confidential", "do not share",
        "between us", "secret"
    ]

    private static let genericGreetingKeywords: [String] = [
        "dear customer", "dear user", "dear sir", "dear madam",
        "valued customer", "account holder"
    ]

    private static let threatKeywords: [String] = [
        "legal action", "law enforcement", "arrest", "prosecution", "court"
    ]

    private static let rewardKeywords: [String] = [
        "you have won", "congratulations", "lottery",
        "selected as winner", "claim your prize"
    ]

    // Login-related path segments
    private static let loginPathSegments: [String] = [
        "/login", "/signin", "/verify", "/account", "/security", "/authenticate"
    ]

    // MARK: - Main Extract

    static func extract(from email: NormalizedEmail, contact: EmailContact?) -> ThreatFeatures {
        var f = ThreatFeatures()

        // MARK: Sender identity
        f.senderKnown = contact != nil && (contact?.contactCount ?? 0) > 0
        f.senderInContacts = contact?.isWhitelisted ?? false
        f.senderDomainSeenCount = contact?.senderDomainSeenCount ?? 0
        f.fromReplyToMismatch = {
            guard let replyToDomain = email.replyToDomain else { return false }
            return replyToDomain != email.fromDomain
        }()
        f.displayNameImpersonation = checkDisplayNameImpersonation(
            fromName: email.fromName,
            fromDomain: email.fromDomain
        )
        f.lookalikeScore = lookalikeScore(domain: email.fromDomain)

        // MARK: Authentication
        let authResults: [AuthResult] = [email.spfResult, email.dkimResult, email.dmarcResult]
        f.authFailCount = authResults.filter { $0 == .fail }.count
        f.allAuthMissing = authResults.allSatisfy { $0 == .unknown || $0 == .none }
        f.dmarcFail = email.dmarcResult == .fail
        f.authPassed = email.dmarcResult == .pass || (email.spfResult == .pass && email.dkimResult == .pass)

        // MARK: Links
        for url in email.urls {
            let pathLower = url.path.lowercased()
            if loginPathSegments.contains(where: { pathLower.contains($0) }) {
                f.containsLoginLink = true
            }
            if isMismatchedLinkText(url) {
                f.containsMismatchedLinkText = true
            }
            if url.containsIP {
                f.containsIPUrl = true
            }
            if url.isShortener {
                f.containsShortener = true
            }
            if url.isPunycode {
                f.containsPunycode = true
            }
            if isDomainUnrelatedToSender(urlDomain: url.domain, senderDomain: email.fromDomain) {
                f.linkDomainUnrelatedToSender = true
            }
        }

        // firstTimeLinkDomain: any link domain not in the sender's typical domains
        if let baseline = contact?.senderBaseline, !email.urls.isEmpty {
            let typicalDomains = baseline.typicalLinkDomains
            f.firstTimeLinkDomain = email.urls.contains { !typicalDomains.contains($0.domain) }
        }

        // MARK: Attachments
        for attachment in email.attachments {
            let ext = (attachment.filename as NSString).pathExtension.lowercased()
            let mime = attachment.mimeType.lowercased()

            let highRiskExtensions: Set<String> = ["exe", "js", "vbs", "bat", "cmd", "ps1", "scr", "com", "pif"]
            if highRiskExtensions.contains(ext) {
                f.hasHighRiskAttachment = true
            }
            if ext == "html" || ext == "htm" || mime.contains("html") {
                f.hasHTMLAttachment = true
            }
            let archiveExtensions: Set<String> = ["zip", "rar", "7z", "tar", "gz"]
            if archiveExtensions.contains(ext) && !f.senderKnown {
                f.hasArchiveFromUnknown = true
            }
            let macroExtensions: Set<String> = ["doc", "xls", "ppt", "docm", "xlsm", "pptm"]
            if macroExtensions.contains(ext) {
                f.hasMacroDocument = true
            }
            if attachment.filename.lowercased().contains("invoice") {
                f.hasUnexpectedInvoice = true
            }
            // Safe recurring: PDF from known sender
            if ext == "pdf" && f.senderFrequentlySafe {
                f.hasSafeRecurringAttachment = true
            }
        }

        // MARK: Content heuristics
        let contentLower = (email.textBody + " " + email.subject).lowercased()
        f.containsUrgentLanguage = urgentKeywords.contains(where: { contentLower.contains($0) })
        f.containsCredentialRequest = credentialKeywords.contains(where: { contentLower.contains($0) })
        f.containsPaymentRequest = paymentKeywords.contains(where: { contentLower.contains($0) })
        f.containsGiftCardRequest = giftCardKeywords.contains(where: { contentLower.contains($0) })
        f.containsSecrecyRequest = secrecyKeywords.contains(where: { contentLower.contains($0) })
        f.containsGenericGreeting = genericGreetingKeywords.contains(where: { contentLower.contains($0) })
        f.containsThreatLanguage = threatKeywords.contains(where: { contentLower.contains($0) })
        f.containsRewardLanguage = rewardKeywords.contains(where: { contentLower.contains($0) })

        // Sender pretends familiarity: "as we discussed", "as per our conversation", "as requested"
        let familiarityPhrases = ["as we discussed", "as per our conversation", "as requested", "following up on our"]
        f.senderPretendsFamiliarity = familiarityPhrases.contains(where: { contentLower.contains($0) })

        // MARK: Thread / history
        f.threadAnomaly = email.isReply && email.threadParticipants.isEmpty
        if let baseline = contact?.senderBaseline {
            f.senderBehaviorAnomaly = baseline.messageCount > 5 &&
                (f.containsPaymentRequest || f.containsCredentialRequest || f.containsGiftCardRequest)
        }
        f.senderFrequentlySafe = contact != nil &&
            (contact?.contactCount ?? 0) >= 10 &&
            (contact?.averageThreatScore ?? 100) < 15
        f.userMarkedSafe = contact?.userTrustLevel == .trusted
        f.userMarkedPhishing = contact?.userTrustLevel == .phishingReported

        return f
    }

    // MARK: - Lookalike Score

    /// Returns 0.0 if `domain` IS a known brand domain.
    /// Otherwise returns similarity score (0.0–1.0) against closest brand.
    /// Higher score = more suspicious lookalike.
    static func lookalikeScore(domain: String) -> Double {
        let domainLower = domain.lowercased()

        // Exact match — not a lookalike
        if brandDomains.contains(domainLower) { return 0.0 }

        let inputLabel = Self.secondLevelLabel(of: domainLower)

        // If the second-level label exactly matches a known brand label, score 0
        if brandLabels.contains(inputLabel) { return 0.0 }

        var maxSimilarity = 0.0
        for brandDomain in brandDomains {
            let brandLabel = Self.secondLevelLabel(of: brandDomain)
            let dist = levenshtein(inputLabel, brandLabel)
            let maxLen = max(inputLabel.count, brandLabel.count)
            guard maxLen > 0 else { continue }
            let similarity = 1.0 - Double(dist) / Double(maxLen)
            if similarity > maxSimilarity {
                maxSimilarity = similarity
            }
        }
        return maxSimilarity
    }

    // MARK: - Private Helpers

    /// Extracts the second-level domain label, stripping TLD.
    /// "paypal.com" → "paypal", "login.paypal.com" → "paypal"
    private static func secondLevelLabel(of domain: String) -> String {
        let parts = domain.lowercased().split(separator: ".").map(String.init)
        // Drop TLD (last component), take second-to-last as the registrable label
        guard parts.count >= 2 else { return parts.first ?? domain }
        return parts[parts.count - 2]
    }

    private static func checkDisplayNameImpersonation(fromName: String, fromDomain: String) -> Bool {
        let nameLower = fromName.lowercased()
        let senderLabel = secondLevelLabel(of: fromDomain)
        for brandDomain in brandDomains {
            let brandLabel = secondLevelLabel(of: brandDomain)
            // Name contains a brand label
            if nameLower.contains(brandLabel) {
                // But sender's second-level domain doesn't match the brand
                if senderLabel != brandLabel {
                    return true
                }
            }
        }
        return false
    }

    private static func isMismatchedLinkText(_ url: ExtractedURL) -> Bool {
        let display = url.displayText.lowercased()
        guard !display.isEmpty else { return false }
        // Display text looks like a URL
        let looksLikeURL = display.contains("http") || display.hasPrefix("www.")
        guard looksLikeURL else { return false }
        // Extract domain from display text
        if let displayComponents = URLComponents(string: url.displayText),
           let displayHost = displayComponents.host?.lowercased() {
            return displayHost != url.domain.lowercased()
        }
        return false
    }

    private static func isDomainUnrelatedToSender(urlDomain: String, senderDomain: String) -> Bool {
        let urlDomainLower = urlDomain.lowercased()
        let senderDomainLower = senderDomain.lowercased()
        // Same domain or subdomain of sender
        if urlDomainLower == senderDomainLower || urlDomainLower.hasSuffix("." + senderDomainLower) {
            return false
        }
        // Well-known service
        if wellKnownLinkServices.contains(where: { urlDomainLower == $0 || urlDomainLower.hasSuffix("." + $0) }) {
            return false
        }
        return true
    }

    // MARK: - Levenshtein Distance

    private static func levenshtein(_ a: String, _ b: String) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        let m = aChars.count
        let n = bChars.count
        if m == 0 { return n }
        if n == 0 { return m }

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { dp[i][0] = i }
        for j in 0...n { dp[0][j] = j }

        for i in 1...m {
            for j in 1...n {
                if aChars[i - 1] == bChars[j - 1] {
                    dp[i][j] = dp[i - 1][j - 1]
                } else {
                    dp[i][j] = 1 + min(dp[i - 1][j], dp[i][j - 1], dp[i - 1][j - 1])
                }
            }
        }
        return dp[m][n]
    }
}
