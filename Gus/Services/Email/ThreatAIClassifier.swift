import Foundation

final class ThreatAIClassifier: @unchecked Sendable {

    let fallbackExecutor: FallbackChainExecutor

    init(fallbackExecutor: FallbackChainExecutor) {
        self.fallbackExecutor = fallbackExecutor
    }

    // MARK: - System Prompt

    static let systemPrompt = """
    You are an email threat analysis module.

    Your job is not to make the final decision. Your job is to analyze social-engineering
    intent and classify what the sender is trying to get the user to do.

    Rules:
    - Be conservative.
    - Do not assume a message is safe merely because it sounds professional.
    - Pay special attention to urgency, credential requests, payment requests, secrecy,
      impersonation, and unusual requests.
    - Return JSON only.
    - Do not include markdown.

    Output schema:
    {
      "intent": "newsletter|notification|personal|billing|security_alert|credential_harvest|payment_fraud|bec|malware_lure|unknown",
      "social_engineering_signals": [],
      "requested_actions": [],
      "claimed_identity": "",
      "confidence_malicious": 0.0,
      "confidence_bulk": 0.0,
      "confidence_personal_legit": 0.0,
      "explanation": ""
    }
    """

    // MARK: - Build Prompt

    static func buildPrompt(normalized: NormalizedEmail, ruleHits: [String], senderKnown: Bool) -> String {
        let bodyTruncated = String(normalized.textBody.prefix(2000))
        let urlDomains = normalized.urls.map { $0.domain }.joined(separator: ", ")
        let attachmentNames = normalized.attachments.map { $0.filename }.joined(separator: ", ")

        return """
        Analyze this email for social engineering intent.

        from_name: \(normalized.fromName)
        from_domain: \(normalized.fromDomain)
        reply_to_domain: \(normalized.replyToDomain ?? "same as from")
        sender_known: \(senderKnown)
        subject: \(normalized.subject)
        url_domains: \(urlDomains.isEmpty ? "none" : urlDomains)
        attachment_names: \(attachmentNames.isEmpty ? "none" : attachmentNames)
        current_rule_hits: \(ruleHits.isEmpty ? "none" : ruleHits.joined(separator: ", "))

        --- body (truncated) ---
        \(bodyTruncated.isEmpty ? "[empty body]" : bodyTruncated)
        """
    }

    // MARK: - Parse Response

    static func parseResponse(_ response: String) throws -> ThreatAIResult {
        // Try to extract JSON from markdown fences
        var jsonString = response.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip markdown code fences if present
        if let jsonStart = jsonString.range(of: "```json"),
           let jsonEnd = jsonString.range(of: "```", range: jsonStart.upperBound..<jsonString.endIndex) {
            jsonString = String(jsonString[jsonStart.upperBound..<jsonEnd.lowerBound])
        } else if let jsonStart = jsonString.range(of: "```"),
                  let jsonEnd = jsonString.range(of: "```", range: jsonStart.upperBound..<jsonString.endIndex) {
            jsonString = String(jsonString[jsonStart.upperBound..<jsonEnd.lowerBound])
        }

        jsonString = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ThreatAIClassifierError.invalidJSON(response)
        }

        let intentRaw = dict["intent"] as? String ?? "unknown"
        let intent = EmailIntent(rawValue: intentRaw) ?? .unknown

        return ThreatAIResult(
            intent: intent,
            socialEngineeringSignals: dict["social_engineering_signals"] as? [String] ?? [],
            requestedActions: dict["requested_actions"] as? [String] ?? [],
            claimedIdentity: dict["claimed_identity"] as? String ?? "",
            confidenceMalicious: dict["confidence_malicious"] as? Double ?? 0.0,
            confidenceBulk: dict["confidence_bulk"] as? Double ?? 0.0,
            confidencePersonal: dict["confidence_personal_legit"] as? Double ?? 0.0,
            explanation: dict["explanation"] as? String ?? ""
        )
    }

    // MARK: - Classify

    func classify(normalized: NormalizedEmail, ruleHits: [String], senderKnown: Bool) async throws -> ThreatAIResult {
        let prompt = Self.buildPrompt(normalized: normalized, ruleHits: ruleHits, senderKnown: senderKnown)
        let fullPrompt = Self.systemPrompt + "\n\n" + prompt
        let result = try await fallbackExecutor.execute(
            prompt: fullPrompt,
            stepType: .simple,
            label: "threat-ai",
            skipQualityGate: true,
            localOnly: true
        )
        return try Self.parseResponse(result.output)
    }
}

// MARK: - Error

enum ThreatAIClassifierError: Error, LocalizedError {
    case invalidJSON(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let response):
            return "Failed to parse AI response as JSON: \(response.prefix(200))"
        }
    }
}
