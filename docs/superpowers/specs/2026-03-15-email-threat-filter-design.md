# Email Threat Filter Pipeline — Design Spec

**Date:** 2026-03-15
**Status:** Approved
**Scope:** Phase A of email intelligence overhaul — deterministic-first threat classification with local-only AI second pass

## Overview

Replace the current LLM-only email classification (which sends batches of 10 emails to cloud APIs with zero deterministic analysis) with a multi-stage threat filter pipeline that:

1. Parses authentication headers (SPF/DKIM/DMARC) from email providers
2. Extracts structured features (URLs, attachments, sender identity, content heuristics)
3. Scores messages with a weighted deterministic rule engine (30+ rules, hard floors)
4. Runs a local-only AI second pass on **every** message (Ollama, never cloud)
5. Produces a 6-tier threat classification with numeric risk score and human-readable reasons
6. Learns from user feedback to improve sender reputation over time

The existing organizational `EmailClassifier` (type/tone/urgency) stays untouched but gets a narrower job — it only processes messages that pass the threat filter as safe or bulk.

## Design Decisions

- **Deterministic first, AI second.** Rules and metadata are evaluated before any LLM call. Hard security evidence (DMARC fail, executable attachment, login link on unrelated domain) cannot be overridden by AI.
- **Always local, never cloud.** All threat analysis uses Ollama models via `FallbackChainExecutor` with `localOnly: true`. No email content leaves the machine.
- **AI runs on every message.** Local tokens are free. Every email gets both rule scoring and AI analysis. Belt and suspenders.
- **Sequential pipeline.** Threat filter runs first. Organizational classifier runs second, only on safe/bulk messages. Clean separation of security concerns from organizational concerns.
- **Treat spam and phishing differently.** Spam is unsolicited/irrelevant. Phishing is deceptive/credential-seeking/malware-delivering. Different scores, different actions.

## Section 1: Data Model Changes

### EmailMessage — New Threat Fields

14 new stored properties (all with defaults for lightweight migration):

```swift
// Threat assessment
var threatCategoryRaw: String = ""        // → computed: ThreatCategory?
var riskScore: Int = 0                    // 0-100
var threatConfidence: Double = 0.0        // 0.0-1.0
var threatReasonsData: Data?              // JSON-encoded [String]
var ruleHitsData: Data?                   // JSON-encoded [String] e.g. ["R101","R141"]
var hardFloor: Int = 0                    // minimum score from hard flags
var recommendedActionRaw: String = ""     // → computed: ThreatAction?

// AI second-pass fields
var aiIntentRaw: String = ""              // → computed: EmailIntent?
var aiSocialSignalsData: Data?            // JSON-encoded [String]
var aiConfidenceMalicious: Double = 0.0
var aiConfidenceBulk: Double = 0.0
var aiConfidencePersonal: Double = 0.0

// Assessment metadata
var threatAssessedAt: Date?               // nil = not yet assessed
var threatVersion: Int = 0                // rule engine version for re-scoring
```

### EmailContact — Reputation Fields

5 new stored properties on existing model (the existing `contactCount` field is repurposed as the message counter — no new `totalMessagesReceived` needed):

```swift
// Existing field repurposed:
// contactCount: Int = 0              // already tracks total messages, incremented in EmailSyncService.updateContact()

// New fields:
var senderDomainSeenCount: Int = 0
var averageThreatScore: Double = 0.0
var lastThreatCategory: String = ""
var userTrustLevel: String = ""           // → computed: TrustLevel?
var behavioralBaselineData: Data?         // JSON: SenderBaseline
```

Note: `contactCount` (existing) serves as the total message counter. The threat pipeline increments it alongside `senderDomainSeenCount`. No separate `totalMessagesReceived` field is needed.

### New Enums

