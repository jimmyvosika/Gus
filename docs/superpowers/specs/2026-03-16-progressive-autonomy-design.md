# Phase 4: Progressive Autonomy — Design

**Date:** 2026-03-16
**Scope:** Confirmation-driven learning, autonomy tiers, batch confirmation, daily digest, explicit rule creation
**Depends On:** Phase 3 (Server-Side Folder Management) — completed

---

## Overview

GUS learns from user confirmations to progressively automate email triage. It starts by suggesting (move to GUS folder, wait for confirm), graduates to auto-acting with daily digest review, and surfaces explicit rule suggestions for high-impact patterns. Progression is confidence-weighted: patterns where GUS was already highly confident advance faster.

---

## 1. New Models

### ConfirmationPattern (SwiftData @Model)

Tracks how often a user confirms GUS's classification for a given sender pattern, weighted by AI confidence.

| Property | Type | Default | Purpose |
|----------|------|---------|---------|
| `id` | `UUID` | `UUID()` | Primary key |
| `accountID` | `UUID` | `UUID()` | Email account scope |
| `senderAddress` | `String` | `""` | Full email address |
| `senderDomain` | `String` | `""` | Domain extracted from address |
| `gusCategoryRaw` | `String` | `""` | Category being confirmed |
| `confirmationCount` | `Int` | `0` | Raw count of confirmations |
| `weightedScore` | `Double` | `0.0` | Σ(1 × aiConfidence) per confirmation |
| `lastConfirmedAt` | `Date?` | `nil` | Most recent confirmation |
| `suggestionDismissedAt` | `Date?` | `nil` | Set when user dismisses rule suggestion |
| `createdAt` | `Date` | `Date()` | First seen |

**Key methods:**
- `recordConfirmation(aiConfidence: Double)` — increments count, adds `1 × aiConfidence` to weightedScore, updates lastConfirmedAt
- `undoConfirmation(aiConfidence: Double)` — decrements count, subtracts confidence from weightedScore, floors at 0.0 (never goes negative)

**Computed property:**
- `autonomyTier: AutonomyTier` — `.suggest` if weightedScore < 3.0, `.autoAct` if >= 3.0

**Uniqueness:** One pattern per `(accountID, senderAddress, gusCategory)` triple.

**Note:** `senderAddress` maps to `EmailMessage.fromAddress` (lowercased). `senderDomain` is extracted as everything after `@`.

### EmailAutoRule (SwiftData @Model)

Explicit rules created from user-approved suggestions. Override implicit pattern weights.

| Property | Type | Default | Purpose |
|----------|------|---------|---------|
| `id` | `UUID` | `UUID()` | Primary key |
| `accountID` | `UUID` | `UUID()` | Email account scope |
| `matchType` | `String` | `"sender"` | `"sender"` or `"domain"` |
| `matchValue` | `String` | `""` | Email address or domain |
| `gusCategoryRaw` | `String` | `""` | Target category |
| `isFullyAutonomous` | `Bool` | `false` | If true, skips daily digest |
| `isEnabled` | `Bool` | `true` | Can be disabled without deleting |
| `createdAt` | `Date` | `Date()` | When created |
| `promotedAt` | `Date?` | `nil` | When promoted to fully autonomous |

**Priority:** Checked before ConfirmationPattern. Explicit rules always win.

### AutoActDigestEntry (SwiftData @Model)

Tracks auto-acted messages for the daily Morning Review digest.

| Property | Type | Default | Purpose |
|----------|------|---------|---------|
| `id` | `UUID` | `UUID()` | Primary key |
| `accountID` | `UUID` | `UUID()` | Email account scope |
| `messageID` | `UUID` | `UUID()` | Reference to EmailMessage |
| `providerMessageID` | `String` | `""` | Server-side message ID (for undo moves) |
| `senderAddress` | `String` | `""` | For grouping + display |
| `senderDomain` | `String` | `""` | For grouping |
| `subject` | `String` | `""` | For display when message is deleted |
| `gusCategoryRaw` | `String` | `""` | What GUS categorized it as |
| `aiConfidence` | `Double` | `0.0` | Confidence at time of action (for undo score adjustment) |
| `actedAt` | `Date` | `Date()` | When auto-acted |
| `isReviewed` | `Bool` | `false` | Marked true when user sees digest |
| `isUndone` | `Bool` | `false` | User reversed this action |

