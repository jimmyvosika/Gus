# Email Threat Filter Pipeline Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a deterministic-first, local-AI-second email threat classification pipeline that scores every incoming email on a 0-100 risk scale across 6 threat tiers.

**Architecture:** Multi-stage pipeline (normalize → extract features → rule engine → local AI → decision engine) integrated into the existing EmailSyncService. All AI runs locally via Ollama — no email content ever leaves the machine. The existing organizational EmailClassifier continues to run independently but skips messages classified as spam/suspicious/phishing/high_risk.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, macOS 15+, XcodeGen. Ollama for local LLM inference via existing FallbackChainExecutor.

**Spec:** `docs/superpowers/specs/2026-03-15-email-threat-filter-design.md`

---

## Chunk 1: Data Foundation

### Task 1: Threat Enums

**Files:**
- Create: `Gus/Models/ThreatEnums.swift`
- Test: `GusTests/ThreatEnumsTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/ThreatEnumsTests.swift
import XCTest
@testable import Gus

final class ThreatEnumsTests: XCTestCase {
    func testThreatCategoryRoundTrip() {
        for c in ThreatCategory.allCases {
            let encoded = c.rawValue
            XCTAssertEqual(ThreatCategory(rawValue: encoded), c)
        }
    }

    func testThreatActionRoundTrip() {
        for a in ThreatAction.allCases {
            let encoded = a.rawValue
            XCTAssertEqual(ThreatAction(rawValue: encoded), a)
        }
    }

    func testEmailIntentRoundTrip() {
        for i in EmailIntent.allCases {
            let encoded = i.rawValue
            XCTAssertEqual(EmailIntent(rawValue: encoded), i)
        }
    }

    func testAuthResultRoundTrip() {
        for r in AuthResult.allCases {
            let encoded = r.rawValue
            XCTAssertEqual(AuthResult(rawValue: encoded), r)
        }
    }

    func testTrustLevelRoundTrip() {
        for t in TrustLevel.allCases {
            let encoded = t.rawValue
            XCTAssertEqual(TrustLevel(rawValue: encoded), t)
        }
    }

    func testThreatFeedbackRoundTrip() {
        for f in ThreatFeedback.allCases {
            let encoded = f.rawValue
            XCTAssertEqual(ThreatFeedback(rawValue: encoded), f)
        }
    }

    func testRuleCategoryRoundTrip() {
        for c in RuleCategory.allCases {
            let encoded = c.rawValue
            XCTAssertEqual(RuleCategory(rawValue: encoded), c)
        }
    }

    func testSenderBaselineCodable() throws {
        let baseline = SenderBaseline(
            typicalSubjectPatterns: ["Invoice from"],
            typicalLinkDomains: ["example.com"],
            typicalAttachmentTypes: [".pdf"],
            typicalRequestTypes: ["informational"],
            messageCount: 10
        )
        let data = try JSONEncoder().encode(baseline)
        let decoded = try JSONDecoder().decode(SenderBaseline.self, from: data)
        XCTAssertEqual(decoded.messageCount, 10)
        XCTAssertEqual(decoded.typicalLinkDomains, ["example.com"])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatEnumsTests 2>&1 | tail -5`
Expected: FAIL — types not defined

- [ ] **Step 3: Write the implementation**

```swift
// Gus/Models/ThreatEnums.swift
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
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatEnumsTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/ThreatEnums.swift GusTests/ThreatEnumsTests.swift
git commit -m "feat(email): add threat classification enums and SenderBaseline model"
```

---

### Task 2: EmailMessage Threat Fields

**Files:**
- Modify: `Gus/Models/EmailMessage.swift` (add 14 new stored properties after line 32)
- Test: `GusTests/EmailMessageThreatTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/EmailMessageThreatTests.swift
import XCTest
import SwiftData
@testable import Gus

final class EmailMessageThreatTests: XCTestCase {
    func testDefaultThreatFieldValues() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailMessage.self, configurations: config)
        let context = ModelContext(container)

        let msg = EmailMessage(providerMessageID: "test-1", accountID: UUID())
        context.insert(msg)
        try context.save()

        XCTAssertEqual(msg.threatCategoryRaw, "")
        XCTAssertEqual(msg.riskScore, 0)
        XCTAssertEqual(msg.threatConfidence, 0.0)
        XCTAssertNil(msg.threatReasonsData)
        XCTAssertNil(msg.ruleHitsData)
        XCTAssertEqual(msg.hardFloor, 0)
        XCTAssertEqual(msg.recommendedActionRaw, "")
        XCTAssertEqual(msg.aiIntentRaw, "")
        XCTAssertNil(msg.aiSocialSignalsData)
        XCTAssertEqual(msg.aiConfidenceMalicious, 0.0)
        XCTAssertEqual(msg.aiConfidenceBulk, 0.0)
        XCTAssertEqual(msg.aiConfidencePersonal, 0.0)
        XCTAssertNil(msg.threatAssessedAt)
        XCTAssertEqual(msg.threatVersion, 0)
    }

    func testThreatCategoryComputed() {
        let msg = EmailMessage(providerMessageID: "test-2", accountID: UUID())
        XCTAssertNil(msg.threatCategory)

        msg.threatCategoryRaw = "phishing"
        XCTAssertEqual(msg.threatCategory, .phishing)

        msg.threatCategory = .safe
        XCTAssertEqual(msg.threatCategoryRaw, "safe")
    }

    func testThreatReasonsComputed() throws {
        let msg = EmailMessage(providerMessageID: "test-3", accountID: UUID())
        XCTAssertTrue(msg.threatReasons.isEmpty)

        msg.threatReasons = ["DMARC fail", "Lookalike domain"]
        XCTAssertEqual(msg.threatReasons.count, 2)
        XCTAssertEqual(msg.threatReasons.first, "DMARC fail")
    }

    func testIsThreatAssessed() {
        let msg = EmailMessage(providerMessageID: "test-4", accountID: UUID())
        XCTAssertFalse(msg.isThreatAssessed)
        msg.threatAssessedAt = Date()
        XCTAssertTrue(msg.isThreatAssessed)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailMessageThreatTests 2>&1 | tail -5`
Expected: FAIL — properties not defined

- [ ] **Step 3: Add threat fields to EmailMessage**

Add the following after line 32 (`var classifiedAt: Date? = nil`) in `Gus/Models/EmailMessage.swift`:

```swift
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
```

Add computed properties after the existing `isClassified` computed property:

```swift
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
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailMessageThreatTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailMessage.swift GusTests/EmailMessageThreatTests.swift
git commit -m "feat(email): add 14 threat assessment fields to EmailMessage model"
```

---

### Task 3: EmailContact Reputation Fields

**Files:**
- Modify: `Gus/Models/EmailContact.swift` (add 5 new stored properties after line 12)
- Test: `GusTests/EmailContactReputationTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/EmailContactReputationTests.swift
import XCTest
import SwiftData
@testable import Gus

final class EmailContactReputationTests: XCTestCase {
    func testDefaultReputationFields() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: EmailContact.self, configurations: config)
        let context = ModelContext(container)

        let contact = EmailContact(emailAddress: "test@example.com")
        context.insert(contact)
        try context.save()

        XCTAssertEqual(contact.senderDomainSeenCount, 0)
        XCTAssertEqual(contact.averageThreatScore, 0.0)
        XCTAssertEqual(contact.lastThreatCategory, "")
        XCTAssertEqual(contact.userTrustLevelRaw, "")
        XCTAssertNil(contact.behavioralBaselineData)
    }

    func testTrustLevelComputed() {
        let contact = EmailContact(emailAddress: "test@example.com")
        XCTAssertNil(contact.userTrustLevel)

        contact.userTrustLevel = .trusted
        XCTAssertEqual(contact.userTrustLevelRaw, "trusted")

        contact.userTrustLevel = .phishing_reported
        XCTAssertEqual(contact.userTrustLevelRaw, "phishing_reported")
    }

    func testBehavioralBaseline() throws {
        let contact = EmailContact(emailAddress: "test@example.com")
        XCTAssertNil(contact.senderBaseline)

        var baseline = SenderBaseline()
        baseline.typicalLinkDomains = ["example.com"]
        baseline.messageCount = 5
        contact.senderBaseline = baseline

        let retrieved = contact.senderBaseline
        XCTAssertEqual(retrieved?.messageCount, 5)
        XCTAssertTrue(retrieved?.typicalLinkDomains.contains("example.com") == true)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailContactReputationTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Add reputation fields to EmailContact**

Add after line 13 (`var createdAt: Date = Date()`) in `Gus/Models/EmailContact.swift`:

```swift
    // MARK: - Threat Reputation

    var senderDomainSeenCount: Int = 0
    var averageThreatScore: Double = 0.0
    var lastThreatCategory: String = ""
    var userTrustLevelRaw: String = ""
    var behavioralBaselineData: Data? = nil
