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
- `undoConfirmation(aiConfidence: Double)` — decrements count, subtracts confidence from weightedScore

**Computed property:**
- `autonomyTier: AutonomyTier` — `.suggest` if weightedScore < 3.0, `.autoAct` if >= 3.0

**Uniqueness:** One pattern per `(accountID, senderAddress, gusCategory)` triple.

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
| `senderAddress` | `String` | `""` | For grouping |
| `senderDomain` | `String` | `""` | For grouping |
| `gusCategoryRaw` | `String` | `""` | What GUS categorized it as |
| `aiConfidence` | `Double` | `0.0` | Confidence at time of action (for undo score adjustment) |
| `actedAt` | `Date` | `Date()` | When auto-acted |
| `isReviewed` | `Bool` | `false` | Marked true when user sees digest |
| `isUndone` | `Bool` | `false` | User reversed this action |

### AutonomyTier Enum (in Enums.swift)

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

**`recordConfirmation(message: EmailMessage)`**
Called after each confirmation action. Extracts sender address + domain, looks up or creates the `ConfirmationPattern` for `(accountID, senderAddress, gusCategory)`, calls `recordConfirmation(aiConfidence:)` using `message.threatConfidence` (falls back to 0.5 if no threat assessment).

**`autonomyTier(for senderAddress: String, category: GusEmailCategory, accountID: UUID) → AutonomyTier`**
Priority order:
1. Check `EmailAutoRule` — if enabled match exists, return `.fullyAutonomous` if promoted, else `.autoAct`
2. Check `ConfirmationPattern` — if `weightedScore >= 3.0`, return `.autoAct`
3. Default: `.suggest`

**`pendingRuleSuggestions(accountID: UUID) → [(domain: String, category: GusEmailCategory, score: Double)]`**
Fetches patterns where `weightedScore >= 5.0` OR `confirmationCount >= 6`, grouped by domain, that don't already have a matching `EmailAutoRule` and haven't been dismissed (`suggestionDismissedAt == nil`).

**`acceptRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory)`**
Creates an `EmailAutoRule` with `matchType: "domain"`, `isFullyAutonomous: false`.

**`dismissRuleSuggestion(accountID: UUID, domain: String, category: GusEmailCategory)`**
Sets `suggestionDismissedAt` on matching patterns for that domain+category.

**`promoteRule(rule: EmailAutoRule)`**
Sets `isFullyAutonomous = true`, `promotedAt = Date()`. Messages matching this rule will no longer appear in the daily digest.

---

## 3. Batch Confirmation

### EmailInboxViewModel Additions

**Per-folder bulk confirm:**
- `confirmAllInFolder(category: GusEmailCategory)` — fetches all unconfirmed messages in the current GUS folder, calls the appropriate confirmation method for each, feeds all into `ConfirmationPatternService.recordConfirmation()`.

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

GUS folder views (junk, newsletters, orders, offers, phishing) get a "Confirm All" button in the toolbar. Below the message list, a grouped view shows sender domains with counts:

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
  → Check EmailAutoRule match → if hit, use rule's category (override AI)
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

### EmailAutoRule Override

Before AI classification determines category, check `EmailAutoRule` matches:
1. Exact sender match (`matchType == "sender"`)
2. Domain match (`matchType == "domain"`)

If a rule matches, set `msg.gusCategory` to the rule's category. The threat pipeline still runs (for security scoring), but the folder destination is rule-driven.

### Confirmation Method Wiring

Each of the 4 existing confirmation methods in `EmailSyncService` (`confirmJunk`, `confirmPhishing`, `confirmNotJunk`, `blockSender`) gets one additional call at the end:

```swift
confirmationPatternService?.recordConfirmation(message: message)
```

The service extracts sender, domain, category, and confidence from the message. No changes to existing confirmation logic.

---

## 6. Code Changes Summary

| File | Change |
|------|--------|
| `Gus/Models/ConfirmationPattern.swift` | New model |
| `Gus/Models/EmailAutoRule.swift` | New model |
| `Gus/Models/AutoActDigestEntry.swift` | New model |
| `Gus/Models/Enums.swift` | Add `AutonomyTier` enum |
| `Gus/Services/Email/ConfirmationPatternService.swift` | New service |
| `Gus/Services/EmailSyncService.swift` | Wire confirmationPatternService, add tier check in auto-move, add digest entry creation |
| `Gus/ViewModels/EmailInboxViewModel.swift` | Add batch confirm, sender grouping, SenderGroup struct |
| `Gus/Views/MainWindow/EmailInboxView.swift` | Add "Confirm All" toolbar button, sender group list |
| `Gus/Views/MorningReview/GusEmailDigestView.swift` | New view for digest section |

---

## 7. Testing Strategy

| Test File | Coverage |
|-----------|----------|
| `ConfirmationPatternTests.swift` | recordConfirmation scoring, undoConfirmation, autonomyTier thresholds |
| `EmailAutoRuleTests.swift` | Rule matching (sender vs domain), priority over patterns, enable/disable |
| `ConfirmationPatternServiceTests.swift` | Tier decisions, rule suggestions, accept/dismiss, promote |
| `AutoMoveIntegrationTests.swift` | Tier branching in auto-move, digest entry creation, fully autonomous skips digest |
| `BatchConfirmTests.swift` | Sender grouping, group confirm feeds pattern tracker, confirm all |
| `DigestUndoTests.swift` | Undo reverses move, decrements score, tier reversion |

---

## 8. Out of Scope

1. **Confidence decay** — Time-based score decay for stale patterns. Can be added later.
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