**Self-sufficient rendering:** Stores enough info (sender, domain, subject, category) to render in the digest even if the referenced EmailMessage is deleted.

### AutonomyTier Enum (in ThreatEnums.swift)

```swift
enum AutonomyTier: String, Codable, Sendable {
    case suggest           // Default — classify + move to GUS folder, wait for confirm
    case autoAct           // Move silently, appears in daily digest
    case fullyAutonomous   // Move silently, no digest (explicit rule promotion only)
}
```

---

## 2. ConfirmationPatternService

**`Gus/Services/Email/ConfirmationPatternService.swift`** — `@Observable`, `@unchecked Sendable`

Core service managing pattern tracking, autonomy decisions, and rule suggestions.

### Methods

**`recordConfirmation(accountID: UUID, fromAddress: String, category: GusEmailCategory, aiConfidence: Double)`**
Called after each confirmation action. Takes extracted values (not the message object) because `confirmPhishing`/`blockSender` may delete the message. Extracts domain from `fromAddress`, looks up or creates the `ConfirmationPattern` for `(accountID, senderAddress, gusCategory)`, calls `recordConfirmation(aiConfidence:)`. If `aiConfidence` is 0, falls back to 0.5.

**Important:** Must be called BEFORE any `modelContext.delete(message)` in `confirmPhishing`/`blockSender`.

**`recordRejection(accountID: UUID, fromAddress: String, originalCategory: GusEmailCategory, aiConfidence: Double)`**
Called by `confirmNotJunk` only. Decrements the pattern for the ORIGINAL category (the one GUS got wrong), not `.inbox`. Looks up the `ConfirmationPattern` for `(accountID, senderAddress, originalCategory)` and calls `undoConfirmation(aiConfidence:)`. This teaches GUS that its classification was wrong for this sender.

**`autonomyTier(for senderAddress: String, category: GusEmailCategory, accountID: UUID) → AutonomyTier`**
Priority order:
1. Check `EmailAutoRule` — if enabled match exists, return `.fullyAutonomous` if promoted, else `.autoAct`
2. Check `ConfirmationPattern` — if `weightedScore >= 3.0`, return `.autoAct`
3. Default: `.suggest`

**Note on EmailAutoRule value:** At `.autoAct` tier, an `EmailAutoRule` behaves like a `ConfirmationPattern` at `.autoAct` for tier purposes. The key difference is that an `EmailAutoRule` also **overrides the AI category assignment** (Section 5) — the rule's category is used instead of AI classification. This is the primary value: deterministic category assignment vs. probabilistic AI.

**`pendingRuleSuggestions(accountID: UUID) → [(domain: String, category: GusEmailCategory, score: Double)]`**
Aggregates all `ConfirmationPattern` entries for a domain+category, summing their `weightedScore`. Suggests a rule when the **aggregated domain score** >= 5.0 OR **aggregated confirmationCount** >= 6, AND no matching `EmailAutoRule` exists, AND no pattern for that domain+category has `suggestionDismissedAt` set. This means `noreply@store.com` (score 3.0) + `promotions@store.com` (score 2.5) = domain score 5.5, which triggers a suggestion for `store.com`.

**`acceptRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory)`**
Creates an `EmailAutoRule` with `matchType: "domain"`, `isFullyAutonomous: false`.

**`dismissRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory)`**
Sets `suggestionDismissedAt` on matching patterns for that domain+category.

