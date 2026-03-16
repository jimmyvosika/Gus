import Foundation

// MARK: - ThreatRule

struct ThreatRule: Sendable {
    let id: String
    let category: RuleCategory
    let description: String
    let score: Int
    let hardFloor: Int?
    let evaluate: @Sendable (ThreatFeatures) -> Bool
}

// MARK: - RuleEngineResult

struct RuleEngineResult: Sendable {
    let baseScore: Int
    let hardFloor: Int
    let ruleHits: [String]
    let reasons: [String]
    let firedRules: [ThreatRule]
}

// MARK: - ThreatRuleEngine

struct ThreatRuleEngine: Sendable {

    let rules: [ThreatRule]

    init() {
        rules = Self.buildRules()
    }

    func evaluate(_ features: ThreatFeatures) -> RuleEngineResult {
        var totalScore = 0
        var maxFloor = 0
        var hits: [String] = []
        var reasons: [String] = []
        var fired: [ThreatRule] = []

        for rule in rules {
            if rule.evaluate(features) {
                totalScore += rule.score
                hits.append(rule.id)
                reasons.append(rule.description)
                fired.append(rule)
                if let floor = rule.hardFloor {
                    maxFloor = max(maxFloor, floor)
                }
            }
        }

        return RuleEngineResult(
            baseScore: max(0, min(100, totalScore)),
            hardFloor: maxFloor,
            ruleHits: hits,
            reasons: reasons,
            firedRules: fired
        )
    }

    // MARK: - Rule Definitions

