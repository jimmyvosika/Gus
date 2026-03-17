# Progressive Autonomy Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** GUS learns from user confirmations to progressively automate email triage with confidence-weighted pattern tracking, batch confirmation, and daily digest review.

**Architecture:** Three new SwiftData models (`ConfirmationPattern`, `EmailAutoRule`, `AutoActDigestEntry`) + one service (`ConfirmationPatternService`) integrate with the existing `EmailSyncService` auto-move pipeline. The service checks autonomy tiers during auto-move to decide between suggest/autoAct/fullyAutonomous behavior, and records confirmations from existing confirmation methods.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, macOS 15+, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-16-progressive-autonomy-design.md`

**Build command:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build`

**Test command:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test`

---

## Chunk 1: Models + Enum

### Task 1: Add AutonomyTier Enum

**Files:**
- Modify: `Gus/Models/ThreatEnums.swift` (add enum after line 170)
- Test: `GusTests/ConfirmationPatternTests.swift` (new file)

- [ ] **Step 1: Write the failing test**

Create `GusTests/ConfirmationPatternTests.swift`:

```swift
import XCTest
@testable import Gus

final class ConfirmationPatternTests: XCTestCase {

    func testAutonomyTierRawValues() {
        XCTAssertEqual(AutonomyTier.suggest.rawValue, "suggest")
        XCTAssertEqual(AutonomyTier.autoAct.rawValue, "autoAct")
        XCTAssertEqual(AutonomyTier.fullyAutonomous.rawValue, "fullyAutonomous")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case|error:.*AutonomyTier|BUILD)'`
Expected: FAIL — `AutonomyTier` not found

- [ ] **Step 3: Write the enum**

Add to `Gus/Models/ThreatEnums.swift` after the closing `}` of `GusEmailCategory` (after line 170):

```swift

// MARK: - Autonomy Tier

enum AutonomyTier: String, Codable, Sendable {
    case suggest           // Default — classify + move to GUS folder, wait for confirm
    case autoAct           // Move silently, appears in daily digest
    case fullyAutonomous   // Move silently, no digest (explicit rule promotion only)
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*ConfirmationPattern|BUILD)'`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/ThreatEnums.swift GusTests/ConfirmationPatternTests.swift
git commit -m "feat: add AutonomyTier enum to ThreatEnums"
```

---

### Task 2: Create ConfirmationPattern Model

**Files:**
- Create: `Gus/Models/ConfirmationPattern.swift`
- Modify: `GusTests/ConfirmationPatternTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `GusTests/ConfirmationPatternTests.swift`:

```swift
import SwiftData

// Add to ConfirmationPatternTests class:

    private func makeContext() throws -> ModelContext {
        let schema = Schema([ConfirmationPattern.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testRecordConfirmationIncrementsScoreByConfidence() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)

        pattern.recordConfirmation(aiConfidence: 0.9)
        XCTAssertEqual(pattern.confirmationCount, 1)
        XCTAssertEqual(pattern.weightedScore, 0.9, accuracy: 0.001)
        XCTAssertNotNil(pattern.lastConfirmedAt)

        pattern.recordConfirmation(aiConfidence: 0.8)
        XCTAssertEqual(pattern.confirmationCount, 2)
        XCTAssertEqual(pattern.weightedScore, 1.7, accuracy: 0.001)
    }

    func testRecordConfirmationFallsBackTo05WhenZero() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)

        pattern.recordConfirmation(aiConfidence: 0.0)
        XCTAssertEqual(pattern.weightedScore, 0.5, accuracy: 0.001)
    }

    func testUndoConfirmationDecrementsAndFloorsAtZero() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)

        pattern.recordConfirmation(aiConfidence: 0.8)
        pattern.undoConfirmation(aiConfidence: 0.8)
        XCTAssertEqual(pattern.confirmationCount, 0)
        XCTAssertEqual(pattern.weightedScore, 0.0, accuracy: 0.001)

        // Undo past zero should floor at 0
        pattern.undoConfirmation(aiConfidence: 0.5)
        XCTAssertEqual(pattern.confirmationCount, 0)
        XCTAssertEqual(pattern.weightedScore, 0.0, accuracy: 0.001)
    }

    func testAutonomyTierBasedOnWeightedScore() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "spam@example.com", senderDomain: "example.com", category: .junk)
        context.insert(pattern)

        XCTAssertEqual(pattern.autonomyTier, .suggest)

        // Score 2.9 — still suggest
        pattern.weightedScore = 2.9
        XCTAssertEqual(pattern.autonomyTier, .suggest)

        // Score 3.0 — autoAct
        pattern.weightedScore = 3.0
        XCTAssertEqual(pattern.autonomyTier, .autoAct)

        // Score 5.0 — still autoAct (fullyAutonomous only via explicit rule)
        pattern.weightedScore = 5.0
        XCTAssertEqual(pattern.autonomyTier, .autoAct)
    }

    func testGusCategoryComputedProperty() throws {
        let context = try makeContext()
        let pattern = ConfirmationPattern(accountID: UUID(), senderAddress: "test@example.com", senderDomain: "example.com", category: .newsletters)
        context.insert(pattern)

        XCTAssertEqual(pattern.gusCategory, .newsletters)
        pattern.gusCategory = .junk
        XCTAssertEqual(pattern.gusCategoryRaw, "junk")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*ConfirmationPattern|BUILD)'`
Expected: FAIL — `ConfirmationPattern` not found

- [ ] **Step 3: Create the model**

Create `Gus/Models/ConfirmationPattern.swift`:

```swift
import Foundation
import SwiftData

@Model
final class ConfirmationPattern {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var senderAddress: String = ""
    var senderDomain: String = ""
    var gusCategoryRaw: String = ""
    var confirmationCount: Int = 0
    var weightedScore: Double = 0.0
    var lastConfirmedAt: Date? = nil
    var suggestionDismissedAt: Date? = nil
    var createdAt: Date = Date()

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    var autonomyTier: AutonomyTier {
        weightedScore >= 3.0 ? .autoAct : .suggest
    }

    init(accountID: UUID, senderAddress: String, senderDomain: String, category: GusEmailCategory) {
        self.id = UUID()
        self.accountID = accountID
        self.senderAddress = senderAddress.lowercased()
        self.senderDomain = senderDomain.lowercased()
        self.gusCategoryRaw = category.rawValue
        self.createdAt = Date()
    }

    func recordConfirmation(aiConfidence: Double) {
        let confidence = aiConfidence > 0 ? aiConfidence : 0.5
        confirmationCount += 1
        weightedScore += confidence
        lastConfirmedAt = Date()
    }

    func undoConfirmation(aiConfidence: Double) {
        let confidence = aiConfidence > 0 ? aiConfidence : 0.5
        confirmationCount = max(0, confirmationCount - 1)
        weightedScore = max(0.0, weightedScore - confidence)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*ConfirmationPattern|BUILD)'`
Expected: All 6 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/ConfirmationPattern.swift GusTests/ConfirmationPatternTests.swift
git commit -m "feat: add ConfirmationPattern model with weighted scoring"
```

---

### Task 3: Create EmailAutoRule Model

**Files:**
- Create: `Gus/Models/EmailAutoRule.swift`
- Create: `GusTests/EmailAutoRuleTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/EmailAutoRuleTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class EmailAutoRuleTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([EmailAutoRule.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testDomainRuleMatchesDomain() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .junk)
        context.insert(rule)

        XCTAssertTrue(rule.matches(senderAddress: "noreply@store.com"))
        XCTAssertTrue(rule.matches(senderAddress: "promos@store.com"))
        XCTAssertFalse(rule.matches(senderAddress: "noreply@otherstore.com"))
    }