**`promoteRule(rule: EmailAutoRule)`**
Sets `isFullyAutonomous = true`, `promotedAt = Date()`. Messages matching this rule will no longer appear in the daily digest.

---

## 3. Batch Confirmation

### New Lightweight Confirmation Method

The existing codebase has `confirmJunk`, `confirmPhishing`, `confirmNotJunk`, and `blockSender` — all with heavy side effects. For non-threat categories (newsletters, orders, offers), add a generic method:

**`confirmCategory(message: EmailMessage)` in EmailSyncService:**
- Sets `message.userConfirmedCategory = true`
- Calls `confirmationPatternService.recordConfirmation(...)` with extracted values
- No server-side move (message is already in the correct GUS folder)
- No sender trust changes

### Batch-Eligible Categories

Batch confirmation is available for: **junk, newsletters, orders, offers**.

**Phishing is excluded from batch operations.** Confirming phishing permanently deletes messages and blacklists senders — too destructive for a single click. Phishing must be confirmed one message at a time via the existing `confirmPhishing` method.

### EmailInboxViewModel Additions

**Per-folder bulk confirm:**
- `confirmAllInFolder(category: GusEmailCategory)` — fetches all unconfirmed messages in the current GUS folder. For `.junk`, calls `confirmJunk` per message. For `.newsletters`/`.orders`/`.offers`, calls `confirmCategory` per message.

**Smart grouping:**
- `senderGroups(for category: GusEmailCategory) → [SenderGroup]` — groups unconfirmed messages by sender domain.

```swift
struct SenderGroup: Identifiable {
    let id: String  // domain
    let domain: String
    let senderAddresses: [String]
    let messages: [EmailMessage]
    var count: Int { messages.count }
}
```

- `confirmSenderGroup(group: SenderGroup, category: GusEmailCategory)` — confirms all messages in the group. Each confirmation feeds the pattern tracker, so confirming 8 messages from `@promo.retailer.com` adds 8 weighted entries.

### UI Surface

GUS folder views (junk, newsletters, orders, offers) get a "Confirm All" button in the toolbar. **Phishing folder does NOT get batch confirm.** Below the message list, a grouped view shows sender domains with counts:

```
┌─────────────────────────────────────────┐
│ GUS - Junk (23 unconfirmed)  [Confirm All] │
├─────────────────────────────────────────┤
│ ▸ @marketing.bestbuy.com (12)  [Confirm] │
│ ▸ @promo.nordstrom.com (6)     [Confirm] │
│ ▸ @deals.groupon.com (5)       [Confirm] │
└─────────────────────────────────────────┘
```

Each group row is expandable to see individual messages. No selective exclude within groups — users skip groups they don't want to confirm.

---

## 4. Daily Digest in Morning Review

### Data Flow

1. When `EmailSyncService` auto-moves a message with `autonomyTier == .autoAct`, it inserts an `AutoActDigestEntry`. Messages at `.fullyAutonomous` skip this.
2. Morning Review queries unreviewed entries grouped by date, then by sender domain.
3. New "GUS Email Actions" section in Morning Review dashboard.

### Digest Layout

```
┌─────────────────────────────────────────────┐
│ 📧 GUS Email Actions (since yesterday)       │
├─────────────────────────────────────────────┤
│ Moved to Junk (14)                           │
│   @marketing.bestbuy.com — 8 messages        │
│   @deals.groupon.com — 6 messages            │
│                                    [Undo All] │
├─────────────────────────────────────────────┤
│ Moved to Newsletters (3)                     │
│   @digest.medium.com — 3 messages            │
│                                    [Undo All] │
├─────────────────────────────────────────────┤
│ 💡 Rule Suggestions                          │
│   "Auto-junk @marketing.bestbuy.com?"        │
│                         [Accept] [Dismiss]   │
└─────────────────────────────────────────────┘
```

### Undo Behavior