```

Add computed properties after the init:

```swift
    var userTrustLevel: TrustLevel? {
        get { userTrustLevelRaw.isEmpty ? nil : TrustLevel(rawValue: userTrustLevelRaw) }
        set { userTrustLevelRaw = newValue?.rawValue ?? "" }
    }

    var senderBaseline: SenderBaseline? {
        get {
            guard let data = behavioralBaselineData else { return nil }
            return try? JSONDecoder().decode(SenderBaseline.self, from: data)
        }
        set { behavioralBaselineData = try? JSONEncoder().encode(newValue) }
    }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailContactReputationTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailContact.swift GusTests/EmailContactReputationTests.swift
git commit -m "feat(email): add 5 reputation fields to EmailContact model"
```

---

## Chunk 2: Email Normalizer & Feature Extractor

### Task 4: EmailNormalizer — Value Types & Auth Parsing

**Files:**
- Create: `Gus/Services/Email/EmailNormalizer.swift`
- Test: `GusTests/EmailNormalizerTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/EmailNormalizerTests.swift
import XCTest
@testable import Gus

final class EmailNormalizerTests: XCTestCase {

    // MARK: - Auth Header Parsing

    func testParseAuthenticationResults_allPass() {
        let header = "mx.google.com; dkim=pass header.d=example.com; spf=pass smtp.mailfrom=example.com; dmarc=pass"
        let result = EmailNormalizer.parseAuthResults(header)
        XCTAssertEqual(result.spf, .pass)
        XCTAssertEqual(result.dkim, .pass)
        XCTAssertEqual(result.dmarc, .pass)
    }

    func testParseAuthenticationResults_mixed() {
        let header = "server; spf=fail; dkim=pass; dmarc=fail"
        let result = EmailNormalizer.parseAuthResults(header)
        XCTAssertEqual(result.spf, .fail)
        XCTAssertEqual(result.dkim, .pass)
        XCTAssertEqual(result.dmarc, .fail)
    }

    func testParseAuthenticationResults_missing() {
        let result = EmailNormalizer.parseAuthResults("")
        XCTAssertEqual(result.spf, .unknown)
        XCTAssertEqual(result.dkim, .unknown)
        XCTAssertEqual(result.dmarc, .unknown)
    }

    func testParseAuthenticationResults_neutral() {
        let header = "server; spf=neutral; dkim=none; dmarc=none"
        let result = EmailNormalizer.parseAuthResults(header)
        XCTAssertEqual(result.spf, .neutral)
        XCTAssertEqual(result.dkim, .none)
        XCTAssertEqual(result.dmarc, .none)
    }

    // MARK: - URL Extraction