    func testSenderRuleMatchesExactAddress() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "sender", matchValue: "noreply@store.com", category: .junk)
        context.insert(rule)

        XCTAssertTrue(rule.matches(senderAddress: "noreply@store.com"))
        XCTAssertFalse(rule.matches(senderAddress: "promos@store.com"))
    }

    func testDisabledRuleDoesNotMatch() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .junk)
        rule.isEnabled = false
        context.insert(rule)

        XCTAssertFalse(rule.matches(senderAddress: "noreply@store.com"))
    }

    func testGusCategoryComputedProperty() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .newsletters)
        context.insert(rule)

        XCTAssertEqual(rule.gusCategory, .newsletters)
    }

    func testPromoteToFullyAutonomous() throws {
        let context = try makeContext()
        let rule = EmailAutoRule(accountID: UUID(), matchType: "domain", matchValue: "store.com", category: .junk)
        context.insert(rule)

        XCTAssertFalse(rule.isFullyAutonomous)
        XCTAssertNil(rule.promotedAt)

        rule.promote()

        XCTAssertTrue(rule.isFullyAutonomous)
        XCTAssertNotNil(rule.promotedAt)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*EmailAutoRule|BUILD)'`
Expected: FAIL — `EmailAutoRule` not found

- [ ] **Step 3: Create the model**

Create `Gus/Models/EmailAutoRule.swift`:

```swift
import Foundation
import SwiftData

@Model
final class EmailAutoRule {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var matchType: String = "sender"
    var matchValue: String = ""
    var gusCategoryRaw: String = ""
    var isFullyAutonomous: Bool = false
    var isEnabled: Bool = true
    var createdAt: Date = Date()
    var promotedAt: Date? = nil

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    init(accountID: UUID, matchType: String, matchValue: String, category: GusEmailCategory) {
        self.id = UUID()
        self.accountID = accountID
        self.matchType = matchType
        self.matchValue = matchValue.lowercased()
        self.gusCategoryRaw = category.rawValue
        self.createdAt = Date()
    }

    /// Check if this rule matches a given sender address.
    func matches(senderAddress: String) -> Bool {
        guard isEnabled else { return false }
        let addr = senderAddress.lowercased()
        switch matchType {
        case "sender":
            return addr == matchValue
        case "domain":
            let domain = addr.components(separatedBy: "@").last ?? ""
            return domain == matchValue
        default:
            return false
        }
    }

    /// Promote this rule to fully autonomous (no digest entries).
    func promote() {
        isFullyAutonomous = true
        promotedAt = Date()
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*EmailAutoRule|BUILD)'`
Expected: All 5 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/EmailAutoRule.swift GusTests/EmailAutoRuleTests.swift
git commit -m "feat: add EmailAutoRule model with sender/domain matching"
```

---

### Task 4: Create AutoActDigestEntry Model

**Files:**
- Create: `Gus/Models/AutoActDigestEntry.swift`
- Create: `GusTests/AutoActDigestEntryTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/AutoActDigestEntryTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class AutoActDigestEntryTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([AutoActDigestEntry.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testDefaultValues() throws {
        let context = try makeContext()
        let entry = AutoActDigestEntry(
            accountID: UUID(),
            messageID: UUID(),
            providerMessageID: "msg-123",
            senderAddress: "spam@example.com",
            senderDomain: "example.com",
            subject: "Buy now!",
            category: .junk,
            aiConfidence: 0.92
        )
        context.insert(entry)

        XCTAssertFalse(entry.isReviewed)
        XCTAssertFalse(entry.isUndone)
        XCTAssertEqual(entry.gusCategory, .junk)
        XCTAssertEqual(entry.aiConfidence, 0.92, accuracy: 0.001)
        XCTAssertEqual(entry.providerMessageID, "msg-123")
        XCTAssertEqual(entry.subject, "Buy now!")
    }

    func testGusCategoryComputedProperty() throws {
        let context = try makeContext()
        let entry = AutoActDigestEntry(
            accountID: UUID(),
            messageID: UUID(),
            providerMessageID: "msg-123",
            senderAddress: "spam@example.com",
            senderDomain: "example.com",
            subject: "Test",
            category: .newsletters,
            aiConfidence: 0.8
        )
        context.insert(entry)

        XCTAssertEqual(entry.gusCategory, .newsletters)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*AutoActDigestEntry|BUILD)'`
Expected: FAIL — `AutoActDigestEntry` not found

- [ ] **Step 3: Create the model**

Create `Gus/Models/AutoActDigestEntry.swift`:

```swift
import Foundation
import SwiftData

@Model
final class AutoActDigestEntry {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var messageID: UUID = UUID()
    var providerMessageID: String = ""
    var senderAddress: String = ""
    var senderDomain: String = ""
    var subject: String = ""
    var gusCategoryRaw: String = ""
    var aiConfidence: Double = 0.0
    var actedAt: Date = Date()
    var isReviewed: Bool = false
    var isUndone: Bool = false

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    init(
        accountID: UUID,
        messageID: UUID,
        providerMessageID: String,
        senderAddress: String,
        senderDomain: String,
        subject: String,
        category: GusEmailCategory,
        aiConfidence: Double
    ) {
        self.id = UUID()
        self.accountID = accountID
        self.messageID = messageID
        self.providerMessageID = providerMessageID
        self.senderAddress = senderAddress.lowercased()
        self.senderDomain = senderDomain.lowercased()
        self.subject = subject
        self.gusCategoryRaw = category.rawValue
        self.aiConfidence = aiConfidence
        self.actedAt = Date()
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*AutoActDigest|BUILD)'`
Expected: All 2 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AutoActDigestEntry.swift GusTests/AutoActDigestEntryTests.swift
git commit -m "feat: add AutoActDigestEntry model for daily digest tracking"
```

---

### Task 5: Register New Models in GusApp Schema

**Files:**
- Modify: `Gus/GusApp.swift:48` (add 3 models to schema array)

- [ ] **Step 1: Add new models to app schema**

In `Gus/GusApp.swift`, find the schema array (line 28-55). After line 48 (`EmailMetrics.self,`), add:

```swift
        ConfirmationPattern.self,
        EmailAutoRule.self,
        AutoActDigestEntry.self,
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat: register ConfirmationPattern, EmailAutoRule, AutoActDigestEntry in app schema"
```

---

## Chunk 2: ConfirmationPatternService

### Task 6: Create ConfirmationPatternService — Core Methods

**Files:**
- Create: `Gus/Services/Email/ConfirmationPatternService.swift`
- Create: `GusTests/ConfirmationPatternServiceTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/ConfirmationPatternServiceTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class ConfirmationPatternServiceTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            ConfirmationPattern.self,
            EmailAutoRule.self,
            AutoActDigestEntry.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    // MARK: - recordConfirmation

    func testRecordConfirmationCreatesNewPattern() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        service.recordConfirmation(
            accountID: accountID,
            fromAddress: "spam@evil.com",
            category: .junk,
            aiConfidence: 0.9
        )

        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns[0].senderAddress, "spam@evil.com")
        XCTAssertEqual(patterns[0].senderDomain, "evil.com")
        XCTAssertEqual(patterns[0].confirmationCount, 1)
        XCTAssertEqual(patterns[0].weightedScore, 0.9, accuracy: 0.001)
    }

    func testRecordConfirmationUpdatesExistingPattern() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.9)
        service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.8)

        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns[0].confirmationCount, 2)
        XCTAssertEqual(patterns[0].weightedScore, 1.7, accuracy: 0.001)
    }

    func testRecordConfirmationDifferentCategoriesCreatesSeparatePatterns() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        service.recordConfirmation(accountID: accountID, fromAddress: "news@store.com", category: .newsletters, aiConfidence: 0.8)
        service.recordConfirmation(accountID: accountID, fromAddress: "news@store.com", category: .junk, aiConfidence: 0.7)

        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 2)
    }

    // MARK: - recordRejection

    func testRecordRejectionDecrementsOriginalCategory() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        // Build up a pattern
        service.recordConfirmation(accountID: accountID, fromAddress: "legit@store.com", category: .junk, aiConfidence: 0.8)
        service.recordConfirmation(accountID: accountID, fromAddress: "legit@store.com", category: .junk, aiConfidence: 0.7)

        // User says "not junk" — reject the junk classification
        service.recordRejection(accountID: accountID, fromAddress: "legit@store.com", originalCategory: .junk, aiConfidence: 0.7)

        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns[0].confirmationCount, 1)
        XCTAssertEqual(patterns[0].weightedScore, 0.8, accuracy: 0.001)
    }

    func testRecordRejectionWithNoExistingPatternIsNoOp() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)

        // Should not crash or create a pattern
        service.recordRejection(accountID: UUID(), fromAddress: "new@example.com", originalCategory: .junk, aiConfidence: 0.5)

        let desc = FetchDescriptor<ConfirmationPattern>()
        let patterns = try context.fetch(desc)
        XCTAssertEqual(patterns.count, 0)
    }

    // MARK: - autonomyTier

    func testAutonomyTierDefaultIsSuggest() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)

        let tier = service.autonomyTier(for: "unknown@example.com", category: .junk, accountID: UUID())
        XCTAssertEqual(tier, .suggest)
    }

    func testAutonomyTierAutoActWhenScoreReachesThreshold() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        // Build score to 3.0+ (4 confirmations at 0.8 each = 3.2)
        for _ in 0..<4 {
            service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 0.8)
        }

        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .autoAct)
    }

    func testAutonomyTierRuleOverridesPattern() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        // Create an explicit rule (not promoted)
        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: "evil.com", category: .junk)
        context.insert(rule)
        try context.save()

        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .autoAct)
    }

    func testAutonomyTierFullyAutonomousWhenRulePromoted() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: "evil.com", category: .junk)
        rule.promote()
        context.insert(rule)
        try context.save()

        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .fullyAutonomous)
    }

    func testAutonomyTierDisabledRuleIgnored() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: "evil.com", category: .junk)
        rule.isEnabled = false
        context.insert(rule)
        try context.save()

        let tier = service.autonomyTier(for: "spam@evil.com", category: .junk, accountID: accountID)
        XCTAssertEqual(tier, .suggest)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*ConfirmationPatternService|BUILD)'`
Expected: FAIL — `ConfirmationPatternService` not found

- [ ] **Step 3: Create the service**

Create `Gus/Services/Email/ConfirmationPatternService.swift`:

```swift
import Foundation
import SwiftData
import os

@Observable
final class ConfirmationPatternService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "ConfirmationPatternService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Record Confirmation

    /// Record a user confirmation. Takes extracted values (not the message) because
    /// confirmPhishing/blockSender may delete the message before this is called.
    func recordConfirmation(accountID: UUID, fromAddress: String, category: GusEmailCategory, aiConfidence: Double) {
        let addr = fromAddress.lowercased()
        let domain = addr.components(separatedBy: "@").last ?? ""

        let pattern = findOrCreatePattern(accountID: accountID, senderAddress: addr, senderDomain: domain, category: category)
        pattern.recordConfirmation(aiConfidence: aiConfidence)
        try? modelContext.save()

        logger.info("Recorded confirmation for \(addr) → \(category.rawValue) (score: \(pattern.weightedScore))")
    }

    /// Record a rejection (user says GUS was wrong). Decrements the ORIGINAL category's pattern.
    func recordRejection(accountID: UUID, fromAddress: String, originalCategory: GusEmailCategory, aiConfidence: Double) {
        let addr = fromAddress.lowercased()
        guard let pattern = findPattern(accountID: accountID, senderAddress: addr, category: originalCategory) else {
            return // No pattern to decrement — no-op
        }
        pattern.undoConfirmation(aiConfidence: aiConfidence)
        try? modelContext.save()

        logger.info("Recorded rejection for \(addr) → \(originalCategory.rawValue) (score: \(pattern.weightedScore))")
    }

    // MARK: - Autonomy Tier

    /// Determine the autonomy tier for a sender+category combination.
    /// Priority: EmailAutoRule > ConfirmationPattern > default (.suggest)
    func autonomyTier(for senderAddress: String, category: GusEmailCategory, accountID: UUID) -> AutonomyTier {
        let addr = senderAddress.lowercased()

        // 1. Check explicit rules first
        if let rule = findMatchingRule(accountID: accountID, senderAddress: addr, category: category) {
            return rule.isFullyAutonomous ? .fullyAutonomous : .autoAct
        }

        // 2. Check implicit pattern
        if let pattern = findPattern(accountID: accountID, senderAddress: addr, category: category) {
            return pattern.autonomyTier
        }

        // 3. Default
        return .suggest
    }

    // MARK: - Rule Suggestions

    /// Returns domain+category pairs that have crossed the suggestion threshold.
    /// Aggregates scores across all senders in a domain.
    func pendingRuleSuggestions(accountID: UUID) -> [(domain: String, category: GusEmailCategory, score: Double)] {
        let desc = FetchDescriptor<ConfirmationPattern>(
            predicate: #Predicate<ConfirmationPattern> { $0.accountID == accountID && $0.suggestionDismissedAt == nil }
        )
        guard let patterns = try? modelContext.fetch(desc) else { return [] }

        // Group by domain+category, aggregate scores
        var domainScores: [String: (category: GusEmailCategory, score: Double, count: Int)] = [:]
        for pattern in patterns {
            guard let cat = pattern.gusCategory else { continue }
            let key = "\(pattern.senderDomain)|\(cat.rawValue)"
            if var existing = domainScores[key] {
                existing.score += pattern.weightedScore
                existing.count += pattern.confirmationCount
                domainScores[key] = existing
            } else {
                domainScores[key] = (category: cat, score: pattern.weightedScore, count: pattern.confirmationCount)
            }
        }

        // Filter to threshold
        var suggestions: [(domain: String, category: GusEmailCategory, score: Double)] = []
        for (key, value) in domainScores {
            let domain = key.components(separatedBy: "|").first ?? ""
            guard value.score >= 5.0 || value.count >= 6 else { continue }

            // Check no existing rule for this domain+category
            if findMatchingDomainRule(accountID: accountID, domain: domain, category: value.category) != nil {
                continue
            }

            suggestions.append((domain: domain, category: value.category, score: value.score))
        }

        return suggestions.sorted { $0.score > $1.score }
    }

    /// Accept a rule suggestion — creates an EmailAutoRule for the domain.
    func acceptRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory) {
        let rule = EmailAutoRule(accountID: accountID, matchType: "domain", matchValue: domain, category: category)
        modelContext.insert(rule)
        try? modelContext.save()
        logger.info("Accepted rule suggestion: \(domain) → \(category.rawValue)")
    }

    /// Dismiss a rule suggestion — sets suggestionDismissedAt on all patterns for that domain+category.
    func dismissRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory) {
        let domainLower = domain.lowercased()
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<ConfirmationPattern>(
            predicate: #Predicate<ConfirmationPattern> {
                $0.accountID == accountID &&
                $0.senderDomain == domainLower &&
                $0.gusCategoryRaw == categoryRaw
            }
        )
        guard let patterns = try? modelContext.fetch(desc) else { return }
        for pattern in patterns {
            pattern.suggestionDismissedAt = Date()
        }
        try? modelContext.save()
    }

    /// Promote a rule to fully autonomous.
    func promoteRule(rule: EmailAutoRule) {
        rule.promote()
        try? modelContext.save()
    }

    // MARK: - Private Helpers

    private func findOrCreatePattern(accountID: UUID, senderAddress: String, senderDomain: String, category: GusEmailCategory) -> ConfirmationPattern {
        if let existing = findPattern(accountID: accountID, senderAddress: senderAddress, category: category) {
            return existing
        }
        let pattern = ConfirmationPattern(accountID: accountID, senderAddress: senderAddress, senderDomain: senderDomain, category: category)
        modelContext.insert(pattern)
        return pattern
    }

    private func findPattern(accountID: UUID, senderAddress: String, category: GusEmailCategory) -> ConfirmationPattern? {
        let addr = senderAddress.lowercased()
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<ConfirmationPattern>(
            predicate: #Predicate<ConfirmationPattern> {
                $0.accountID == accountID &&
                $0.senderAddress == addr &&
                $0.gusCategoryRaw == categoryRaw
            }
        )
        return try? modelContext.fetch(desc).first
    }

    private func findMatchingRule(accountID: UUID, senderAddress: String, category: GusEmailCategory) -> EmailAutoRule? {
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> {
                $0.accountID == accountID &&
                $0.gusCategoryRaw == categoryRaw &&
                $0.isEnabled == true
            }
        )
        guard let rules = try? modelContext.fetch(desc) else { return nil }
        return rules.first { $0.matches(senderAddress: senderAddress) }
    }

    private func findMatchingDomainRule(accountID: UUID, domain: String, category: GusEmailCategory) -> EmailAutoRule? {
        let categoryRaw = category.rawValue
        let domainLower = domain.lowercased()
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> {
                $0.accountID == accountID &&
                $0.gusCategoryRaw == categoryRaw &&
                $0.matchType == "domain" &&
                $0.matchValue == domainLower
            }
        )
        return try? modelContext.fetch(desc).first
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*ConfirmationPatternService|BUILD)'`
Expected: All 10 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/Email/ConfirmationPatternService.swift GusTests/ConfirmationPatternServiceTests.swift
git commit -m "feat: add ConfirmationPatternService with tier decisions and rule suggestions"
```

---

### Task 7: Add Rule Suggestion Tests

**Files:**
- Modify: `GusTests/ConfirmationPatternServiceTests.swift`

- [ ] **Step 1: Write failing tests for rule suggestions**

Add to `ConfirmationPatternServiceTests`:

```swift
    // MARK: - Rule Suggestions

    func testPendingRuleSuggestionsDomainAggregation() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        // Two senders at same domain, scores add to 5.5
        service.recordConfirmation(accountID: accountID, fromAddress: "noreply@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "noreply@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "noreply@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "promos@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "promos@store.com", category: .junk, aiConfidence: 1.0)
        service.recordConfirmation(accountID: accountID, fromAddress: "promos@store.com", category: .junk, aiConfidence: 0.5)

        let suggestions = service.pendingRuleSuggestions(accountID: accountID)
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions[0].domain, "store.com")
        XCTAssertEqual(suggestions[0].category, .junk)
        XCTAssertEqual(suggestions[0].score, 5.5, accuracy: 0.01)
    }

    func testPendingRuleSuggestionsExcludesExistingRules() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        // Build up score past threshold
        for _ in 0..<6 {
            service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 1.0)
        }

        // Accept the rule
        service.acceptRuleSuggestion(accountID: accountID, domain: "evil.com", category: .junk)

        let suggestions = service.pendingRuleSuggestions(accountID: accountID)
        XCTAssertEqual(suggestions.count, 0)
    }

    func testDismissRuleSuggestionPreventsResurface() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        for _ in 0..<6 {
            service.recordConfirmation(accountID: accountID, fromAddress: "spam@evil.com", category: .junk, aiConfidence: 1.0)
        }

        service.dismissRuleSuggestion(accountID: accountID, domain: "evil.com", category: .junk)

        let suggestions = service.pendingRuleSuggestions(accountID: accountID)
        XCTAssertEqual(suggestions.count, 0)
    }

    func testAcceptRuleSuggestionCreatesRule() throws {
        let context = try makeContext()
        let service = ConfirmationPatternService(modelContext: context)
        let accountID = UUID()

        service.acceptRuleSuggestion(accountID: accountID, domain: "evil.com", category: .junk)

        let desc = FetchDescriptor<EmailAutoRule>()
        let rules = try context.fetch(desc)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0].matchType, "domain")
        XCTAssertEqual(rules[0].matchValue, "evil.com")
        XCTAssertFalse(rules[0].isFullyAutonomous)
    }
