import Foundation
import SwiftData
import os

final class ThreatFilterPipeline: @unchecked Sendable {
    let ruleEngine = ThreatRuleEngine()
    let aiClassifier: ThreatAIClassifier
    let decisionEngine = ThreatDecisionEngine()

    private let logger = Logger(subsystem: "com.gus", category: "ThreatFilter")

    init(fallbackExecutor: FallbackChainExecutor) {
        self.aiClassifier = ThreatAIClassifier(fallbackExecutor: fallbackExecutor)
    }

    func assess(message: EmailMessage, rawHeaders: [String: String],
                contact: EmailContact?, modelContext: ModelContext) async -> ThreatDecision {
        // 1. Normalize
        let normalized = EmailNormalizer.normalize(message: message, rawHeaders: rawHeaders)

        // 2. Extract features
        let features = EmailFeatureExtractor.extract(from: normalized, contact: contact)

        // 3. Rule engine
        let ruleResult = ruleEngine.evaluate(features)

        // 4. AI classifier (local only, every message)
        var aiResult: ThreatAIResult? = nil
        do {
            aiResult = try await aiClassifier.classify(
                normalized: normalized,
                ruleHits: ruleResult.ruleHits,
                senderKnown: features.senderKnown
            )
        } catch {
            logger.warning("AI classifier failed (rules-only scoring): \(error.localizedDescription)")
        }

        // 5. Decision
        let decision = decisionEngine.decide(ruleResult: ruleResult, aiResult: aiResult, contact: contact)

        // 6. Write results to message
        message.threatCategoryRaw = decision.category.rawValue
        message.riskScore = decision.riskScore
        message.threatConfidence = decision.confidence
        message.threatReasons = decision.reasons
        message.ruleHits = decision.ruleHits
        message.hardFloor = ruleResult.hardFloor
        message.recommendedAction = decision.recommendedAction
        message.threatAssessedAt = Date()
        message.threatVersion = aiResult != nil ? 2 : 1  // 2 = rules+AI, 1 = rules-only

        if let ai = aiResult {
            message.aiIntent = ai.intent
            message.aiSocialSignals = ai.socialEngineeringSignals
            message.aiConfidenceMalicious = ai.confidenceMalicious
            message.aiConfidenceBulk = ai.confidenceBulk
            message.aiConfidencePersonal = ai.confidencePersonal
        }

        // 7. Update contact reputation
        if let contact = contact {
            contact.senderDomainSeenCount += 1
            let oldAvg = contact.averageThreatScore
            let count = Double(max(contact.contactCount, 1))
            contact.averageThreatScore = ((oldAvg * (count - 1)) + Double(decision.riskScore)) / count
            contact.lastThreatCategory = decision.category.rawValue

            // Update behavioral baseline for safe messages
            if decision.category == .safe || decision.category == .bulk {
                var baseline = contact.senderBaseline ?? SenderBaseline()
                let subjectWords = normalized.subject.lowercased().split(separator: " ").prefix(3).map(String.init)
                if !subjectWords.isEmpty && baseline.typicalSubjectPatterns.count < 20 {
                    baseline.typicalSubjectPatterns.append(subjectWords.joined(separator: " "))
                }
                for url in normalized.urls {
                    baseline.typicalLinkDomains.insert(url.domain)
                }
                for att in normalized.attachments {
                    let ext = (att.filename as NSString).pathExtension.lowercased()
                    if !ext.isEmpty {
                        baseline.typicalAttachmentTypes.insert(".\(ext)")
                    }
                }
                baseline.messageCount += 1
                contact.senderBaseline = baseline
            }
        }

        return decision
    }
}