    func testExtractURLsFromHTML() {
        let html = """
        <a href="https://example.com/login">Click here</a>
        <a href="http://192.168.1.1/phish">Verify</a>
        """
        let urls = EmailNormalizer.extractURLs(html: html, plainText: "")
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls[0].domain, "example.com")
        XCTAssertEqual(urls[0].displayText, "Click here")
        XCTAssertTrue(urls[1].containsIP)
    }

    func testExtractURLsFromPlainText() {
        let text = "Visit https://bit.ly/abc123 or https://example.com/page"
        let urls = EmailNormalizer.extractURLs(html: nil, plainText: text)
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls[0].isShortener)
        XCTAssertFalse(urls[1].isShortener)
    }

    func testExtractURLs_deduplication() {
        let html = "<a href=\"https://example.com\">Link</a>"
        let text = "https://example.com"
        let urls = EmailNormalizer.extractURLs(html: html, plainText: text)
        XCTAssertEqual(urls.count, 1)
    }

    func testExtractURLs_punycode() {
        let html = "<a href=\"https://xn--pple-43d.com/login\">Apple</a>"
        let urls = EmailNormalizer.extractURLs(html: html, plainText: "")
        XCTAssertTrue(urls[0].isPunycode)
    }

    func testExtractURLs_loginPath() {
        let html = "<a href=\"https://evil.com/signin?redirect=bank\">Sign In</a>"
        let urls = EmailNormalizer.extractURLs(html: html, plainText: "")
        XCTAssertEqual(urls[0].path, "/signin")
    }

    // MARK: - Domain Extraction

    func testExtractDomain() {
        XCTAssertEqual(EmailNormalizer.extractDomain(from: "user@example.com"), "example.com")
        XCTAssertEqual(EmailNormalizer.extractDomain(from: "USER@EXAMPLE.COM"), "example.com")
        XCTAssertNil(EmailNormalizer.extractDomain(from: "invalid"))
    }

    // MARK: - Full Normalization

    func testNormalize() {
        let msg = makeTestMessage(from: "sender@example.com", fromName: "Sender", subject: "Hello")
        let headers: [String: String] = [
            "Authentication-Results": "server; spf=pass; dkim=pass; dmarc=pass",
            "Return-Path": "<sender@example.com>"
        ]
        let normalized = EmailNormalizer.normalize(message: msg, rawHeaders: headers)
        XCTAssertEqual(normalized.fromDomain, "example.com")
        XCTAssertEqual(normalized.spfResult, .pass)
        XCTAssertEqual(normalized.returnPathDomain, "example.com")
    }

    // MARK: - Helpers

    private func makeTestMessage(from: String, fromName: String, subject: String) -> EmailMessage {
        let msg = EmailMessage(providerMessageID: "test", accountID: UUID())
        msg.fromAddress = from
        msg.fromName = fromName
        msg.subject = subject
        msg.bodyText = ""
        msg.bodyHTML = ""
        return msg
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailNormalizerTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Write EmailNormalizer implementation**

Create `Gus/Services/Email/EmailNormalizer.swift` with:

- `NormalizedEmail` struct (all fields from spec Section 2)
- `ExtractedURL` struct
- `ExtractedAttachment` struct
- `AuthResults` helper struct (spf, dkim, dmarc as `AuthResult`)
- `static func parseAuthResults(_ header: String) -> AuthResults` — regex for `spf=pass|fail|neutral|none`, same for dkim and dmarc
- `static func extractURLs(html: String?, plainText: String) -> [ExtractedURL]` — regex `href="([^"]+)"` for HTML, URL regex for plain text, dedup by domain+path
- `static func extractDomain(from email: String) -> String?` — split on @, lowercase
- `static func normalize(message: EmailMessage, rawHeaders: [String: String]) -> NormalizedEmail` — coordinate all extraction
- Static list of ~20 shortener domains: `bit.ly`, `t.co`, `tinyurl.com`, `goo.gl`, `ow.ly`, `is.gd`, `buff.ly`, `rebrand.ly`, `cutt.ly`, `shorturl.at`, etc.
- IP detection: regex for domain matching `^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$`
- Punycode detection: domain starts with `xn--`

The `NormalizedEmail.attachments` will be an empty array for now — attachment metadata extraction from providers is added in Task 8.

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailNormalizerTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailNormalizer.swift GusTests/EmailNormalizerTests.swift
git commit -m "feat(email): add EmailNormalizer with auth header parsing and URL extraction"
```

---

### Task 5: EmailFeatureExtractor

**Files:**
- Create: `Gus/Services/Email/EmailFeatureExtractor.swift`
- Test: `GusTests/EmailFeatureExtractorTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/EmailFeatureExtractorTests.swift
import XCTest
@testable import Gus

final class EmailFeatureExtractorTests: XCTestCase {

    // MARK: - Sender Identity

    func testFromReplyToMismatch() {
        let email = makeNormalized(fromDomain: "company.com", replyToDomain: "evil.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.fromReplyToMismatch)
    }

    func testFromReplyToMatch() {
        let email = makeNormalized(fromDomain: "company.com", replyToDomain: "company.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertFalse(features.fromReplyToMismatch)
    }

    func testDisplayNameImpersonation() {
        let email = makeNormalized(fromName: "PayPal Security", fromDomain: "evil-paypal.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.displayNameImpersonation)
    }

    func testDisplayNameLegitimate() {
        let email = makeNormalized(fromName: "PayPal", fromDomain: "paypal.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertFalse(features.displayNameImpersonation)
    }

    // MARK: - Lookalike Domain

    func testLookalikeScore_exact() {
        let score = EmailFeatureExtractor.lookalikeScore(domain: "paypal.com")
        XCTAssertEqual(score, 0.0, "Exact match should not flag as lookalike")
    }

    func testLookalikeScore_similar() {
        let score = EmailFeatureExtractor.lookalikeScore(domain: "paypa1.com")
        XCTAssertGreaterThan(score, 0.75)
    }

    func testLookalikeScore_unrelated() {
        let score = EmailFeatureExtractor.lookalikeScore(domain: "randomsite.com")
        XCTAssertLessThan(score, 0.75)
    }

    // MARK: - Authentication

    func testAllAuthMissing() {
        let email = makeNormalized(spf: .unknown, dkim: .unknown, dmarc: .unknown)
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.allAuthMissing)
    }

    func testDmarcFail() {
        let email = makeNormalized(spf: .pass, dkim: .pass, dmarc: .fail)
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.dmarcFail)
        XCTAssertEqual(features.authFailCount, 1)
    }

    // MARK: - Content Heuristics

    func testUrgentLanguage() {
        let email = makeNormalized(textBody: "URGENT: Your account will be suspended immediately")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsUrgentLanguage)
    }

    func testCredentialRequest() {
        let email = makeNormalized(textBody: "Please verify your account password")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsCredentialRequest)
    }

    func testGenericGreeting() {
        let email = makeNormalized(textBody: "Dear Customer, your order is ready")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsGenericGreeting)
    }

    func testNormalEmail() {
        let email = makeNormalized(textBody: "Hey Jimmy, lunch tomorrow?")
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertFalse(features.containsUrgentLanguage)
        XCTAssertFalse(features.containsCredentialRequest)
        XCTAssertFalse(features.containsGenericGreeting)
    }

    // MARK: - Link Features

    func testLoginLink() {
        let url = ExtractedURL(displayText: "Sign in", rawURL: "https://evil.com/login",
                               normalizedURL: "https://evil.com/login", domain: "evil.com",
                               path: "/login", isShortener: false, containsIP: false, isPunycode: false)
        let email = makeNormalized(fromDomain: "bank.com", urls: [url])
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsLoginLink)
        XCTAssertTrue(features.linkDomainUnrelatedToSender)
    }

    func testMismatchedLinkText() {
        let url = ExtractedURL(displayText: "https://paypal.com/verify", rawURL: "https://evil.com/phish",
                               normalizedURL: "https://evil.com/phish", domain: "evil.com",
                               path: "/phish", isShortener: false, containsIP: false, isPunycode: false)
        let email = makeNormalized(urls: [url])
        let features = EmailFeatureExtractor.extract(from: email, contact: nil)
        XCTAssertTrue(features.containsMismatchedLinkText)
    }

    // MARK: - Sender History

    func testSenderFrequentlySafe() {
        let contact = EmailContact(emailAddress: "trusted@example.com")
        contact.contactCount = 50
        contact.averageThreatScore = 5.0
        let email = makeNormalized(fromDomain: "example.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: contact)
        XCTAssertTrue(features.senderFrequentlySafe)
        XCTAssertTrue(features.senderKnown)
    }

    func testUserMarkedPhishing() {
        let contact = EmailContact(emailAddress: "scammer@evil.com")
        contact.userTrustLevel = .phishing_reported
        let email = makeNormalized(fromDomain: "evil.com")
        let features = EmailFeatureExtractor.extract(from: email, contact: contact)
        XCTAssertTrue(features.userMarkedPhishing)
    }

    // MARK: - Helpers

    private func makeNormalized(
        fromName: String = "Test Sender",
        fromDomain: String = "example.com",
        replyToDomain: String? = nil,
        spf: AuthResult = .pass,
        dkim: AuthResult = .pass,
        dmarc: AuthResult = .pass,
        textBody: String = "",
        urls: [ExtractedURL] = [],
        attachments: [ExtractedAttachment] = []
    ) -> NormalizedEmail {
        NormalizedEmail(
            fromName: fromName,
            fromAddress: "test@\(fromDomain)",
            fromDomain: fromDomain,
            replyToAddress: replyToDomain.map { "reply@\($0)" },
            replyToDomain: replyToDomain,
            returnPathDomain: fromDomain,
            spfResult: spf,
            dkimResult: dkim,
            dmarcResult: dmarc,
            subject: "Test Subject",
            textBody: textBody,
            htmlBody: nil,
            urls: urls,
            attachments: attachments,
            isReply: false,
            threadParticipants: []
        )
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailFeatureExtractorTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Write EmailFeatureExtractor implementation**

Create `Gus/Services/Email/EmailFeatureExtractor.swift` with:

- `ThreatFeatures` struct (all fields from spec Section 2, including the 5 added in review: `hasPasswordProtectedArchive`, `hasUnexpectedInvoice`, `hasSafeRecurringAttachment`, `redirectHopCount`, `senderPretendsFamiliarity`). Also add `authPassed: Bool` — derived field needed by R103 (true when DMARC=pass or both SPF and DKIM pass).
- Use `var` properties (not `let`) to enable the `.with(...)` test helper pattern. Add a `static var clean` factory on the struct that returns all-false/zero defaults.
- `static func extract(from email: NormalizedEmail, contact: EmailContact?) -> ThreatFeatures`
- `static func lookalikeScore(domain: String) -> Double` — Levenshtein distance against ~30 high-value brands. Returns 0.0 for exact matches (not a lookalike). Returns similarity score for near-misses.
- Static brand list: `["paypal.com", "microsoft.com", "apple.com", "google.com", "amazon.com", "chase.com", "wellsfargo.com", "bankofamerica.com", "netflix.com", "facebook.com", "instagram.com", "linkedin.com", "twitter.com", "dropbox.com", "icloud.com", "outlook.com", "yahoo.com", "usps.com", "fedex.com", "ups.com", "dhl.com", "irs.gov", "usbank.com", "capitalone.com", "americanexpress.com", "discover.com", "venmo.com", "zelle.com", "coinbase.com", "binance.com"]`
- Keyword lists for each content heuristic (from spec rules R180-R187)
- Login path patterns: `/login`, `/signin`, `/verify`, `/account`, `/security`, `/authenticate`
- Levenshtein distance as a private helper function

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/EmailFeatureExtractorTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/EmailFeatureExtractor.swift GusTests/EmailFeatureExtractorTests.swift
git commit -m "feat(email): add EmailFeatureExtractor with 35+ threat features"
```

---

## Chunk 3: Rule Engine & Decision Engine

### Task 6: ThreatRuleEngine

**Files:**
- Create: `Gus/Services/Email/ThreatRuleEngine.swift`
- Test: `GusTests/ThreatRuleEngineTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/ThreatRuleEngineTests.swift
import XCTest
@testable import Gus

final class ThreatRuleEngineTests: XCTestCase {

    let engine = ThreatRuleEngine()

    // MARK: - Individual Rules

    func testR100_allAuthMissing() {
        var f = ThreatFeatures.clean
        f = f.with(allAuthMissing: true)
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R100"))
        XCTAssertGreaterThanOrEqual(result.baseScore, 18)
    }

    func testR101_dmarcFail() {
        var f = ThreatFeatures.clean
        f = f.with(dmarcFail: true)
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R101"))
    }

    func testR103_authPass() {
        let f = ThreatFeatures.clean  // default has no flags, simulates clean email
        // R103 fires when auth passes — need to set up features that indicate pass
        var features = ThreatFeatures.clean
        features = features.with(authPassed: true)
        let result = engine.evaluate(features)
        XCTAssertTrue(result.ruleHits.contains("R103"))
        // Score should be negative from this rule
    }

    func testR142_loginLinkHardFloor() {
        var f = ThreatFeatures.clean
        f = f.with(containsLoginLink: true, linkDomainUnrelatedToSender: true)
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R142"))
        XCTAssertGreaterThanOrEqual(result.hardFloor, 75)
    }

    func testR160_executableHardFloor() {
        var f = ThreatFeatures.clean
        f = f.with(hasHighRiskAttachment: true)
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R160"))
        XCTAssertGreaterThanOrEqual(result.hardFloor, 85)
    }

    func testR203_userMarkedSafe() {
        var f = ThreatFeatures.clean
        f = f.with(userMarkedSafe: true)
        let result = engine.evaluate(f)
        XCTAssertTrue(result.ruleHits.contains("R203"))
        XCTAssertLessThan(result.baseScore, 0) // negative score from trust
    }

    // MARK: - Additive Scoring

    func testMultipleRulesAdditive() {
        var f = ThreatFeatures.clean
        f = f.with(dmarcFail: true, containsUrgentLanguage: true, containsCredentialRequest: true)
        let result = engine.evaluate(f)
        // R101(+20) + R180(+10) + R181(+25) = 55 minimum
        XCTAssertGreaterThanOrEqual(result.baseScore, 55)
    }

    // MARK: - Score Clamping

    func testScoreClampedTo100() {
        // Stack many rules to exceed 100
        var f = ThreatFeatures.clean
        f = f.with(
            allAuthMissing: true,      // R100: +18
            dmarcFail: true,           // R101: +20
            fromReplyToMismatch: true, // R120: +15
            displayNameImpersonation: true, // R121: +20
            containsCredentialRequest: true, // R181: +25
            containsLoginLink: true,   // R142: +28
            linkDomainUnrelatedToSender: true, // R140: +22
            hasHighRiskAttachment: true // R160: +35
        )
        let result = engine.evaluate(f)
        XCTAssertLessThanOrEqual(result.baseScore, 100)
    }

    func testScoreClampedTo0() {
        var f = ThreatFeatures.clean
        f = f.with(userMarkedSafe: true, senderFrequentlySafe: true, authPassed: true)
        let result = engine.evaluate(f)
        XCTAssertGreaterThanOrEqual(result.baseScore, 0)
    }

    // MARK: - Hard Floor Survives Trust

    func testHardFloorSurvivesTrustSignals() {
        var f = ThreatFeatures.clean
        f = f.with(
            hasHighRiskAttachment: true,  // R160: +35, floor 85
            userMarkedSafe: true,         // R203: -20
            senderFrequentlySafe: true    // R202: -8
        )
        let result = engine.evaluate(f)
        XCTAssertGreaterThanOrEqual(result.hardFloor, 85)
    }
}
```

Note: `ThreatFeatures.clean` is a static factory returning all-false/zero features. The `.with(...)` methods are test helpers that return modified copies. The implementer should add these as an extension in the test file.

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatRuleEngineTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Write ThreatRuleEngine implementation**

Create `Gus/Services/Email/ThreatRuleEngine.swift` with:

- `ThreatRule` struct: `id: String`, `category: RuleCategory`, `description: String`, `score: Int`, `hardFloor: Int?`, `evaluate: @Sendable (ThreatFeatures) -> Bool`
- `RuleEngineResult` struct: `baseScore: Int`, `hardFloor: Int`, `ruleHits: [String]`, `reasons: [String]`, `firedRules: [ThreatRule]`
- `ThreatRuleEngine` struct (Sendable) with `let rules: [ThreatRule]` initialized with all 34 rules from spec Section 3
- `func evaluate(_ features: ThreatFeatures) -> RuleEngineResult` — iterate rules, collect hits, sum scores, clamp 0-100, track max hard floor
- Add `static var clean: ThreatFeatures` factory on ThreatFeatures (in the same file or via extension) returning all-false/zero
- Note: `ThreatRule`'s `evaluate` closure must be marked `@Sendable` (as shown in the spec). With all stored properties being `Sendable` and the closure marked `@Sendable`, the struct can conform to `Sendable` without `@unchecked`. No `@unchecked Sendable` needed here.

Also add test helpers in the test file:

```swift
extension ThreatFeatures {
    func with(/* named params for each field */) -> ThreatFeatures {
        // Return a copy with specified fields overridden
    }
}
```

Since `ThreatFeatures` uses `var` properties, implement `with(...)` as a mutating-copy pattern:

```swift
extension ThreatFeatures {
    func with(
        allAuthMissing: Bool? = nil,
        dmarcFail: Bool? = nil,
        authPassed: Bool? = nil,
        fromReplyToMismatch: Bool? = nil,
        displayNameImpersonation: Bool? = nil,
        containsLoginLink: Bool? = nil,
        linkDomainUnrelatedToSender: Bool? = nil,
        containsUrgentLanguage: Bool? = nil,
        containsCredentialRequest: Bool? = nil,
        hasHighRiskAttachment: Bool? = nil,
        userMarkedSafe: Bool? = nil,
        senderFrequentlySafe: Bool? = nil
        // ... add more as needed
    ) -> ThreatFeatures {
        var copy = self
        if let v = allAuthMissing { copy.allAuthMissing = v }
        if let v = dmarcFail { copy.dmarcFail = v }
        if let v = authPassed { copy.authPassed = v }
        // ... etc
        return copy
    }
}
```

Place this extension in the test file, not in production code.

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatRuleEngineTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/ThreatRuleEngine.swift GusTests/ThreatRuleEngineTests.swift
git commit -m "feat(email): add ThreatRuleEngine with 34 weighted rules and hard floors"
```

---

### Task 7: ThreatDecisionEngine

**Files:**
- Create: `Gus/Services/Email/ThreatDecisionEngine.swift`
- Test: `GusTests/ThreatDecisionEngineTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/ThreatDecisionEngineTests.swift
import XCTest
@testable import Gus

final class ThreatDecisionEngineTests: XCTestCase {

    let engine = ThreatDecisionEngine()

    // MARK: - Score-to-Category Mapping

    func testScoreThresholds() {
        XCTAssertEqual(engine.categoryForScore(0), .safe)
        XCTAssertEqual(engine.categoryForScore(15), .safe)
        XCTAssertEqual(engine.categoryForScore(16), .bulk)
        XCTAssertEqual(engine.categoryForScore(30), .bulk)
        XCTAssertEqual(engine.categoryForScore(31), .spam)
        XCTAssertEqual(engine.categoryForScore(50), .spam)
        XCTAssertEqual(engine.categoryForScore(51), .suspicious)
        XCTAssertEqual(engine.categoryForScore(69), .suspicious)
        XCTAssertEqual(engine.categoryForScore(70), .phishing)
        XCTAssertEqual(engine.categoryForScore(84), .phishing)
        XCTAssertEqual(engine.categoryForScore(85), .high_risk)
        XCTAssertEqual(engine.categoryForScore(100), .high_risk)
    }

    // MARK: - Action Mapping

    func testActionMapping() {
        XCTAssertEqual(engine.actionForCategory(.safe), .inbox)
        XCTAssertEqual(engine.actionForCategory(.bulk), .inbox_low)
        XCTAssertEqual(engine.actionForCategory(.spam), .junk)
        XCTAssertEqual(engine.actionForCategory(.suspicious), .warn)
        XCTAssertEqual(engine.actionForCategory(.phishing), .quarantine)
        XCTAssertEqual(engine.actionForCategory(.high_risk), .quarantine_hard)
    }

    // MARK: - AI Score Adjustment

    func testAIModifier_highMalicious() {
        let ai = ThreatAIResult(intent: .credential_harvest, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.85,
                                confidenceBulk: 0.0, confidencePersonal: 0.0, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), 20)
    }

    func testAIModifier_mediumMalicious() {
        let ai = ThreatAIResult(intent: .unknown, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.5,
                                confidenceBulk: 0.0, confidencePersonal: 0.0, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), 10)
    }

    func testAIModifier_highPersonal() {
        let ai = ThreatAIResult(intent: .personal, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.0,
                                confidenceBulk: 0.0, confidencePersonal: 0.9, explanation: "")
        XCTAssertEqual(engine.aiModifier(for: ai), -10)
    }

    func testAIModifier_maliciousTakesPrecedence() {
        let ai = ThreatAIResult(intent: .bec, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.7,
                                confidenceBulk: 0.0, confidencePersonal: 0.9, explanation: "")
        // Malicious >= 0.6 → +15, takes precedence over personal
        XCTAssertEqual(engine.aiModifier(for: ai), 15)
    }

    // MARK: - Hard Floor Enforcement

    func testHardFloorSurvivesAI() {
        let ruleResult = RuleEngineResult(baseScore: 90, hardFloor: 85,
                                          ruleHits: ["R160"], reasons: ["Executable attachment"],
                                          firedRules: [])
        let ai = ThreatAIResult(intent: .personal, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.0,
                                confidenceBulk: 0.0, confidencePersonal: 0.95, explanation: "Looks safe")
        let decision = engine.decide(ruleResult: ruleResult, aiResult: ai, contact: nil)
        XCTAssertGreaterThanOrEqual(decision.riskScore, 85)
        XCTAssertEqual(decision.category, .high_risk)
    }

    // MARK: - Full Decision

    func testCleanEmailDecision() {
        let ruleResult = RuleEngineResult(baseScore: 5, hardFloor: 0,
                                          ruleHits: ["R103"], reasons: ["Auth passed"],
                                          firedRules: [])
        let ai = ThreatAIResult(intent: .personal, socialEngineeringSignals: [],
                                requestedActions: [], claimedIdentity: "", confidenceMalicious: 0.0,
                                confidenceBulk: 0.0, confidencePersonal: 0.9, explanation: "Normal email")
        let decision = engine.decide(ruleResult: ruleResult, aiResult: ai, contact: nil)
        XCTAssertEqual(decision.category, .safe)
        XCTAssertEqual(decision.recommendedAction, .inbox)
    }

    func testPhishingEmailDecision() {
        let ruleResult = RuleEngineResult(baseScore: 72, hardFloor: 75,
                                          ruleHits: ["R142", "R181"], reasons: ["Login link", "Credential request"],
                                          firedRules: [])
        let decision = engine.decide(ruleResult: ruleResult, aiResult: nil, contact: nil)
        XCTAssertGreaterThanOrEqual(decision.riskScore, 75)
        XCTAssertEqual(decision.category, .phishing)
    }

    func testReasonsLimitedTo5() {
        let ruleResult = RuleEngineResult(baseScore: 60, hardFloor: 0,
                                          ruleHits: Array(repeating: "R100", count: 10),
                                          reasons: (1...10).map { "Reason \($0)" },
                                          firedRules: [])
        let decision = engine.decide(ruleResult: ruleResult, aiResult: nil, contact: nil)
        XCTAssertLessThanOrEqual(decision.reasons.count, 5)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatDecisionEngineTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Write ThreatDecisionEngine implementation**

Create `Gus/Services/Email/ThreatDecisionEngine.swift` with:

- `ThreatAIResult` struct (all fields from spec Section 4)
- `ThreatDecision` struct (category, riskScore, confidence, reasons, recommendedAction, ruleHits, aiResult)
- `ThreatDecisionEngine` struct (Sendable):
  - `func categoryForScore(_ score: Int) -> ThreatCategory`
  - `func actionForCategory(_ category: ThreatCategory) -> ThreatAction`
  - `func aiModifier(for ai: ThreatAIResult) -> Int` — first-match-wins tiers
  - `func decide(ruleResult: RuleEngineResult, aiResult: ThreatAIResult?, contact: EmailContact?) -> ThreatDecision` — full decision flow from spec Section 4

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatDecisionEngineTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/ThreatDecisionEngine.swift GusTests/ThreatDecisionEngineTests.swift
git commit -m "feat(email): add ThreatDecisionEngine with score mapping and AI modifier"
```

---

## Chunk 4: AI Classifier & Pipeline Assembly

### Task 8: FallbackChainExecutor — `localOnly` Flag

**Files:**
- Modify: `Gus/Services/FallbackChainExecutor.swift` (lines 67-71 for buildChain, lines 145-153 for execute)

- [ ] **Step 1: Add `localOnly` parameter to `buildChain()`**

In `Gus/Services/FallbackChainExecutor.swift`, modify `buildChain()` at line 67-71:

```swift
    func buildChain(
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        stepType: ModelRouter.StepType = .simple,
        forceCloud: Bool = false,
        localOnly: Bool = false
    ) -> [ChainEntry] {
```

Then modify the chain-building logic at lines 116-127:

```swift
        if localOnly {
            // Local models only — no cloud providers at all
            addOllamaModels()
        } else if forceCloud {
            addCloudProviders()
            addOllamaModels()
        } else {
            addOllamaModels()
            addCloudProviders()
        }

        // Claude always last — most expensive (skip if localOnly)
        if !localOnly, let key = KeychainHelper.load(key: .claudeAPIKey), !key.isEmpty {
            tryAdd(provider: .claude, model: nil, apiKey: key, tier: .cloudPremium)
        }
```

- [ ] **Step 2: Add `localOnly` parameter to `execute()`**

Modify `execute()` at line 145-153:

```swift
    func execute(
        prompt: String,
        stepType: ModelRouter.StepType = .simple,
        preferred: (provider: LLMProvider, model: String, apiKey: String)? = nil,
        label: String = "fallback",
        skipQualityGate: Bool = false,
        forceCloud: Bool = false,
        localOnly: Bool = false
    ) async throws -> CallResult {
        let chain = buildChain(preferred: preferred, stepType: stepType, forceCloud: forceCloud, localOnly: localOnly)
```

- [ ] **Step 3: Build to verify no regressions**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/FallbackChainExecutor.swift
git commit -m "feat(email): add localOnly flag to FallbackChainExecutor"
```

---

### Task 9: ThreatAIClassifier

**Files:**
- Create: `Gus/Services/Email/ThreatAIClassifier.swift`
- Test: `GusTests/ThreatAIClassifierTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/ThreatAIClassifierTests.swift
import XCTest
@testable import Gus

final class ThreatAIClassifierTests: XCTestCase {

    // MARK: - Prompt Construction

    func testPromptContainsRequiredFields() {
        let email = NormalizedEmail(
            fromName: "Test", fromAddress: "test@example.com", fromDomain: "example.com",
            replyToAddress: nil, replyToDomain: nil, returnPathDomain: "example.com",
            spfResult: .pass, dkimResult: .pass, dmarcResult: .pass,
            subject: "Hello", textBody: "This is a test email body",
            htmlBody: nil, urls: [], attachments: [], isReply: false, threadParticipants: []
        )
        let ruleHits = ["R103"]
        let prompt = ThreatAIClassifier.buildPrompt(normalized: email, ruleHits: ruleHits, senderKnown: true)

        XCTAssertTrue(prompt.contains("example.com"), "Prompt should contain sender domain")
        XCTAssertTrue(prompt.contains("Hello"), "Prompt should contain subject")
        XCTAssertTrue(prompt.contains("test email body"), "Prompt should contain body text")
        XCTAssertTrue(prompt.contains("R103"), "Prompt should contain rule hits")
        XCTAssertTrue(prompt.contains("sender_known"), "Prompt should contain sender familiarity")
    }

    func testPromptTruncatesLongBody() {
        let longBody = String(repeating: "word ", count: 1000)
        let email = NormalizedEmail(
            fromName: "Test", fromAddress: "test@example.com", fromDomain: "example.com",
            replyToAddress: nil, replyToDomain: nil, returnPathDomain: nil,
            spfResult: .unknown, dkimResult: .unknown, dmarcResult: .unknown,
            subject: "Test", textBody: longBody,
            htmlBody: nil, urls: [], attachments: [], isReply: false, threadParticipants: []
        )
        let prompt = ThreatAIClassifier.buildPrompt(normalized: email, ruleHits: [], senderKnown: false)
        // Body should be truncated to ~2000 chars
        XCTAssertLessThan(prompt.count, 4000)
    }

    // MARK: - Response Parsing

    func testParseValidJSON() throws {
        let json = """
        {
            "intent": "newsletter",
            "social_engineering_signals": [],
            "requested_actions": [],
            "claimed_identity": "",
            "confidence_malicious": 0.05,
            "confidence_bulk": 0.9,
            "confidence_personal_legit": 0.05,
            "explanation": "Regular newsletter"
        }
        """
        let result = try ThreatAIClassifier.parseResponse(json)
        XCTAssertEqual(result.intent, .newsletter)
        XCTAssertEqual(result.confidenceBulk, 0.9, accuracy: 0.01)
        XCTAssertEqual(result.confidenceMalicious, 0.05, accuracy: 0.01)
    }

    func testParseMarkdownFencedJSON() throws {
        let response = """
        ```json
        {
            "intent": "personal",
            "social_engineering_signals": [],
            "requested_actions": [],
            "claimed_identity": "",
            "confidence_malicious": 0.0,
            "confidence_bulk": 0.0,
            "confidence_personal_legit": 0.95,
            "explanation": "Normal personal email"
        }
        ```
        """
        let result = try ThreatAIClassifier.parseResponse(response)
        XCTAssertEqual(result.intent, .personal)
        XCTAssertEqual(result.confidencePersonal, 0.95, accuracy: 0.01)
    }

    func testParseMalformedJSON() {
        let garbage = "This is not JSON at all"
        XCTAssertThrowsError(try ThreatAIClassifier.parseResponse(garbage))
    }

    func testParsePhishingResult() throws {
        let json = """
        {
            "intent": "credential_harvest",
            "social_engineering_signals": ["urgency", "authority_impersonation"],
            "requested_actions": ["click_login_link", "verify_account"],
            "claimed_identity": "PayPal",
            "confidence_malicious": 0.92,
            "confidence_bulk": 0.0,
            "confidence_personal_legit": 0.0,
            "explanation": "Fake PayPal requesting credentials"
        }
        """
        let result = try ThreatAIClassifier.parseResponse(json)
        XCTAssertEqual(result.intent, .credential_harvest)
        XCTAssertEqual(result.socialEngineeringSignals, ["urgency", "authority_impersonation"])
        XCTAssertEqual(result.claimedIdentity, "PayPal")
        XCTAssertGreaterThan(result.confidenceMalicious, 0.9)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatAIClassifierTests 2>&1 | tail -5`
Expected: FAIL

- [ ] **Step 3: Write ThreatAIClassifier implementation**

Create `Gus/Services/Email/ThreatAIClassifier.swift` with:

- `final class ThreatAIClassifier: @unchecked Sendable`
- `let fallbackExecutor: FallbackChainExecutor`
- `static let systemPrompt: String` — exact prompt from spec Section 4
- `static func buildPrompt(normalized: NormalizedEmail, ruleHits: [String], senderKnown: Bool) -> String` — builds structured input with subject, from_name, from_domain, reply_to_domain, sender_known, urls (domains only), attachments (filenames only), text_body (truncated to 2000 chars), current_rule_hits
- `static func parseResponse(_ response: String) throws -> ThreatAIResult` — handles raw JSON and markdown-fenced JSON, maps to ThreatAIResult
- `func classify(normalized: NormalizedEmail, ruleHits: [String], senderKnown: Bool) async throws -> ThreatAIResult` — calls `fallbackExecutor.execute(prompt:..., localOnly: true)`, parses response

**Note:** The `classify` method should run off the main actor. Use `Task.detached` or ensure the caller dispatches to a background context. The `EmailSyncService.syncAccount()` method is `@MainActor`, so the pipeline's AI call must not block the main thread. The implementer should wrap the `pipeline.assess()` call in a `Task { }` that captures the needed values, or restructure `syncAccount` to perform the AI pass on a background queue after the main sync loop completes.

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatAIClassifierTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/ThreatAIClassifier.swift GusTests/ThreatAIClassifierTests.swift
git commit -m "feat(email): add ThreatAIClassifier with local-only LLM analysis"
```

---

### Task 10: ThreatFilterPipeline & Provider Headers

**Files:**
- Create: `Gus/Services/Email/ThreatFilterPipeline.swift`
- Modify: `Gus/Services/Email/EmailProviderProtocol.swift` (add `fetchRawHeaders` method)
- Modify: `Gus/Services/Email/GmailProvider.swift` (implement `fetchRawHeaders`)
- Modify: `Gus/Services/Email/OutlookProvider.swift` (implement `fetchRawHeaders`)

- [ ] **Step 1: Add `fetchRawHeaders` to protocol**

Add to `EmailProviderProtocol` in `Gus/Services/Email/EmailProviderProtocol.swift` after the `getUserProfile` method:

```swift
    /// Fetch authentication and security-related headers for a message.
    /// Returns key-value pairs: "Authentication-Results", "Received-SPF", "Return-Path", etc.
    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String]
```

- [ ] **Step 2: Implement `fetchRawHeaders` in GmailProvider**

In `Gus/Services/Email/GmailProvider.swift`, add. **Important:** Use the existing `private func apiRequest(url:accessToken:)` helper (around line 92) instead of building raw URLRequests — this ensures consistent auth headers, 401 handling, and status code checks. If `apiRequest` returns `Data`, parse it the same way. If the implementer finds that the existing `fetchMessageDetail` already returns auth headers in the payload (since it uses `format=full`), they should extract from there instead to avoid a redundant API call.

```swift
    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] {
        let metadataHeaders = "Authentication-Results,Received-SPF,Return-Path,Received"
        let url = "\(Self.baseURL)/messages/\(messageID)?format=metadata&metadataHeaders=\(metadataHeaders)"
        let data = try await apiRequest(url: url, accessToken: accessToken)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let headers = payload["headers"] as? [[String: String]] else {
            return [:]
        }

        var result: [String: String] = [:]
        for header in headers {
            if let name = header["name"], let value = header["value"] {
                result[name] = value
            }
        }
        return result
    }
```

**Note:** If `apiRequest` takes a `URL` not a `String`, construct with `URL(string:)` first. Check the existing method signature.

- [ ] **Step 3: Implement `fetchRawHeaders` in OutlookProvider**

In `Gus/Services/Email/OutlookProvider.swift`, add. **Important:** Use the existing API request helper if available (same pattern as GmailProvider). Also check if the existing `fetchMessages` already includes `internetMessageHeaders` in its `$select` — if so, auth headers may already be in the initial response.

```swift
    func fetchRawHeaders(accessToken: String, messageID: String) async throws -> [String: String] {
        let url = "\(Self.baseURL)/messages/\(messageID)?$select=internetMessageHeaders"
        let data = try await apiRequest(url: url, accessToken: accessToken)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let headers = json["internetMessageHeaders"] as? [[String: String]] else {
            return [:]
        }

        var result: [String: String] = [:]
        for header in headers {
            if let name = header["name"], let value = header["value"] {
                result[name] = value
            }
        }
        return result
    }
```

**Note:** Check the existing API helper method signature. If it doesn't match this pattern, adapt accordingly.

- [ ] **Step 4: Create ThreatFilterPipeline**

Create `Gus/Services/Email/ThreatFilterPipeline.swift`:

```swift
import Foundation
import SwiftData
import os

final class ThreatFilterPipeline: @unchecked Sendable {
    let normalizer = EmailNormalizer()
    let featureExtractor = EmailFeatureExtractor()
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
            let count = Double(contact.contactCount)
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
                    baseline.typicalAttachmentTypes.insert(att.ext)
                }
                baseline.messageCount += 1
                contact.senderBaseline = baseline
            }
        }

        return decision
    }
}
```

- [ ] **Step 5: Build to verify everything compiles**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/Email/ThreatFilterPipeline.swift Gus/Services/Email/EmailProviderProtocol.swift Gus/Services/Email/GmailProvider.swift Gus/Services/Email/OutlookProvider.swift
git commit -m "feat(email): add ThreatFilterPipeline, provider header fetching"
```

---

## Chunk 5: Integration & Wiring

### Task 11: EmailSyncService Integration

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift` (add threatPipeline property, modify syncAccount)

- [ ] **Step 1: Add threatPipeline property**

In `Gus/Services/EmailSyncService.swift`, add after line 16 (`private var timer: AnyCancellable?`):

```swift
    /// Threat filter pipeline — injected by MenuBarViewModel after construction
    var threatPipeline: ThreatFilterPipeline?
```

- [ ] **Step 2: Modify syncAccount to run threat assessment**

In the sync loop (around lines 109-133 where new messages are created), after `updateContact(...)` at line 131, add threat assessment. The modified loop should:

```swift
            for dto in result.messages {
                if !messageExists(providerMessageID: dto.id, accountID: account.id) {
                    let msg = EmailMessage(providerMessageID: dto.id, accountID: account.id)
                    // ... existing field assignments ...
                    modelContext.insert(msg)
                    newCount += 1

                    updateContact(emailAddress: dto.fromAddress, displayName: dto.fromName)

                    // Threat assessment
                    if let pipeline = threatPipeline {
                        // Fetch auth headers
                        var rawHeaders: [String: String] = [:]
                        do {
                            rawHeaders = try await provider.fetchRawHeaders(accessToken: token, messageID: dto.id)
                        } catch {
                            logger.warning("Failed to fetch headers for \(dto.id): \(error.localizedDescription)")
                        }

                        // Find contact for reputation
                        let addr = dto.fromAddress.lowercased()
                        let contactDescriptor = FetchDescriptor<EmailContact>(
                            predicate: #Predicate { $0.emailAddress == addr }
                        )
                        let contact = try? modelContext.fetch(contactDescriptor).first

                        // Run pipeline
                        let _ = await pipeline.assess(
                            message: msg,
                            rawHeaders: rawHeaders,
                            contact: contact,
                            modelContext: modelContext
                        )
                    }
                }
            }
```

- [ ] **Step 3: Build to verify no regressions**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat(email): integrate ThreatFilterPipeline into EmailSyncService"
```

---

### Task 12: GusApp/MenuBarViewModel Wiring

**Files:**
- Modify: `Gus/ViewModels/MenuBarViewModel.swift` (wire threat pipeline after EmailSyncService creation)

- [ ] **Step 1: Wire threat pipeline in MenuBarViewModel**

In `Gus/ViewModels/MenuBarViewModel.swift`, after line 66 where `emailSyncService` is created (`self.emailSyncService = EmailSyncService(modelContext: modelContext, oauthService: self.oauthService)`), the `threatPipeline` needs a `FallbackChainExecutor`. However, `FallbackChainExecutor` requires `OllamaService` and `HealthTracker` which are wired later in `GusApp.swift`.

The cleanest approach: add the pipeline wiring in `GusApp.swift` where the `councilRouter.fallbackExecutor` is already available (around line 158). Add after line 159 (`discovery.fallbackExecutor = councilRouter.fallbackExecutor`):

Actually, check `GusApp.swift` — the `fallbackExecutor` is `councilRouter.fallbackExecutor` (a `FallbackChainExecutor`). Wire it to the sync service:

In `Gus/GusApp.swift`, add after line 159 (`discovery.fallbackExecutor = councilRouter.fallbackExecutor`):

```swift
        // Wire threat filter pipeline for email security scoring
        if let executor = councilRouter.fallbackExecutor {
            let threatPipeline = ThreatFilterPipeline(fallbackExecutor: executor)
            vm.emailSyncService.threatPipeline = threatPipeline
        }
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat(email): wire ThreatFilterPipeline in GusApp"
```

---

### Task 13: EmailClassifier — Skip Threat-Filtered Messages

**Files:**
- Modify: `Gus/Services/EmailClassifier.swift` (skip messages with threatCategory of spam/suspicious/phishing/high_risk)

- [ ] **Step 1: Find where EmailClassifier fetches unclassified messages**

The classifier fetches messages where `classifiedAt == nil`. Add an additional check: also skip messages where `threatCategoryRaw` is one of the threat categories that shouldn't be organizationally classified.

In the predicate that fetches unclassified messages, add:

```swift
// After existing predicate for classifiedAt == nil, add:
// Also skip messages that threat filter flagged as dangerous
let skipCategories = ["spam", "suspicious", "phishing", "high_risk"]
// Filter: classifiedAt == nil AND (threatCategoryRaw == "" OR threatCategoryRaw == "safe" OR threatCategoryRaw == "bulk")
```

The exact location depends on how the classifier queries — look for the `FetchDescriptor<EmailMessage>` with the `classifiedAt` predicate and modify it to also require `threatCategoryRaw` to be empty, "safe", or "bulk".

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/EmailClassifier.swift
git commit -m "feat(email): skip threat-flagged messages in organizational classifier"
```

---

### Task 14: Integration Tests

**Files:**
- Create: `GusTests/ThreatFilterIntegrationTests.swift`

- [ ] **Step 1: Write end-to-end scenario tests**

```swift
// GusTests/ThreatFilterIntegrationTests.swift
import XCTest
@testable import Gus

/// Tests the full pipeline: normalize → extract → rules → decision
/// (AI classifier is excluded — these are deterministic-only integration tests)
final class ThreatFilterIntegrationTests: XCTestCase {

    func testCleanPersonalEmail() {
        let msg = makeMessage(from: "friend@gmail.com", fromName: "Jimmy",
                              subject: "Lunch tomorrow?", body: "Hey, want to grab lunch?")
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")
        let contact = makeContact(email: "friend@gmail.com", count: 50, avgScore: 3.0)

        let (features, ruleResult) = runPipeline(message: msg, headers: headers, contact: contact)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: contact)

        XCTAssertEqual(decision.category, .safe)
        XCTAssertLessThanOrEqual(decision.riskScore, 15)
    }

    func testPhishingEmail() {
        let msg = makeMessage(
            from: "security@paypa1-verify.com", fromName: "PayPal Security",
            subject: "URGENT: Verify your account immediately",
            body: "Dear Customer, your account has been suspended. Click below to verify your password.",
            html: "<a href=\"https://evil.com/login\">https://paypal.com/verify</a>"
        )
        let headers = authHeaders(spf: "fail", dkim: "fail", dmarc: "fail")

        let (features, ruleResult) = runPipeline(message: msg, headers: headers, contact: nil)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: nil)

        XCTAssertGreaterThanOrEqual(decision.riskScore, 70)
        XCTAssertTrue(decision.category == .phishing || decision.category == .high_risk)
    }

    func testExecutableAttachment_hardFloor() {
        let msg = makeMessage(from: "unknown@random.com", fromName: "Someone",
                              subject: "Invoice attached", body: "Please see attached invoice")
        // Simulate attachment by setting features manually
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")

        let normalized = EmailNormalizer.normalize(message: msg, rawHeaders: headers)
        // Create modified normalized with attachment
        let withAttachment = NormalizedEmail(
            fromName: normalized.fromName, fromAddress: normalized.fromAddress,
            fromDomain: normalized.fromDomain, replyToAddress: nil, replyToDomain: nil,
            returnPathDomain: normalized.returnPathDomain,
            spfResult: .pass, dkimResult: .pass, dmarcResult: .pass,
            subject: normalized.subject, textBody: normalized.textBody, htmlBody: nil,
            urls: [], attachments: [ExtractedAttachment(filename: "invoice.exe", mimeType: "application/x-msdownload", sizeBytes: 1024, ext: ".exe")],
            isReply: false, threadParticipants: []
        )
        let features = EmailFeatureExtractor.extract(from: withAttachment, contact: nil)
        let ruleResult = ThreatRuleEngine().evaluate(features)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: nil)

        XCTAssertGreaterThanOrEqual(decision.riskScore, 85)
        XCTAssertEqual(decision.category, .high_risk)
    }

    func testNewsletterWithUnsubscribe() {
        let msg = makeMessage(from: "news@company.com", fromName: "Company Newsletter",
                              subject: "Weekly Update", body: "Here's this week's update. Unsubscribe anytime.")
        msg.hasUnsubscribeLink = true
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")
        let contact = makeContact(email: "news@company.com", count: 20, avgScore: 10.0)

        let (features, ruleResult) = runPipeline(message: msg, headers: headers, contact: contact)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: contact)

        XCTAssertTrue(decision.category == .safe || decision.category == .bulk)
        XCTAssertLessThanOrEqual(decision.riskScore, 30)
    }

    func testAllAuthFailed_genericGreeting_credentialRequest() {
        let msg = makeMessage(
            from: "security@fakebank.com", fromName: "Bank Security",
            subject: "Account verification required",
            body: "Dear Customer, please verify your password immediately to avoid account suspension."
        )
        let headers = authHeaders(spf: "fail", dkim: "fail", dmarc: "fail")

        let (features, ruleResult) = runPipeline(message: msg, headers: headers, contact: nil)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: nil)

        // R100(+18) + R101(+20) + R102(+15) + R181(+25) + R185(+6) + R180(+10) = 94
        XCTAssertGreaterThanOrEqual(decision.riskScore, 70)
        XCTAssertTrue(decision.category == .phishing || decision.category == .high_risk)
    }

    func testTrustedSenderWireTransfer() {
        let msg = makeMessage(
            from: "vendor@trusted.com", fromName: "Trusted Vendor",
            subject: "Updated banking details",
            body: "Please wire the payment to our new bank account"
        )
        let headers = authHeaders(spf: "pass", dkim: "pass", dmarc: "pass")
        let contact = makeContact(email: "vendor@trusted.com", count: 100, avgScore: 5.0, trustLevel: .trusted)

        // Even with trusted sender, wire transfer request should raise score
        let (features, ruleResult) = runPipeline(message: msg, headers: headers, contact: contact)
        let decision = ThreatDecisionEngine().decide(ruleResult: ruleResult, aiResult: nil, contact: contact)

        // R182 (+25) should fire, potentially R201 (+20) for out-of-pattern
        // Trust signals R124 (-10), R202 (-8), R203 (-20) reduce but don't eliminate
        XCTAssertGreaterThanOrEqual(decision.riskScore, 16, "Wire transfer from trusted sender should still flag")
    }

    // MARK: - Helpers

    private func makeMessage(from: String, fromName: String, subject: String,
                             body: String, html: String? = nil) -> EmailMessage {
        let msg = EmailMessage(providerMessageID: UUID().uuidString, accountID: UUID())
        msg.fromAddress = from
        msg.fromName = fromName
        msg.subject = subject
        msg.bodyText = body
        msg.bodyHTML = html ?? ""
        return msg
    }

    private func authHeaders(spf: String, dkim: String, dmarc: String) -> [String: String] {
        ["Authentication-Results": "server; spf=\(spf); dkim=\(dkim); dmarc=\(dmarc)"]
    }

    private func makeContact(email: String, count: Int, avgScore: Double,
                             trustLevel: TrustLevel? = nil) -> EmailContact {
        let contact = EmailContact(emailAddress: email.lowercased())
        contact.contactCount = count
        contact.averageThreatScore = avgScore
        contact.senderDomainSeenCount = count
        if let trust = trustLevel {
            contact.userTrustLevel = trust
        }
        return contact
    }

    private func runPipeline(message: EmailMessage, headers: [String: String],
                             contact: EmailContact?) -> (ThreatFeatures, RuleEngineResult) {
        let normalized = EmailNormalizer.normalize(message: message, rawHeaders: headers)
        let features = EmailFeatureExtractor.extract(from: normalized, contact: contact)
        let ruleResult = ThreatRuleEngine().evaluate(features)
        return (features, ruleResult)
    }
}
```

- [ ] **Step 2: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' -only-testing GusTests/ThreatFilterIntegrationTests 2>&1 | tail -5`
Expected: PASS

- [ ] **Step 3: Commit**

```bash
git add GusTests/ThreatFilterIntegrationTests.swift
git commit -m "test(email): add threat filter integration tests for end-to-end scenarios"
```

---

### Task 15: Full Build & Test Verification

- [ ] **Step 1: Run full build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run all tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus test -destination 'platform=macOS' 2>&1 | grep -E "(Test Suite|Tests|Passed|Failed)" | tail -10`
Expected: All tests pass, including new threat filter tests

- [ ] **Step 3: Fix any failures and re-run**

If any test fails, fix the issue and re-run. Do not commit broken tests.

- [ ] **Step 4: Final commit if any fixes were needed**

```bash
git add -A
git commit -m "fix(email): resolve test failures from threat filter integration"
```

---

## Deferred to Phase B (Email Skill File & Learning System)

The following spec features are **intentionally not included** in this plan. They are part of Phase B:

1. **User feedback handling** (spec Section 5) — `ThreatFeedback` enum is defined but no handler/service processes feedback actions. This will be built as part of the skill file/chat interface where users teach GUS about their email preferences.

2. **Background re-scan** — Messages assessed with `threatVersion = 1` (rules-only, when Ollama was down) are not automatically re-scanned. This will be added as a background job in Phase B.

3. **Attachment metadata extraction from providers** — `NormalizedEmail.attachments` will be empty until the providers are updated to extract attachment metadata from their existing API responses. The rule engine handles this gracefully (attachment rules simply won't fire). Phase B will add `fetchAttachmentMetadata()` or extract from existing `fetchMessageDetail` responses.

4. **UI changes** — No UI tasks are included. Threat scores, risk badges, warning banners, and feedback buttons will be built in Phase B alongside the email chat interface.