```

- [ ] **Step 2: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*ConfirmationPatternService|BUILD)'`
Expected: All 14 PASS (these tests should pass with the existing implementation since the service already has these methods)

- [ ] **Step 3: Commit**

```bash
git add GusTests/ConfirmationPatternServiceTests.swift
git commit -m "test: add rule suggestion tests for domain aggregation and dismiss"
```

---

## Chunk 3: EmailSyncService Integration

### Task 8: Wire ConfirmationPatternService into EmailSyncService

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift` (add property ~line 28, wire confirmation methods ~lines 680-824)

- [ ] **Step 1: Add confirmationPatternService property**

Add after line 28 (`var folderService: EmailFolderService?`):

```swift
    /// Confirmation pattern service for progressive autonomy
    var confirmationPatternService: ConfirmationPatternService?
```

- [ ] **Step 2: Wire confirmJunk (add recordConfirmation call)**

In `confirmJunk(message:)` method (around line 703, before the closing `}`), add after the `pushMove` call:

```swift
        confirmationPatternService?.recordConfirmation(
            accountID: message.accountID,
            fromAddress: message.fromAddress,
            category: .junk,
            aiConfidence: message.threatConfidence
        )
```

- [ ] **Step 3: Wire confirmPhishing (extract values BEFORE delete, then record)**

In `confirmPhishing(message:)`, insert BEFORE the `// Permanent delete` comment (around line 731):

```swift
        // Record confirmation BEFORE delete — message may be removed from context
        let phishAddr = message.fromAddress
        let phishConfidence = message.threatConfidence
        let phishAccountID = message.accountID
        confirmationPatternService?.recordConfirmation(
            accountID: phishAccountID,
            fromAddress: phishAddr,
            category: .phishing,
            aiConfidence: phishConfidence
        )
```

- [ ] **Step 4: Wire confirmNotJunk (capture original category, call recordRejection)**

In `confirmNotJunk(message:)`, insert BEFORE the line `message.userConfirmedCategory = true` (around line 748):

```swift
        // Capture original category BEFORE overwriting to .inbox
        let originalCategory = message.gusCategory ?? .junk
```

Then after the `pushMove` call at the end of the method, add:

```swift
        confirmationPatternService?.recordRejection(
            accountID: message.accountID,
            fromAddress: message.fromAddress,
            originalCategory: originalCategory,
            aiConfidence: message.threatConfidence
        )
```

- [ ] **Step 5: Wire blockSender (extract values before delete, record for all bulk-flagged messages)**

In `blockSender(message:)`, insert BEFORE the `// Flag all existing messages` comment (around line 800):

```swift
        // Record confirmation BEFORE delete
        let blockAddr = message.fromAddress
        let blockConfidence = message.threatConfidence
        let blockAccountID = message.accountID
        confirmationPatternService?.recordConfirmation(
            accountID: blockAccountID,
            fromAddress: blockAddr,
            category: .phishing,
            aiConfidence: blockConfidence
        )
```

Then modify the bulk-flagging loop (around lines 804-809) to also record confirmations:

```swift
        if let senderMessages = try? modelContext.fetch(senderDesc) {
            for msg in senderMessages {
                msg.gusCategory = .phishing
                msg.userConfirmedCategory = true
                confirmationPatternService?.recordConfirmation(
                    accountID: blockAccountID,
                    fromAddress: blockAddr,
                    category: .phishing,
                    aiConfidence: msg.threatConfidence
                )
            }
        }
```

- [ ] **Step 6: Add confirmCategory method for newsletters/orders/offers**

Add after the `blockSender` method (around line 824):

