# Autopilot Phase 2: Advanced UI & Analytics

## Context

Phase 1 delivered the core Autopilot infrastructure: PolicyEngine, PolicyRule/PolicyAuditEntry/TrustPattern models, APIServer + APIRouter with HTTP endpoints, gus-ctl CLI bridge, and a functional UI (AutopilotView, PolicyRuleEditor, AuditLogView, AutopilotViewModel). 110+ tests cover engine and viewmodel.

Phase 2 enhances the UI with deeper analytics, better UX workflows, and production-readiness features. The existing AutopilotView gets a segmented control (Rules / Patterns / Analytics / Settings) to organize the growing content.

## Feature 1: Audit Detail Modal

Clicking an audit log row opens a sheet showing:

- Full arguments JSON (pretty-printed, scrollable)
- Which rule matched (name, pattern, action) or "Default risk-based"
- Risk classification reasoning
- User override button ("Override -> Approve" / "Override -> Deny")
- "Create rule from this" shortcut button that pre-fills PolicyRuleEditor with the tool/command/path from the entry

**Files:** `AuditDetailSheet.swift` (new view), modify `AuditLogView.swift` to add tap handler.

## Feature 2: Statistics Dashboard (Full Analytics Suite)

New `AutopilotAnalyticsView` with Swift Charts.

**Summary Cards Row:**
- Total decisions (today / this week / this month)
- Approval rate percentage
- Average risk level
- Most active agent

**Charts:**
- Time-series line chart: decisions per day over 30 days, lines colored by decision type
- Risk distribution: SectorMark pie chart (low/medium/high/critical)
- Agent activity: horizontal BarMark per agent with stacked decision colors
- Per-project breakdown: table with project name, decision counts, avg risk, top tool
- Trust pattern graduation timeline: line chart of patterns reaching auto-approve over time

**New model:** `PolicyMetrics` (SwiftData) — daily aggregation: date, totalApproved/Denied/Asked, byRiskData (JSON), byAgentData (JSON), avgRiskScore.

**New service:** `PolicyMetricsService` — `computeDailyMetrics()`, `metrics(from:to:)`, `decisionTrend(days:)`, `riskDistribution(from:to:)`, `agentActivity(from:to:)`.

**Export:** "Export CSV" button for date-range filtered audit entries.

## Feature 3: Rule Templates

Pre-built rule sets by project type. "Templates" button next to "Add Rule" opens a sheet.

**Template Categories:**
- Swift/Xcode: approve Read/Glob/Grep, approve xcodebuild/xcodegen, deny rm -rf, sandbox writes outside project
- Node.js: approve npm test/npm run, deny npm publish, ask on npm install
- Python: approve pytest/pip list, deny pip install --user, sandbox virtualenv writes
- General Safety: deny credential access, deny sudo, deny force-push, ask on deletes

Each template shows name, description, rule count, preview. User can "Apply All" or cherry-pick. Applied rules become regular editable PolicyRules.

**Files:** `RuleTemplateSheet.swift` (new view), `RuleTemplateProvider.swift` (new service with static template definitions).

## Feature 4: Rule Conflict Detection

When saving a rule, PolicyEngine checks for overlapping rules with different actions.

- `PolicyEngine.detectConflicts(for:)` returns conflicting rules
- Conflict = overlapping tool/command/path patterns with different actions
- Inline warning banner in PolicyRuleEditor: "Conflicts with 'Deny sudo' (priority 100). Higher priority wins."
- Non-blocking — informational only
- Warning icon on rules in the rules list that have conflicts

## Feature 5: Overnight Mode UI

New "Settings" segment in the Autopilot segmented control:

- Enable/disable toggle for overnight restrictions
- Time window picker (start/end time, e.g., 10 PM - 7 AM) using DatePicker `.hourAndMinute`
- Per-project overrides with toggles
- Restriction summary (read-only) of what overnight mode enforces
- Wire time-window logic into PolicyEngine (currently just a Bool)

**New KeychainHelper keys:** `overnightStartHour`, `overnightEndHour`, `overnightExcludedProjects` (JSON array of project IDs).

## Feature 6: Trust Pattern Analytics

Extends existing Trust Patterns section:

- Graduation history: patterns that recently reached auto-approve, with graduation date
- Approval velocity: sparkline per pattern showing convergence rate
- Bulk actions: "Reset All" and "Export Patterns" buttons
- Import patterns: load from JSON file for cross-machine transfer
- Stats row: "12 total, 8 auto-approved, 4 learning" summary

**New fields on TrustPattern:** `graduatedAt: Date?`, `approvalHistory: Data?` (JSON array of approval timestamps).

## Architecture

### View Structure (after Phase 2)

```
AutopilotView
  |-- statusBar (existing)
  |-- Segmented Picker: [Rules, Patterns, Analytics, Settings]
  |-- Rules segment:
  |     |-- policyRulesSection (existing, + conflict warnings)
  |     |-- "Templates" button -> RuleTemplateSheet
  |     |-- "Add Rule" button -> PolicyRuleEditor (existing, + conflict detection)
  |-- Patterns segment:
  |     |-- trustPatternStatsRow (new)
  |     |-- trustPatternsSection (existing, + sparklines)
  |     |-- graduationHistory (new)
  |     |-- bulk action buttons (new)
  |-- Analytics segment:
  |     |-- AutopilotAnalyticsView (new)
  |-- Settings segment:
  |     |-- OvernightModeSettings (new)
  |-- auditLogSection (always visible at bottom, + tap -> AuditDetailSheet)
```

### New Files

- `Gus/Views/Components/AuditDetailSheet.swift`
- `Gus/Views/Components/AutopilotAnalyticsView.swift`
- `Gus/Views/Components/RuleTemplateSheet.swift`
- `Gus/Views/Components/OvernightModeSettings.swift`
- `Gus/Services/RuleTemplateProvider.swift`
- `Gus/Services/PolicyMetricsService.swift`
- `Gus/Models/PolicyMetrics.swift`
- `GusTests/PolicyMetricsTests.swift`
- `GusTests/RuleTemplateTests.swift`
- `GusTests/RuleConflictTests.swift`

### Modified Files

- `Gus/Views/MainWindow/AutopilotView.swift` — segmented control, wire new sections
- `Gus/Views/Components/AuditLogView.swift` — tap handler for detail sheet
- `Gus/ViewModels/AutopilotViewModel.swift` — metrics, templates, conflict detection, overnight settings, trust analytics
- `Gus/Services/PolicyEngine.swift` — detectConflicts(), overnight time-window logic
- `Gus/Models/TrustPattern.swift` — graduatedAt, approvalHistory fields
- `Gus/GusApp.swift` — add PolicyMetrics to schema

## Testing

Each feature gets targeted tests:
- PolicyMetricsTests: daily aggregation, date ranges, trend computation, risk distribution
- RuleTemplateTests: template loading, apply all, cherry-pick, applied rules are editable
- RuleConflictTests: overlapping patterns detected, non-overlapping returns empty, same-action not flagged
- Existing AutopilotViewModelTests extended for new functionality

## Verification

After each implementation phase:
1. `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build`
2. `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS'` — all tests pass