```swift
enum ThreatCategory: String, Codable, Sendable {
    case safe, bulk, spam, suspicious, phishing, high_risk
}

enum ThreatAction: String, Codable, Sendable {
    case inbox, inbox_low, junk, warn, quarantine, quarantine_hard
}

enum EmailIntent: String, Codable, Sendable {
    case newsletter, notification, personal, billing, security_alert
    case credential_harvest, payment_fraud, bec, malware_lure, unknown
}

enum AuthResult: String, Codable, Sendable {
    case pass, fail, neutral, none, unknown
}

enum TrustLevel: String, Codable, Sendable {
    case trusted, neutral, blocked, phishing_reported
}

enum ThreatFeedback: String, Codable, Sendable {
    case markSafe, markJunk, markPhishing
    case alwaysTrustSender, alwaysBlockSender, trustThread
}
```

### EmailProviderProtocol — New Method

```swift
func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String]
```

- **Gmail:** Fetch with `format=metadata` and `metadataHeaders=Authentication-Results,Received-SPF,Return-Path,Received`. Gmail's `format=full` (used by `fetchMessageDetail`) includes all headers, so alternatively the auth headers can be extracted from the existing detail fetch without a separate API call — the implementer should check whether the existing payload headers include `Authentication-Results` first.
- **Outlook:** The existing `OutlookProvider.fetchMessages` already requests `internetMessageHeaders` in its `$select`. Auth headers may already be present in the initial fetch response. `fetchRawHeaders()` can check the cached response first and only make a separate call if auth headers were not included.

**Attachment metadata:** Neither provider currently stores attachment info on `EmailMessage`. For Gmail, attachment metadata (filename, mimeType, size) is available in the payload `parts` array from the existing `fetchMessageDetail` call. For Outlook, attachments require a separate `GET /messages/{id}/attachments` call. The `fetchRawHeaders()` implementation should also extract attachment metadata and return it alongside the auth headers — or a separate `fetchAttachmentMetadata()` method should be added. The implementer should prefer extracting from existing responses where possible to minimize API calls.

## Section 2: Email Parser & Feature Extractor

### EmailNormalizer

Sendable struct. Takes EmailMessage + raw headers, produces:

```swift
struct NormalizedEmail: Sendable {
    let fromName: String
    let fromAddress: String
    let fromDomain: String              // lowercased
    let replyToAddress: String?
    let replyToDomain: String?
    let returnPathDomain: String?
    let spfResult: AuthResult
    let dkimResult: AuthResult
    let dmarcResult: AuthResult
    let subject: String
    let textBody: String
    let htmlBody: String?
    let urls: [ExtractedURL]
    let attachments: [ExtractedAttachment]
    let isReply: Bool
    let threadParticipants: [String]
}

struct ExtractedURL: Sendable {
    let displayText: String?
    let rawURL: String
    let normalizedURL: String           // stripped tracking params, lowercased domain
    let domain: String
    let path: String
    let isShortener: Bool               // static list ~20 common shorteners
    let containsIP: Bool
    let isPunycode: Bool                // xn-- prefix
}

struct ExtractedAttachment: Sendable {
    let filename: String
    let mimeType: String
    let sizeBytes: Int64
    let ext: String                     // lowercased, e.g. ".pdf"
}
```

**URL extraction:** Parse HTML with regex for `href="..."`. Parse plain text with URL regex. Deduplicate by normalized form.

**Auth header parsing:** `Authentication-Results` follows RFC 7601: `spf=pass; dkim=pass; dmarc=pass`. Regex extracts each mechanism's result. Missing headers default to `.unknown`.

### EmailFeatureExtractor

Takes NormalizedEmail + EmailContact?, produces:

```swift
struct ThreatFeatures: Sendable {
    // Sender identity
    let senderKnown: Bool
    let senderInContacts: Bool              // isWhitelisted
    let senderDomainSeenCount: Int
    let fromReplyToMismatch: Bool
    let displayNameImpersonation: Bool
    let lookalikeScore: Double              // 0.0-1.0

    // Authentication
    let authFailCount: Int
    let allAuthMissing: Bool
    let dmarcFail: Bool

    // Links
    let containsLoginLink: Bool
    let containsMismatchedLinkText: Bool
    let containsIPUrl: Bool
    let containsShortener: Bool
    let containsPunycode: Bool
    let linkDomainUnrelatedToSender: Bool
    let firstTimeLinkDomain: Bool

    // Attachments
    let hasHighRiskAttachment: Bool
    let hasHTMLAttachment: Bool
    let hasArchiveFromUnknown: Bool
    let hasMacroDocument: Bool
    let hasPasswordProtectedArchive: Bool   // R164
    let hasUnexpectedInvoice: Bool          // R165: invoice/shipping attachment from non-billing sender
    let hasSafeRecurringAttachment: Bool    // R166: sender baseline includes this attachment type
    let redirectHopCount: Int               // R147: number of redirect/tracking hops in URLs

    // Content heuristics
    let containsUrgentLanguage: Bool
    let senderPretendsFamiliarity: Bool     // R123: body implies prior relationship but sender unseen
    let containsCredentialRequest: Bool
    let containsPaymentRequest: Bool
    let containsGiftCardRequest: Bool
    let containsSecrecyRequest: Bool
    let containsGenericGreeting: Bool
    let containsThreatLanguage: Bool
    let containsRewardLanguage: Bool

    // Thread/history
    let threadAnomaly: Bool
    let senderBehaviorAnomaly: Bool
    let senderFrequentlySafe: Bool          // 10+ messages, avg score < 15
    let userMarkedSafe: Bool
    let userMarkedPhishing: Bool
}
```

**Lookalike domain detection:** Levenshtein distance against ~30 high-value targets (paypal, microsoft, apple, google, amazon, chase, wellsfargo, etc.) plus domains from whitelisted contacts. Score = 1.0 - (distance / max(len1, len2)). Threshold: > 0.75.

**Display name impersonation:** fromName compared against same brand list. If name contains "PayPal" but domain isn't paypal.com, flagged.

**Content heuristics:** Keyword/phrase scan against plain text body + subject. Case-insensitive.

## Section 3: Deterministic Rule Engine

### Rule Architecture

```swift
struct ThreatRule: Sendable {
    let id: String                  // "R101", "R141", etc.
    let category: RuleCategory
    let description: String         // human-readable reason
    let score: Int                  // points to add (negative for trust)
    let hardFloor: Int?             // minimum final score when fired
    let evaluate: @Sendable (ThreatFeatures) -> Bool
}

enum RuleCategory: String, Sendable {
    case authentication, identity, links, attachments, content, history
}

struct RuleEngineResult: Sendable {
    let baseScore: Int              // sum of fired rules, clamped 0-100
    let hardFloor: Int              // max of fired hard floors
    let ruleHits: [String]
    let reasons: [String]
    let firedRules: [ThreatRule]
}
```

### V1 Rule Set

**Authentication (R100-R103):**

| Rule | Condition | Score | Hard Floor |
|------|-----------|-------|------------|
| R100 | All auth missing or failed | +18 | — |
| R101 | DMARC fail | +20 | — |
| R102 | SPF fail + DKIM fail | +15 | — |
| R103 | Auth pass (DMARC or aligned SPF/DKIM) | -6 | — |

**Identity (R120-R124):**

| Rule | Condition | Score | Hard Floor |
|------|-----------|-------|------------|
| R120 | From vs Reply-To domain mismatch | +15 | — |
| R121 | Display name impersonates trusted brand | +20 | — |
| R122 | Lookalike domain (score > 0.75) | +22 | — |
| R123 | New sender pretending familiarity | +8 | — |
| R124 | Sender/domain historically trusted (10+ safe) | -10 | — |

**Links (R140-R147):**

| Rule | Condition | Score | Hard Floor |
|------|-----------|-------|------------|
| R140 | Link domain unrelated to sender | +22 | — |
| R141 | Link text doesn't match destination | +18 | — |
| R142 | Login link on unrelated domain | +28 | 75 |
| R143 | URL uses IP address | +20 | — |
| R144 | URL shortener | +8 | — |
| R145 | Punycode/IDN domain | +15 | — |
| R146 | First-time domain with credential language | +16 | — |
| R147 | Many tracking/redirect hops | +8 | — |

**Attachments (R160-R166):**