- **Per-group undo:** Moves all messages back to Inbox on server, decrements each message's `ConfirmationPattern.weightedScore` by the original `aiConfidence` (stored on `AutoActDigestEntry`), marks entry as `isUndone = true`.
- **Undo ≠ endorsement:** Does NOT whitelist the sender. Just reverses the auto-move.
- **Score reversion:** If undo drops `weightedScore` below 3.0, the pattern reverts to `.suggest` tier — GUS stops auto-acting on that sender.

### Rule Suggestions

- Displayed below auto-act summary in digest.
- Shown for patterns crossing suggestion threshold (`weightedScore >= 5.0` OR `confirmationCount >= 6`) without an existing `EmailAutoRule` and not dismissed.
- **Accept** → creates `EmailAutoRule` at `.autoAct` tier (still in digest).
- **Dismiss** → sets `suggestionDismissedAt`, won't resurface.

### Cleanup

`AutoActDigestEntry` records older than 30 days are pruned during sync startup.

---

## 5. Auto-Move Integration Changes

### Modified Decision Tree

```
New inbox message arrives
  → Threat pipeline assesses + assignGusCategory()
  → Check trusted sender override (existing) → force to .inbox if trusted
    (Trusted sender ALWAYS wins — overrides both AI and EmailAutoRule)
  → If not trusted, check EmailAutoRule match → if hit, use rule's category (override AI)
  → Determine autonomyTier via ConfirmationPatternService

  If .suggest (default):
    → Move to GUS folder (existing behavior, unchanged)
    → User sees it in GUS folder, confirms/rejects manually

  If .autoAct:
    → Move to GUS folder (same server-side move)
    → Create AutoActDigestEntry for Morning Review
    → Log: "Auto-acted: moved {sender} to {category} (score: {weightedScore})"

  If .fullyAutonomous:
    → Move to GUS folder (same server-side move)
    → No digest entry, debug logging only
```

The server-side move is identical in all three tiers. The difference is purely in tracking/visibility. Zero new API calls — just local bookkeeping.

**Phishing auto-act behavior:** Auto-act for `.phishing` moves to the "GUS - Phishing" folder (NOT permanent delete). Only explicit user confirmation via `confirmPhishing` triggers permanent delete + blacklist. This is critical — auto-deletion of messages is too destructive for pattern-based autonomy.

### EmailAutoRule Override

After the trusted sender check (which always wins), check `EmailAutoRule` matches:
1. Exact sender match (`matchType == "sender"`)
2. Domain match (`matchType == "domain"`)

If a rule matches, set `msg.gusCategory` to the rule's category. The threat pipeline still runs (for security scoring), but the folder destination is rule-driven.

### Confirmation Method Wiring

**`confirmJunk`:** Before return, call:
```swift
confirmationPatternService?.recordConfirmation(
    accountID: message.accountID, fromAddress: message.fromAddress,
    category: .junk, aiConfidence: message.threatConfidence
)
```

**`confirmPhishing` and `blockSender`:** Extract values AND call recordConfirmation BEFORE `modelContext.delete(message)`:
```swift
let addr = message.fromAddress
let confidence = message.threatConfidence
let acctID = message.accountID
// Record BEFORE delete — message may be removed from context
confirmationPatternService?.recordConfirmation(
    accountID: acctID, fromAddress: addr,
    category: .phishing, aiConfidence: confidence
)
// ... existing delete logic follows ...
```

**`blockSender` additionally:** The existing code bulk-flags all messages from the sender as `.phishing` with `userConfirmedCategory = true`. Record a confirmation for EACH bulk-flagged message (not just the triggering one) to properly feed the pattern tracker:
```swift
for msg in senderMessages {
    msg.gusCategory = .phishing
    msg.userConfirmedCategory = true
    confirmationPatternService?.recordConfirmation(
        accountID: acctID, fromAddress: addr,
        category: .phishing, aiConfidence: msg.threatConfidence
    )
}
```