```swift
    /// Confirm a non-threat category (newsletters, orders, offers).
    /// No server-side move needed — message is already in the correct GUS folder.
    @MainActor
    func confirmCategory(message: EmailMessage) async {
        message.userConfirmedCategory = true
        try? modelContext.save()

        confirmationPatternService?.recordConfirmation(
            accountID: message.accountID,
            fromAddress: message.fromAddress,
            category: message.gusCategory ?? .inbox,
            aiConfidence: message.threatConfidence
        )
    }
```

- [ ] **Step 7: Add pushMoveToInbox helper (for digest undo)**

Add after the `confirmCategory` method:

```swift
    /// Move a message back to Inbox on the server. Used by digest undo.
    /// Does NOT whitelist the sender or change trust levels (undo ≠ endorsement).
    @MainActor
    func pushMoveToInbox(message: EmailMessage) async {
        guard let folderSvc = folderService,
              let inboxFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "inbox") else {
            logger.warning("Could not find Inbox folder for pushMoveToInbox")
            return
        }
        await pushMove(message: message, destinationFolderID: inboxFolderID)
    }
```

- [ ] **Step 8: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 9: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat: wire ConfirmationPatternService into all confirmation methods + pushMoveToInbox"
```

---

### Task 9: Add Autonomy Tier Check to Auto-Move + EmailAutoRule Override + Digest Entry Creation

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift` (~lines 460-525, the auto-move block)

- [ ] **Step 1: Add EmailAutoRule override in auto-move**

In the auto-move block, after the trusted sender override check (around line 472, after `msg.gusCategory = .inbox`), add an `else` clause for the EmailAutoRule check:

Find the line:
```swift
                                if let senderContact = try? modelContext.fetch(contactDesc).first,
                                   senderContact.userTrustLevel == .trusted {
                                    category = .inbox
                                    msg.gusCategory = .inbox
                                }
```

After this closing `}`, add:

```swift
                                // EmailAutoRule override — if not trusted, check explicit rules
                                if category != .inbox, confirmationPatternService != nil {
                                    let ruleCategory = findAutoRuleCategory(senderAddress: dto.fromAddress, accountID: accountID)
                                    if let ruleCategory {
                                        category = ruleCategory
                                        msg.gusCategory = ruleCategory
                                    }
                                }
```

- [ ] **Step 2: Add the findAutoRuleCategory helper**

Add a private helper method near the bottom of `EmailSyncService` (before the `// MARK: - Private Push Helpers` section):

```swift
    // MARK: - Auto Rule Lookup

    @MainActor
    private func findAutoRuleCategory(senderAddress: String, accountID: UUID) -> GusEmailCategory? {
        let addr = senderAddress.lowercased()
        let desc = FetchDescriptor<EmailAutoRule>(
            predicate: #Predicate<EmailAutoRule> { $0.accountID == accountID && $0.isEnabled == true }
        )
        guard let rules = try? modelContext.fetch(desc) else { return nil }
        return rules.first(where: { $0.matches(senderAddress: addr) })?.gusCategory
    }
```

- [ ] **Step 3: Add autonomy tier check and digest entry creation in auto-move**

In the auto-move block, after the successful move (around line 489, after `logger.info("Auto-moved message from...")`), add the digest entry logic:

Replace the existing log line:
```swift
                                        logger.info("Auto-moved message from \(dto.fromAddress) to \(category.label)")
```

With:
```swift
                                        // Check autonomy tier for digest tracking
                                        if let patternSvc = confirmationPatternService {
                                            let tier = patternSvc.autonomyTier(for: dto.fromAddress, category: category, accountID: accountID)
                                            if tier == .autoAct {
                                                let entry = AutoActDigestEntry(
                                                    accountID: accountID,
                                                    messageID: msg.id,
                                                    providerMessageID: msg.providerMessageID,
                                                    senderAddress: dto.fromAddress,
                                                    senderDomain: dto.fromAddress.components(separatedBy: "@").last ?? "",
                                                    subject: dto.subject,
                                                    category: category,
                                                    aiConfidence: msg.threatConfidence
                                                )
                                                modelContext.insert(entry)
                                                logger.info("Auto-acted: moved \(dto.fromAddress) to \(category.label) (tier: autoAct)")
                                            } else if tier == .fullyAutonomous {
                                                logger.debug("Fully autonomous: moved \(dto.fromAddress) to \(category.label)")
                                            } else {
                                                logger.info("Auto-moved message from \(dto.fromAddress) to \(category.label)")
                                            }
                                        } else {
                                            logger.info("Auto-moved message from \(dto.fromAddress) to \(category.label)")
                                        }
```

- [ ] **Step 4: Add digest cleanup on sync startup**

In `syncAllAccounts()` method, near the start (after `guard !isSyncing else { return }`, around line 79), add:

```swift
        // Prune old digest entries (30-day retention)
        pruneOldDigestEntries()
```

Add the helper method:

```swift
    @MainActor
    private func pruneOldDigestEntries() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let desc = FetchDescriptor<AutoActDigestEntry>(
            predicate: #Predicate<AutoActDigestEntry> { $0.actedAt < cutoff }
        )
        guard let old = try? modelContext.fetch(desc) else { return }
        for entry in old {
            modelContext.delete(entry)
        }
        if !old.isEmpty {
            try? modelContext.save()
            logger.info("Pruned \(old.count) old digest entries")
        }
    }
```

- [ ] **Step 5: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Run all tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -10`
Expected: All existing tests still pass

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/EmailSyncService.swift
git commit -m "feat: add autonomy tier check, EmailAutoRule override, and digest entries to auto-move"
```

---

## Chunk 4: Batch Confirmation + ViewModel

### Task 10: Add Batch Confirmation to EmailInboxViewModel