| Rule | Condition | Score | Hard Floor |
|------|-----------|-------|------------|
| R160 | High-risk executable (.exe,.js,.vbs,.scr,.bat,.cmd,.ps1,.msi) | +35 | 85 |
| R161 | HTML attachment | +22 | — |
| R162 | Archive from unknown sender (.zip,.rar,.7z) | +18 | — |
| R163 | Macro-capable Office doc (.docm,.xlsm,.pptm) | +20 | — |
| R164 | Password-protected archive/document | +20 | — |
| R165 | Unexpected invoice/shipping attachment | +15 | — |
| R166 | Safe recurring attachment sender | -8 | — |

**Content (R180-R187):**

| Rule | Condition | Score | Hard Floor |
|------|-----------|-------|------------|
| R180 | Urgent pressure language | +10 | — |
| R181 | Credential request | +25 | — |
| R182 | Payment/banking change request | +25 | — |
| R183 | Gift card/wire transfer request | +28 | — |
| R184 | Secrecy/bypass language | +16 | — |
| R185 | Generic greeting | +6 | — |
| R186 | Threat/loss framing | +10 | — |
| R187 | Too-good-to-be-true reward | +12 | — |

**History (R200-R204):**

| Rule | Condition | Score | Hard Floor |
|------|-----------|-------|------------|
| R200 | Thread hijack anomaly | +18 | — |
| R201 | Known sender out-of-pattern request | +20 | — |
| R202 | Sender frequently safe | -8 | — |
| R203 | User marked sender safe | -20 | — |
| R204 | User marked sender phishing | +35 | — |

### Score-to-Category Mapping

| Score Range | Category |
|-------------|----------|
| 0–15 | safe |
| 16–30 | bulk |
| 31–50 | spam |
| 51–69 | suspicious |
| 70–84 | phishing |
| 85–100 | high_risk |

### Hard Floor Enforcement

Hard floors cannot be overridden by trust signals or AI. If R142 fires (floor 75), even if R124 (-10) and R203 (-20) both fire, the final score cannot drop below 75.

## Section 4: AI Second-Pass & Decision Engine

### AI Runs on Every Message

Local tokens are free. Every email gets both deterministic rules AND AI analysis. No `shouldRunAI()` gate. The rule engine catches obvious signals; the AI catches subtle social engineering that rules miss (BEC-style plain text scams with no bad links, no attachments, just a convincing request).

### ThreatAIClassifier

Uses `FallbackChainExecutor` with `localOnly: true`. Ollama models only. No email content ever leaves the machine.

**Input:** Structured prompt built from normalized email — subject, from_name, from_domain, reply_to_domain, sender history, extracted URLs/domains, attachment names, text body (truncated to 2000 chars), current rule hits. Never raw HTML.

**System prompt:**

```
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
```

**Output:**

```swift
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
```

**Score adjustment (clamped -10 to +20). Only the highest matching tier applies — tiers are evaluated top-down, first match wins:**

| Condition | Adjustment |
|-----------|------------|
| confidenceMalicious >= 0.8 | +20 |
| confidenceMalicious >= 0.6 | +15 |
| confidenceMalicious >= 0.4 | +10 |
| confidenceMalicious >= 0.2 | +5 |

If no malicious tier matched, check trust signals (first match wins):

| Condition | Adjustment |
|-----------|------------|
| confidencePersonal >= 0.8 | -10 |
| confidencePersonal >= 0.6 | -5 |
| confidenceBulk >= 0.8 | -5 |

Malicious adjustments take precedence over trust adjustments. They do not sum. AI can never lower below any hard floor.

### ThreatDecisionEngine

Combines everything into final verdict:

```swift
struct ThreatDecision: Sendable {
    let category: ThreatCategory
    let riskScore: Int
    let confidence: Double
    let reasons: [String]               // top 5
    let recommendedAction: ThreatAction
    let ruleHits: [String]
    let aiResult: ThreatAIResult?       // nil if AI unavailable
}
```

**Decision flow:**

1. Start with `ruleEngineResult.baseScore`
2. Add AI modifier (clamped -10...+20)
3. Apply personalization from EmailContact trust/block
4. Enforce hard floor: `max(score, ruleEngineResult.hardFloor)`
5. Clamp to 0-100
6. Map score → category → recommended action
7. Build reasons list: rule descriptions + AI explanation, capped at 5

**Action mapping:**

