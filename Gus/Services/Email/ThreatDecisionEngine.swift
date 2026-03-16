import Foundation

// MARK: - ThreatAIResult

struct ThreatAIResult: Sendable {
    let intent: EmailIntent
    let socialEngineeringSignals: [String]
    let requestedActions: [String]
    let claimedIdentity: String
    let confidenceMalicious: Double
    let confidenceBulk: Double
    let confidencePersonal: Double
    let explanation: String
}

// MARK: - ThreatDecision

struct ThreatDecision: Sendable {
    let category: ThreatCategory
    let riskScore: Int
    let confidence: Double
    let reasons: [String]             // top 5
    let recommendedAction: ThreatAction
    let ruleHits: [String]
    let aiResult: ThreatAIResult?
}

// MARK: - ThreatDecisionEngine

struct ThreatDecisionEngine: Sendable {

    // MARK: - Score-to-Category Mapping

    func categoryForScore(_ score: Int) -> ThreatCategory {
        switch score {
        case 0...15: return .safe
        case 16...30: return .bulk
        case 31...50: return .spam
        case 51...69: return .suspicious
        case 70...84: return .phishing
        default: return .highRisk   // 85-100
        }
    }

    // MARK: - Category-to-Action Mapping

    func actionForCategory(_ category: ThreatCategory) -> ThreatAction {
        switch category {
        case .safe: return .inbox
        case .bulk: return .inboxLow
        case .spam: return .junk
        case .suspicious: return .warn
        case .phishing: return .quarantine
        case .highRisk: return .quarantineHard
        }
    }

    // MARK: - AI Score Modifier

    /// First-match-wins tiers. Malicious takes precedence over trust.
    func aiModifier(for ai: ThreatAIResult) -> Int {
        // Check malicious tiers first (first match wins)
        if ai.confidenceMalicious >= 0.8 { return 20 }
        if ai.confidenceMalicious >= 0.6 { return 15 }
        if ai.confidenceMalicious >= 0.4 { return 10 }
        if ai.confidenceMalicious >= 0.2 { return 5 }

        // No malicious tier matched, check trust signals
        if ai.confidencePersonal >= 0.8 { return -10 }
        if ai.confidencePersonal >= 0.6 { return -5 }
        if ai.confidenceBulk >= 0.8 { return -5 }

        return 0
    }

    // MARK: - Full Decision

    func decide(ruleResult: RuleEngineResult, aiResult: ThreatAIResult?, contact: EmailContact?) -> ThreatDecision {
        var finalScore = ruleResult.baseScore

        // Apply AI modifier
        if let ai = aiResult {
            finalScore += aiModifier(for: ai)
        }

        // Enforce hard floor — cannot go below
        finalScore = max(finalScore, ruleResult.hardFloor)

        // Clamp to 0-100
        finalScore = max(0, min(100, finalScore))

        let category = categoryForScore(finalScore)
        let action = actionForCategory(category)

        // Calculate confidence from agreement between rules and AI
        let confidence: Double
        if let ai = aiResult {
            let ruleHigh = ruleResult.baseScore >= 50
            let aiHigh = ai.confidenceMalicious >= 0.5
            let ruleAgreesAI = (ruleHigh && aiHigh) || (!ruleHigh && !aiHigh)
            confidence = ruleAgreesAI ? 0.9 : 0.6
        } else {
            confidence = 0.7  // Rules-only, moderate confidence
        }

        // Top 5 reasons
        let topReasons = Array(ruleResult.reasons.prefix(5))

        return ThreatDecision(
            category: category,
            riskScore: finalScore,
            confidence: confidence,
            reasons: topReasons,
            recommendedAction: action,
            ruleHits: ruleResult.ruleHits,
            aiResult: aiResult
        )
    }
}