**`confirmNotJunk`:** Calls `recordRejection` instead, passing the ORIGINAL category (before it gets overwritten to `.inbox`). Must capture BEFORE setting `message.gusCategory = .inbox`:
```swift
let originalCategory = message.gusCategory ?? .junk  // nil-safety fallback; gusCategory is always set for classified messages
confirmationPatternService?.recordRejection(
    accountID: message.accountID, fromAddress: message.fromAddress,
    originalCategory: originalCategory, aiConfidence: message.threatConfidence
)
```

**`confirmCategory` (new):** For newsletters/orders/offers:
```swift
confirmationPatternService?.recordConfirmation(
    accountID: message.accountID, fromAddress: message.fromAddress,
    category: message.gusCategory ?? .inbox, aiConfidence: message.threatConfidence
)
```

No changes to existing confirmation logic beyond these additions.

---

## 6. Code Changes Summary

| File | Change |
|------|--------|
| `Gus/Models/ConfirmationPattern.swift` | New model |
| `Gus/Models/EmailAutoRule.swift` | New model |
| `Gus/Models/AutoActDigestEntry.swift` | New model |
| `Gus/Models/ThreatEnums.swift` | Add `AutonomyTier` enum (email-specific, alongside `GusEmailCategory`) |
| `Gus/Services/Email/ConfirmationPatternService.swift` | New service |
| `Gus/Services/EmailSyncService.swift` | Wire confirmationPatternService, add tier check in auto-move, add digest entry creation |
| `Gus/ViewModels/EmailInboxViewModel.swift` | Add batch confirm, sender grouping, SenderGroup struct |
| `Gus/Views/MainWindow/EmailInboxView.swift` | Add "Confirm All" toolbar button, sender group list |
| `Gus/Views/MorningReview/GusEmailDigestView.swift` | New view for digest section |

---

## 7. Testing Strategy

| Test File | Coverage |
|-----------|----------|
| `ConfirmationPatternTests.swift` | recordConfirmation scoring, undoConfirmation (floors at 0), autonomyTier thresholds |
| `EmailAutoRuleTests.swift` | Rule matching (sender vs domain), priority over patterns, enable/disable |
| `ConfirmationPatternServiceTests.swift` | Tier decisions, rule suggestions (domain aggregation), accept/dismiss, promote, recordRejection decrements original category |
| `AutoMoveIntegrationTests.swift` | Tier branching in auto-move, digest entry creation, fully autonomous skips digest |
| `BatchConfirmTests.swift` | Sender grouping, group confirm feeds pattern tracker, confirm all, phishing excluded from batch |
| `DigestUndoTests.swift` | Undo reverses move, decrements score, tier reversion |

---

## 8. Out of Scope

1. **`.offers` category routing** — `GusEmailCategory.categorize()` currently maps `.marketing` → `.newsletters`, so no messages auto-route to `.offers`. The `.offers` folder exists but only receives messages via manual re-categorization or future `EmailAutoRule` creation. A future update to `categorize()` should distinguish marketing offers from newsletters.
2. **Confidence decay** — Time-based score decay for stale patterns. Can be added later.
2. **Selective exclude in batch confirm** — No checkbox-based exclusion within groups.
3. **Real-time toast/undo** — Daily digest is the review mechanism, not in-the-moment toasts.
4. **Outlook server-side inbox rules** — Requires `MailboxSettings.ReadWrite` OAuth scope. Separate future phase.
5. **Gmail support** — All auto-move and folder management is Outlook-only.
6. **Rule editing UI** — Accept/dismiss/promote only. No full CRUD for rule match patterns.

---

## 9. Future Phases

- **Phase 5: UI Overhaul** — Action-first sidebar, real folder browsing, sync status indicator
- **Phase 6: Server-Side Rules** — Create Outlook inbox rules via Graph API for patterns that reach fully autonomous
- **Phase 7: Confidence Decay** — Time-decay on stale patterns, re-evaluation of dormant senders