| Category | Action |
|----------|--------|
| safe | inbox |
| bulk | inbox_low |
| spam | junk |
| suspicious | warn |
| phishing | quarantine |
| high_risk | quarantine_hard |

## Section 5: User Feedback & Reputation Learning

### Feedback Actions

| Action | Effect |
|--------|--------|
| markSafe | Contact trust → neutral, reputation adjusted down |
| markJunk | Message archived, isSpam = true, reputation adjusted up |
| markPhishing | Contact trust → phishing_reported, archived, reputation → 90+ |
| alwaysTrustSender | Contact trust → trusted, isWhitelisted = true (R203 fires: -20) |
| alwaysBlockSender | Contact trust → blocked, isBlacklisted = true (R204 fires: +35) |
| trustThread | ThreadID stored locally, future messages in thread get -15 |

### Reputation Tracking

On every assessed message:

```swift
contact.contactCount += 1               // existing field, already incremented in sync
contact.senderDomainSeenCount += 1
contact.averageThreatScore = runningAverage(old: contact.averageThreatScore,
                                            count: contact.contactCount,
                                            new: message.riskScore)
contact.lastThreatCategory = decision.category.rawValue
```

Feeds into R124 (historically trusted: `contactCount >= 10 && averageThreatScore < 15`, -10) and R202 (frequently safe, -8).

### Behavioral Baseline

```swift
struct SenderBaseline: Codable, Sendable {
    var typicalSubjectPatterns: [String]
    var typicalLinkDomains: Set<String>
    var typicalAttachmentTypes: Set<String>
    var typicalRequestTypes: Set<String>
    var messageCount: Int
}
```

Stored as JSON in `EmailContact.behavioralBaselineData`. Updated incrementally on each safe message. When a known sender deviates, R201 fires (+20). Catches compromised accounts.

### Re-assessment

When feedback contradicts classification:
- Updates contact reputation immediately
- Forward-looking only — does not re-score old messages
- Logged for false positive/negative rate tracking

## Section 6: Integration Wiring

### FallbackChainExecutor — `localOnly` Flag

```swift
func execute(
    prompt: String,
    stepType: ModelRouter.StepType = .simple,
    preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
    label: String = "fallback",
    skipQualityGate: Bool = false,
    forceCloud: Bool = false,
    localOnly: Bool = false     // NEW — Ollama only, no cloud fallback
) async throws -> CallResult
```

When `localOnly: true`, `buildChain()` only adds Ollama models. Cloud providers never appended. Both `execute()` and `buildChain()` gain the `localOnly` parameter — `execute()` passes it through to `buildChain()`:

```swift
func buildChain(
    preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
    stepType: ModelRouter.StepType = .simple,
    forceCloud: Bool = false,
    localOnly: Bool = false     // NEW
) -> [ChainEntry] {
    // When localOnly: skip addCloudProviders() entirely
    // When forceCloud: cloud first, then local
    // Default: local first, then cloud
}
```

### ThreatFilterPipeline

```swift
final class ThreatFilterPipeline: @unchecked Sendable {
    let normalizer: EmailNormalizer
    let featureExtractor: EmailFeatureExtractor
    let ruleEngine: ThreatRuleEngine
    let aiClassifier: ThreatAIClassifier
    let decisionEngine: ThreatDecisionEngine

    /// Assess a single message. Caller must provide ModelContext from correct actor isolation.
    /// ModelContext is not stored — only used within this call to read contact data.
    func assess(message: EmailMessage, rawHeaders: [String: String],
                contact: EmailContact?, modelContext: ModelContext) async -> ThreatDecision
}
```

Note: `@unchecked Sendable` follows the project pattern (see AgentPipeline, MenuBarViewModel). ModelContext is passed per-call, not stored, so the caller controls isolation.

### EmailSyncService Flow Change

Note: The existing `EmailSyncService` does NOT call `EmailClassifier` — classification is triggered independently (the classifier fetches unclassified messages on its own schedule). The threat filter integrates into the sync service directly.