    private static func buildRules() -> [ThreatRule] {
        var rules: [ThreatRule] = []

        // Authentication (R100-R103)
        rules.append(ThreatRule(id: "R100", category: .authentication, description: "All authentication missing or failed", score: 18, hardFloor: nil) { f in f.allAuthMissing })
        rules.append(ThreatRule(id: "R101", category: .authentication, description: "DMARC failed", score: 20, hardFloor: nil) { f in f.dmarcFail })
        rules.append(ThreatRule(id: "R102", category: .authentication, description: "SPF and DKIM both failed", score: 15, hardFloor: nil) { f in f.authFailCount >= 2 && !f.dmarcFail })  // Don't double-count with R101
        rules.append(ThreatRule(id: "R103", category: .authentication, description: "Authentication passed", score: -6, hardFloor: nil) { f in f.authPassed })

        // Identity (R120-R124)
        rules.append(ThreatRule(id: "R120", category: .identity, description: "From/Reply-To domain mismatch", score: 15, hardFloor: nil) { f in f.fromReplyToMismatch })
        rules.append(ThreatRule(id: "R121", category: .identity, description: "Display name impersonates trusted brand", score: 20, hardFloor: nil) { f in f.displayNameImpersonation })
        rules.append(ThreatRule(id: "R122", category: .identity, description: "Lookalike domain detected", score: 22, hardFloor: nil) { f in f.lookalikeScore > 0.75 })
        rules.append(ThreatRule(id: "R123", category: .identity, description: "New sender pretending familiarity", score: 8, hardFloor: nil) { f in f.senderPretendsFamiliarity })
        rules.append(ThreatRule(id: "R124", category: .identity, description: "Historically trusted sender", score: -10, hardFloor: nil) { f in f.senderFrequentlySafe })

        // Links (R140-R147)
        rules.append(ThreatRule(id: "R140", category: .links, description: "Link domain unrelated to sender", score: 22, hardFloor: nil) { f in f.linkDomainUnrelatedToSender })
        rules.append(ThreatRule(id: "R141", category: .links, description: "Mismatched link text and destination", score: 18, hardFloor: nil) { f in f.containsMismatchedLinkText })
        rules.append(ThreatRule(id: "R142", category: .links, description: "Login link on unrelated domain", score: 28, hardFloor: 75) { f in f.containsLoginLink && f.linkDomainUnrelatedToSender })
        rules.append(ThreatRule(id: "R143", category: .links, description: "URL uses IP address", score: 20, hardFloor: nil) { f in f.containsIPUrl })
        rules.append(ThreatRule(id: "R144", category: .links, description: "URL shortener detected", score: 8, hardFloor: nil) { f in f.containsShortener })
        rules.append(ThreatRule(id: "R145", category: .links, description: "Punycode/IDN domain detected", score: 15, hardFloor: nil) { f in f.containsPunycode })
        rules.append(ThreatRule(id: "R146", category: .links, description: "First-time domain with credential language", score: 16, hardFloor: nil) { f in f.firstTimeLinkDomain && f.containsCredentialRequest })
        rules.append(ThreatRule(id: "R147", category: .links, description: "Many tracking/redirect hops", score: 8, hardFloor: nil) { f in f.redirectHopCount >= 3 })

        // Attachments (R160-R166)
        rules.append(ThreatRule(id: "R160", category: .attachments, description: "High-risk executable attachment", score: 35, hardFloor: 85) { f in f.hasHighRiskAttachment })
        rules.append(ThreatRule(id: "R161", category: .attachments, description: "HTML attachment", score: 22, hardFloor: nil) { f in f.hasHTMLAttachment })
        rules.append(ThreatRule(id: "R162", category: .attachments, description: "Archive from unknown sender", score: 18, hardFloor: nil) { f in f.hasArchiveFromUnknown })
        rules.append(ThreatRule(id: "R163", category: .attachments, description: "Macro-capable Office document", score: 20, hardFloor: nil) { f in f.hasMacroDocument })
        rules.append(ThreatRule(id: "R164", category: .attachments, description: "Password-protected archive", score: 20, hardFloor: nil) { f in f.hasPasswordProtectedArchive })
        rules.append(ThreatRule(id: "R165", category: .attachments, description: "Unexpected invoice attachment", score: 15, hardFloor: nil) { f in f.hasUnexpectedInvoice })
        rules.append(ThreatRule(id: "R166", category: .attachments, description: "Safe recurring attachment type", score: -8, hardFloor: nil) { f in f.hasSafeRecurringAttachment })

        // Content (R180-R187)
        rules.append(ThreatRule(id: "R180", category: .content, description: "Urgent pressure language", score: 10, hardFloor: nil) { f in f.containsUrgentLanguage })
        rules.append(ThreatRule(id: "R181", category: .content, description: "Credential request detected", score: 25, hardFloor: nil) { f in f.containsCredentialRequest })
        rules.append(ThreatRule(id: "R182", category: .content, description: "Payment/banking change request", score: 25, hardFloor: nil) { f in f.containsPaymentRequest })
        rules.append(ThreatRule(id: "R183", category: .content, description: "Gift card/wire transfer request", score: 28, hardFloor: nil) { f in f.containsGiftCardRequest })
        rules.append(ThreatRule(id: "R184", category: .content, description: "Secrecy/bypass language", score: 16, hardFloor: nil) { f in f.containsSecrecyRequest })
        rules.append(ThreatRule(id: "R185", category: .content, description: "Generic greeting", score: 6, hardFloor: nil) { f in f.containsGenericGreeting })
        rules.append(ThreatRule(id: "R186", category: .content, description: "Threat/loss framing", score: 10, hardFloor: nil) { f in f.containsThreatLanguage })
        rules.append(ThreatRule(id: "R187", category: .content, description: "Too-good reward language", score: 12, hardFloor: nil) { f in f.containsRewardLanguage })

        // History (R200-R204)
        rules.append(ThreatRule(id: "R200", category: .history, description: "Thread hijack anomaly", score: 18, hardFloor: nil) { f in f.threadAnomaly })
        rules.append(ThreatRule(id: "R201", category: .history, description: "Known sender out-of-pattern request", score: 20, hardFloor: nil) { f in f.senderBehaviorAnomaly })
        rules.append(ThreatRule(id: "R202", category: .history, description: "Sender frequently safe", score: -8, hardFloor: nil) { f in f.senderFrequentlySafe })
        rules.append(ThreatRule(id: "R203", category: .history, description: "User marked sender safe", score: -20, hardFloor: nil) { f in f.userMarkedSafe })
        rules.append(ThreatRule(id: "R204", category: .history, description: "User marked sender phishing", score: 35, hardFloor: nil) { f in f.userMarkedPhishing })

        return rules
    }
}