**Files:**
- Modify: `Gus/ViewModels/EmailInboxViewModel.swift`
- Create: `GusTests/BatchConfirmTests.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/BatchConfirmTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class BatchConfirmTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailContact.self,
            EmailFilterRule.self,
            ConfirmationPattern.self,
            EmailAutoRule.self,
            AutoActDigestEntry.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testSenderGroupsGroupsByDomain() throws {
        let context = try makeContext()
        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let viewModel = EmailInboxViewModel(modelContext: context, syncService: syncService)

        let accountID = UUID()

        // Create 3 messages from 2 domains
        let msg1 = EmailMessage(providerMessageID: "m1", accountID: accountID)
        msg1.fromAddress = "noreply@store.com"
        msg1.gusCategory = .junk
        msg1.userConfirmedCategory = false
        context.insert(msg1)

        let msg2 = EmailMessage(providerMessageID: "m2", accountID: accountID)
        msg2.fromAddress = "promos@store.com"
        msg2.gusCategory = .junk
        msg2.userConfirmedCategory = false
        context.insert(msg2)

        let msg3 = EmailMessage(providerMessageID: "m3", accountID: accountID)
        msg3.fromAddress = "spam@evil.com"
        msg3.gusCategory = .junk
        msg3.userConfirmedCategory = false
        context.insert(msg3)

        // Already confirmed — should be excluded
        let msg4 = EmailMessage(providerMessageID: "m4", accountID: accountID)
        msg4.fromAddress = "old@store.com"
        msg4.gusCategory = .junk
        msg4.userConfirmedCategory = true
        context.insert(msg4)

        try context.save()

        let groups = viewModel.senderGroups(for: .junk)
        XCTAssertEqual(groups.count, 2) // store.com and evil.com
        let storeDomain = groups.first(where: { $0.domain == "store.com" })
        XCTAssertNotNil(storeDomain)
        XCTAssertEqual(storeDomain?.count, 2)
        let evilDomain = groups.first(where: { $0.domain == "evil.com" })
        XCTAssertNotNil(evilDomain)
        XCTAssertEqual(evilDomain?.count, 1)
    }

    func testBatchConfirmExcludesPhishing() throws {
        // Verify that the batchEligibleCategories does not include .phishing
        let eligible = EmailInboxViewModel.batchEligibleCategories
        XCTAssertTrue(eligible.contains(.junk))
        XCTAssertTrue(eligible.contains(.newsletters))
        XCTAssertTrue(eligible.contains(.orders))
        XCTAssertTrue(eligible.contains(.offers))
        XCTAssertFalse(eligible.contains(.phishing))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(error:.*senderGroups|error:.*batchEligible|BUILD)'`
Expected: FAIL — methods not found

- [ ] **Step 3: Add batch confirmation methods to EmailInboxViewModel**

Add to `Gus/ViewModels/EmailInboxViewModel.swift`, after the `blockSender` method (after line 220):

```swift
    // MARK: - Batch Confirmation

    /// Categories eligible for batch confirmation. Phishing is excluded (too destructive).
    static let batchEligibleCategories: Set<GusEmailCategory> = [.junk, .newsletters, .orders, .offers]

    /// Group unconfirmed messages in a category by sender domain.
    func senderGroups(for category: GusEmailCategory) -> [SenderGroup] {
        let categoryRaw = category.rawValue
        let desc = FetchDescriptor<EmailMessage>(
            predicate: #Predicate<EmailMessage> {
                $0.gusCategoryRaw == categoryRaw && $0.userConfirmedCategory == false
            },
            sortBy: [SortDescriptor(\.fromAddress)]
        )
        guard let messages = try? modelContext.fetch(desc) else { return [] }

        var grouped: [String: (addresses: Set<String>, messages: [EmailMessage])] = [:]
        for msg in messages {
            let domain = msg.fromAddress.lowercased().components(separatedBy: "@").last ?? ""
            if var existing = grouped[domain] {
                existing.addresses.insert(msg.fromAddress.lowercased())
                existing.messages.append(msg)
                grouped[domain] = existing
            } else {
                grouped[domain] = (addresses: [msg.fromAddress.lowercased()], messages: [msg])
            }
        }

        return grouped.map { domain, value in
            SenderGroup(
                id: domain,
                domain: domain,
                senderAddresses: Array(value.addresses).sorted(),
                messages: value.messages
            )
        }.sorted { $0.count > $1.count }
    }

    /// Confirm all messages in a sender group.
    @MainActor
    func confirmSenderGroup(group: SenderGroup, category: GusEmailCategory) {
        let svc = syncService
        for message in group.messages {
            if category == .junk {
                Task { await svc.confirmJunk(message: message) }
            } else {
                Task { await svc.confirmCategory(message: message) }
            }
        }
        refresh()
    }

    /// Confirm all unconfirmed messages in a folder (batch).
    @MainActor
    func confirmAllInFolder(category: GusEmailCategory) {
        guard Self.batchEligibleCategories.contains(category) else { return }
        let groups = senderGroups(for: category)
        for group in groups {
            confirmSenderGroup(group: group, category: category)
        }
    }
```

Also add the `SenderGroup` struct at the top of the file, after the `EmailInboxFilter` enum (after line 27):

```swift
struct SenderGroup: Identifiable {
    let id: String  // domain
    let domain: String
    let senderAddresses: [String]
    let messages: [EmailMessage]
    var count: Int { messages.count }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E '(Test Case.*BatchConfirm|BUILD)'`
Expected: All 2 PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/ViewModels/EmailInboxViewModel.swift GusTests/BatchConfirmTests.swift
git commit -m "feat: add batch confirmation with sender grouping to EmailInboxViewModel"
```

---

### Task 11: Add confirmCategory Quick Action to ViewModel

**Files:**
- Modify: `Gus/ViewModels/EmailInboxViewModel.swift`

- [ ] **Step 1: Add confirmCategory action**

Add after the `blockSender` method (before the batch confirmation section):

```swift
    @MainActor
    func confirmCategory(_ message: EmailMessage) {
        let svc = syncService
        Task { await svc.confirmCategory(message: message) }
        refresh()
    }
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/ViewModels/EmailInboxViewModel.swift
git commit -m "feat: add confirmCategory quick action to EmailInboxViewModel"
```

---

## Chunk 5: UI — Batch Confirm Toolbar + Digest View

### Task 12: Add Batch Confirm UI to EmailInboxView

**Files:**
- Modify: `Gus/Views/MainWindow/EmailInboxView.swift`

- [ ] **Step 1: Add "Confirm All" toolbar button**

In `EmailInboxView`, find the toolbar `HStack` (around line 16). After the filter rules button (around line 58), add a conditional "Confirm All" button:

```swift
                    // Batch confirm button for GUS folders
                    if let gusCat = viewModel.selectedFilter.gusCategory,
                       EmailInboxViewModel.batchEligibleCategories.contains(gusCat) {
                        let unconfirmedCount = viewModel.messages.filter { !$0.userConfirmedCategory }.count
                        if unconfirmedCount > 0 {
                            Button {
                                viewModel.confirmAllInFolder(category: gusCat)
                            } label: {
                                Label("Confirm All (\(unconfirmedCount))", systemImage: "checkmark.circle")
                            }
                            .help("Confirm all \(unconfirmedCount) messages in this folder")
                        }
                    }
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/MainWindow/EmailInboxView.swift
git commit -m "feat: add Confirm All toolbar button for batch confirmation"
```

---

### Task 13: Create GUS Email Digest View

**Files:**
- Create: `Gus/Views/MorningReview/GusEmailDigestView.swift`

- [ ] **Step 1: Create the digest view**

Create `Gus/Views/MorningReview/GusEmailDigestView.swift`:

```swift
import SwiftUI
import SwiftData