```
Before (EmailSyncService.syncAccount):
  1. Fetch messages from provider → 2. Deduplicate by providerMessageID
  → 3. Create EmailMessage models → 4. Create/update EmailContact
  → 5. Save context
  (EmailClassifier runs separately on its own timer, batching unclassified messages)

After:
  1. Fetch messages from provider → 2. Fetch raw headers + attachment metadata per message
  → 3. Deduplicate by providerMessageID → 4. Create EmailMessage models
  → 5. Create/update EmailContact
  → 6. ThreatFilterPipeline.assess() per message
  → 7. Write threat fields to EmailMessage + update EmailContact reputation
  → 8. Save context
  (EmailClassifier still runs separately, but now skips messages where threatCategory is spam/suspicious/phishing/high_risk)
```

### GusApp Wiring

The `EmailSyncService` is currently created inside `MenuBarViewModel`, not directly in `GusApp`. The threat pipeline must be injected through that path:

```swift
// In MenuBarViewModel or wherever EmailSyncService is constructed:
let fallbackExecutor = FallbackChainExecutor(/* existing params */)
let threatPipeline = ThreatFilterPipeline(
    normalizer: EmailNormalizer(),
    featureExtractor: EmailFeatureExtractor(),
    ruleEngine: ThreatRuleEngine(),
    aiClassifier: ThreatAIClassifier(fallbackExecutor: fallbackExecutor),
    decisionEngine: ThreatDecisionEngine()
)
emailSyncService.threatPipeline = threatPipeline
```

The `fallbackExecutor` reference should come from the existing dependency graph (e.g., `councilRouter.fallbackExecutor` or a shared instance). The implementer should trace the actual construction site and wire accordingly.

### Graceful Degradation

If Ollama is unavailable:
- Deterministic rules still score every message
- AI classifier throws → caught → `aiResult = nil`
- Decision engine uses rules-only score
- `threatVersion = 1` (rules-only marker)
- Background re-scan when Ollama comes back

## Section 7: File Inventory

### New Files

```
Gus/Models/ThreatEnums.swift
Gus/Services/Email/EmailNormalizer.swift
Gus/Services/Email/EmailFeatureExtractor.swift
Gus/Services/Email/ThreatRuleEngine.swift
Gus/Services/Email/ThreatAIClassifier.swift
Gus/Services/Email/ThreatDecisionEngine.swift
Gus/Services/Email/ThreatFilterPipeline.swift
GusTests/EmailNormalizerTests.swift
GusTests/EmailFeatureExtractorTests.swift
GusTests/ThreatRuleEngineTests.swift
GusTests/ThreatAIClassifierTests.swift
GusTests/ThreatDecisionEngineTests.swift
GusTests/ThreatFilterIntegrationTests.swift
```

### Modified Files

```
Gus/Models/EmailMessage.swift
Gus/Models/EmailContact.swift
Gus/Services/Email/EmailProviderProtocol.swift
Gus/Services/Email/GmailProvider.swift
Gus/Services/Email/OutlookProvider.swift
Gus/Services/EmailSyncService.swift
Gus/Services/FallbackChainExecutor.swift
Gus/GusApp.swift
```

### Testing Strategy

**Unit tests (per module, no LLM):**
- EmailNormalizer: Auth header parsing, URL extraction, punycode/IP detection, missing header defaults
- EmailFeatureExtractor: Each feature flag in isolation, lookalike scoring, keyword detection
- ThreatRuleEngine: Each rule individually, additive scoring, hard floor enforcement, negative rules, clamping
- ThreatDecisionEngine: Threshold boundaries, AI modifier clamping, hard floor survival, action mapping
- ThreatAIClassifier: Prompt construction, JSON response parsing, markdown-fenced JSON, malformed response handling

**Integration tests (synthetic end-to-end):**
- Clean personal email from known sender → safe (< 15)
- Newsletter with unsubscribe → bulk (16-30)
- Unknown sender + urgency + credential request + mismatched login link → phishing (70+)
- Executable from unknown → high_risk (85+), hard floor enforced
- 50+ safe messages sender → safe with trust bonus
- Trusted sender requesting wire transfer → suspicious/phishing despite trust (R201 overrides R124)
- All auth failed + generic greeting + credential request → hard floor enforced