struct GusEmailDigestView: View {
    @Environment(\.modelContext) private var modelContext
    var confirmationPatternService: ConfirmationPatternService?
    var syncService: EmailSyncService?

    @Query(
        filter: #Predicate<AutoActDigestEntry> { !$0.isReviewed && !$0.isUndone },
        sort: \AutoActDigestEntry.actedAt, order: .reverse
    )
    private var unreviewed: [AutoActDigestEntry]

    var body: some View {
        if unreviewed.isEmpty && (confirmationPatternService == nil || ruleSuggestions.isEmpty) {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Label("GUS Email Actions", systemImage: "envelope.badge.shield.half.filled")
                    .font(.headline)

                // Auto-acted entries grouped by category then domain
                ForEach(categoryGroups, id: \.category) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Moved to \(group.category.label) (\(group.entries.count))")
                            .font(.subheadline.weight(.semibold))

                        ForEach(group.domainGroups, id: \.domain) { domainGroup in
                            HStack {
                                Text("@\(domainGroup.domain)")
                                    .foregroundStyle(.secondary)
                                Text("— \(domainGroup.count) messages")
                                    .foregroundStyle(.tertiary)
                                Spacer()
                            }
                            .font(.caption)
                        }

                        HStack {
                            Spacer()
                            Button("Undo All") {
                                undoGroup(group)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.5))
                    .cornerRadius(8)
                }

                // Rule suggestions
                if !ruleSuggestions.isEmpty {
                    Text("💡 Rule Suggestions")
                        .font(.subheadline.weight(.semibold))

                    ForEach(ruleSuggestions, id: \.domain) { suggestion in
                        HStack {
                            Text("Auto-\(suggestion.category.label.lowercased()) @\(suggestion.domain)?")
                                .font(.caption)
                            Spacer()
                            Button("Accept") {
                                confirmationPatternService?.acceptRuleSuggestion(
                                    accountID: unreviewed.first?.accountID ?? UUID(),
                                    domain: suggestion.domain,
                                    category: suggestion.category
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)

                            Button("Dismiss") {
                                confirmationPatternService?.dismissRuleSuggestion(
                                    accountID: unreviewed.first?.accountID ?? UUID(),
                                    domain: suggestion.domain,
                                    category: suggestion.category
                                )
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
            .padding()
        }
    }

    // MARK: - Computed Grouping

    private var categoryGroups: [CategoryGroup] {
        var groups: [GusEmailCategory: [AutoActDigestEntry]] = [:]
        for entry in unreviewed {
            guard let cat = entry.gusCategory else { continue }
            groups[cat, default: []].append(entry)
        }
        return groups.map { cat, entries in
            CategoryGroup(category: cat, entries: entries)
        }.sorted { $0.entries.count > $1.entries.count }
    }

    private var ruleSuggestions: [(domain: String, category: GusEmailCategory, score: Double)] {
        guard let svc = confirmationPatternService,
              let accountID = unreviewed.first?.accountID else { return [] }
        return svc.pendingRuleSuggestions(accountID: accountID)
    }

    // MARK: - Actions

    private func undoGroup(_ group: CategoryGroup) {
        guard let svc = syncService else { return }
        for entry in group.entries {
            entry.isUndone = true

            // Decrement pattern score (undo the auto-act confirmation)
            if let cat = entry.gusCategory {
                confirmationPatternService?.recordRejection(
                    accountID: entry.accountID,
                    fromAddress: entry.senderAddress,
                    originalCategory: cat,
                    aiConfidence: entry.aiConfidence
                )
            }

            // Move message back to inbox — use pushMove directly, NOT confirmNotJunk
            // (confirmNotJunk would whitelist the sender and double-decrement the score)
            let entryMsgID = entry.messageID
            let msgDesc = FetchDescriptor<EmailMessage>(
                predicate: #Predicate<EmailMessage> { $0.id == entryMsgID }
            )
            if let msg = try? modelContext.fetch(msgDesc).first {
                msg.gusCategory = .inbox
                msg.userConfirmedCategory = false
                // Move on server via pushMove (no whitelisting, no score changes)
                Task { await svc.pushMoveToInbox(message: msg) }
            }
        }
        try? modelContext.save()
    }
}

// MARK: - Supporting Types

private struct CategoryGroup {
    let category: GusEmailCategory
    let entries: [AutoActDigestEntry]

    var domainGroups: [DomainGroup] {
        var groups: [String: Int] = [:]
        for entry in entries {
            groups[entry.senderDomain, default: 0] += 1
        }
        return groups.map { DomainGroup(domain: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
    }
}

private struct DomainGroup: Identifiable {
    let domain: String
    let count: Int
    var id: String { domain }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/MorningReview/GusEmailDigestView.swift
git commit -m "feat: add GUS Email Digest view for Morning Review"
```

---

## Chunk 6: Final Verification

### Task 14: Full Build + Test Verification

**Files:** None (verification only)

- [ ] **Step 1: Generate and build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`
Expected: All tests pass (722+ existing + new tests). Note any pre-existing failures (AgentSchedulerTests, WorkbenchManagerTests) are unrelated.

- [ ] **Step 3: Count new tests**

Run: `grep -c 'func test' GusTests/ConfirmationPatternTests.swift GusTests/EmailAutoRuleTests.swift GusTests/AutoActDigestEntryTests.swift GusTests/ConfirmationPatternServiceTests.swift GusTests/BatchConfirmTests.swift`
Expected: Total of ~25+ new tests

- [ ] **Step 4: Verify no regressions in existing email tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E 'Test Case.*Email.*(passed|FAILED)'`
Expected: All existing email tests pass
