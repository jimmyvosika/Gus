# Autopilot Phase 2 Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Enhance the Autopilot UI with audit detail modal, full analytics dashboard, rule templates, conflict detection, overnight mode settings, and trust pattern analytics.

**Architecture:** Extend existing AutopilotView with a segmented picker (Rules / Patterns / Analytics / Settings). Add new SwiftUI views as components, a PolicyMetrics SwiftData model for daily aggregation, and a PolicyMetricsService + RuleTemplateProvider service layer. All new views slot into the existing AutopilotView/AutopilotViewModel structure.

**Tech Stack:** SwiftUI, SwiftData, Swift Charts, Swift 6 strict concurrency, XcodeGen

---

## Build & Test Commands

Throughout this plan, use these commands:

```bash
# Regenerate project (required after adding new files)
xcodegen generate

# Build
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -20

# Test
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -20
```

Working directory: The worktree created for this feature (`.worktrees/<branch-name>/`).

---

### Task 1: PolicyMetrics Model

**Files:**
- Create: `Gus/Models/PolicyMetrics.swift`

**Step 1: Create the model**

```swift
import Foundation
import SwiftData

@Model
final class PolicyMetrics {
    var id: UUID = UUID()
    var date: Date = Date()
    var accountID: UUID? = nil

    var totalApproved: Int = 0
    var totalDenied: Int = 0
    var totalAsked: Int = 0

    /// JSON: {"low": 10, "medium": 5, "high": 2, "critical": 0}
    var byRiskData: Data? = nil

    /// JSON: {"claude-code": 12, "desktop-commander": 5}
    var byAgentData: Data? = nil

    var avgRiskScore: Double = 0.0

    // MARK: - Computed

    var totalDecisions: Int { totalApproved + totalDenied + totalAsked }

    var approvalRate: Double {
        guard totalDecisions > 0 else { return 0 }
        return Double(totalApproved) / Double(totalDecisions) * 100
    }

    var byRisk: [String: Int] {
        get {
            guard let data = byRiskData else { return [:] }
            return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        }
        set {
            byRiskData = try? JSONEncoder().encode(newValue)
        }
    }

    var byAgent: [String: Int] {
        get {
            guard let data = byAgentData else { return [:] }
            return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        }
        set {
            byAgentData = try? JSONEncoder().encode(newValue)
        }
    }
}
```

**Step 2: Add to GusApp schema**

In `Gus/GusApp.swift`, add `PolicyMetrics.self` to the `schema` array (after `TrustPattern.self`).

**Step 3: Regenerate and build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

**Step 4: Commit**

```bash
git add Gus/Models/PolicyMetrics.swift Gus/GusApp.swift
git commit -m "feat: add PolicyMetrics model for daily aggregation"
```

---

### Task 2: PolicyMetricsService

**Files:**
- Create: `Gus/Services/PolicyMetricsService.swift`
- Create: `GusTests/PolicyMetricsTests.swift`

**Step 1: Create the service**

```swift
import Foundation
import SwiftData

struct PolicyMetricsService {

    /// Compute daily metrics from audit entries for a given date.
    static func computeDailyMetrics(for date: Date, modelContext: ModelContext) -> PolicyMetrics {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!

        let descriptor = FetchDescriptor<PolicyAuditEntry>(
            predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end }
        )
        let entries = (try? modelContext.fetch(descriptor)) ?? []

        let metrics = PolicyMetrics()
        metrics.date = start

        var riskCounts: [String: Int] = [:]
        var agentCounts: [String: Int] = [:]
        var riskSum = 0.0

        for entry in entries {
            switch entry.decision {
            case .approved: metrics.totalApproved += 1
            case .denied: metrics.totalDenied += 1
            case .asked: metrics.totalAsked += 1
            }

            riskCounts[entry.riskLevelRaw, default: 0] += 1
            agentCounts[entry.agentRaw, default: 0] += 1
            riskSum += Double(entry.riskLevel.sortOrder)
        }

        metrics.byRisk = riskCounts
        metrics.byAgent = agentCounts
        metrics.avgRiskScore = entries.isEmpty ? 0 : riskSum / Double(entries.count)

        return metrics
    }

    /// Fetch metrics for a date range.
    static func metrics(from start: Date, to end: Date, modelContext: ModelContext) -> [PolicyMetrics] {
        let descriptor = FetchDescriptor<PolicyMetrics>(
            predicate: #Predicate { $0.date >= start && $0.date <= end },
            sortBy: [SortDescriptor(\PolicyMetrics.date)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Decision trend: total approved/denied/asked per day for the last N days.
    static func decisionTrend(days: Int, modelContext: ModelContext) -> [PolicyMetrics] {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -days, to: end)!
        return metrics(from: start, to: end, modelContext: modelContext)
    }

    /// Risk distribution across all entries in a date range.
    static func riskDistribution(from start: Date, to end: Date, modelContext: ModelContext) -> [String: Int] {
        let allMetrics = metrics(from: start, to: end, modelContext: modelContext)
        var combined: [String: Int] = [:]
        for m in allMetrics {
            for (key, val) in m.byRisk {
                combined[key, default: 0] += val
            }
        }
        return combined
    }

    /// Agent activity across all entries in a date range.
    static func agentActivity(from start: Date, to end: Date, modelContext: ModelContext) -> [String: Int] {
        let allMetrics = metrics(from: start, to: end, modelContext: modelContext)
        var combined: [String: Int] = [:]
        for m in allMetrics {
            for (key, val) in m.byAgent {
                combined[key, default: 0] += val
            }
        }
        return combined
    }
}
```

**Step 2: Create tests**

```swift
import XCTest
import SwiftData
@testable import Gus

final class PolicyMetricsTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for:
            PolicyMetrics.self, PolicyAuditEntry.self, PolicyRule.self,
            TrustPattern.self, Project.self, ProjectRules.self,
            configurations: config
        )
        return ModelContext(container)
    }

    func testMetricsModelDefaults() {
        let m = PolicyMetrics()
        XCTAssertEqual(m.totalApproved, 0)
        XCTAssertEqual(m.totalDenied, 0)
        XCTAssertEqual(m.totalAsked, 0)
        XCTAssertEqual(m.totalDecisions, 0)
        XCTAssertEqual(m.approvalRate, 0)
    }

    func testApprovalRateComputation() {
        let m = PolicyMetrics()
        m.totalApproved = 7
        m.totalDenied = 2
        m.totalAsked = 1
        XCTAssertEqual(m.totalDecisions, 10)
        XCTAssertEqual(m.approvalRate, 70.0)
    }

    func testByRiskRoundTrip() {
        let m = PolicyMetrics()
        m.byRisk = ["low": 5, "medium": 3, "high": 1, "critical": 0]
        XCTAssertEqual(m.byRisk["low"], 5)
        XCTAssertEqual(m.byRisk["medium"], 3)
    }

    func testByAgentRoundTrip() {
        let m = PolicyMetrics()
        m.byAgent = ["claude-code": 10, "desktop-commander": 5]
        XCTAssertEqual(m.byAgent["claude-code"], 10)
    }

    func testComputeDailyMetrics() throws {
        let ctx = try makeContext()

        // Create audit entries for today
        let e1 = PolicyAuditEntry(agent: .claudeCode, tool: "Read", riskLevel: .low, decision: .approved)
        let e2 = PolicyAuditEntry(agent: .claudeCode, tool: "Write", riskLevel: .medium, decision: .asked)
        let e3 = PolicyAuditEntry(agent: .desktopCommander, tool: "Bash", riskLevel: .high, decision: .denied)
        ctx.insert(e1)
        ctx.insert(e2)
        ctx.insert(e3)
        try ctx.save()

        let metrics = PolicyMetricsService.computeDailyMetrics(for: Date(), modelContext: ctx)
        XCTAssertEqual(metrics.totalApproved, 1)
        XCTAssertEqual(metrics.totalDenied, 1)
        XCTAssertEqual(metrics.totalAsked, 1)
        XCTAssertEqual(metrics.byRisk["low"], 1)
        XCTAssertEqual(metrics.byRisk["medium"], 1)
        XCTAssertEqual(metrics.byRisk["high"], 1)
        XCTAssertEqual(metrics.byAgent["claude-code"], 2)
        XCTAssertEqual(metrics.byAgent["desktop-commander"], 1)
    }

    func testMetricsDateRange() throws {
        let ctx = try makeContext()
        let m1 = PolicyMetrics()
        m1.date = Calendar.current.date(byAdding: .day, value: -2, to: Date())!
        m1.totalApproved = 5
        let m2 = PolicyMetrics()
        m2.date = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        m2.totalApproved = 10
        ctx.insert(m1)
        ctx.insert(m2)
        try ctx.save()

        let start = Calendar.current.date(byAdding: .day, value: -3, to: Date())!
        let results = PolicyMetricsService.metrics(from: start, to: Date(), modelContext: ctx)
        XCTAssertEqual(results.count, 2)
    }

    func testRiskDistributionAcrossDays() throws {
        let ctx = try makeContext()
        let m1 = PolicyMetrics()
        m1.date = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        m1.byRisk = ["low": 3, "high": 1]
        let m2 = PolicyMetrics()
        m2.date = Date()
        m2.byRisk = ["low": 2, "medium": 4]
        ctx.insert(m1)
        ctx.insert(m2)
        try ctx.save()

        let start = Calendar.current.date(byAdding: .day, value: -2, to: Date())!
        let dist = PolicyMetricsService.riskDistribution(from: start, to: Date(), modelContext: ctx)
        XCTAssertEqual(dist["low"], 5)
        XCTAssertEqual(dist["medium"], 4)
        XCTAssertEqual(dist["high"], 1)
    }
}
```

**Step 3: Regenerate, build, and test**

Run: `xcodegen generate && xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All tests pass

**Step 4: Commit**

```bash
git add Gus/Services/PolicyMetricsService.swift GusTests/PolicyMetricsTests.swift
git commit -m "feat: add PolicyMetricsService with daily aggregation and tests"
```

---

### Task 3: TrustPattern Model Extensions

**Files:**
- Modify: `Gus/Models/TrustPattern.swift`

**Step 1: Add new fields**

Add these properties to `TrustPattern` (after `createdAt`):

```swift
    /// When this pattern first graduated to auto-approved
    var graduatedAt: Date? = nil

    /// JSON array of approval timestamps for velocity tracking
    var approvalHistoryData: Data? = nil

    // MARK: - Approval History

    var approvalHistory: [Date] {
        get {
            guard let data = approvalHistoryData else { return [] }
            return (try? JSONDecoder().decode([Date].self, from: data)) ?? []
        }
        set {
            approvalHistoryData = try? JSONEncoder().encode(newValue)
        }
    }
```

**Step 2: Update recordApproval() to track history**

Replace the existing `recordApproval()` method:

```swift
    func recordApproval() {
        approvalCount += 1
        lastApprovedAt = Date()
        var history = approvalHistory
        history.append(Date())
        approvalHistory = history
        if approvalCount >= autoApproveThreshold && !isAutoApproved {
            isAutoApproved = true
            graduatedAt = Date()
        }
    }
```

**Step 3: Build and test**

Run: `xcodegen generate && xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All existing tests pass (new fields have defaults, lightweight migration safe)

**Step 4: Commit**

```bash
git add Gus/Models/TrustPattern.swift
git commit -m "feat: add graduatedAt and approvalHistory to TrustPattern"
```

---

### Task 4: Rule Conflict Detection

**Files:**
- Modify: `Gus/Services/PolicyEngine.swift`
- Create: `GusTests/RuleConflictTests.swift`

**Step 1: Add detectConflicts to PolicyEngine**

Add this method to PolicyEngine (after `allTrustPatterns()`):

```swift
    // MARK: - Conflict Detection

    /// Detect rules that overlap with the given rule (same patterns could match same tool call)
    /// but have different actions.
    func detectConflicts(for rule: PolicyRule) -> [PolicyRule] {
        let allRules = allRules().filter { $0.id != rule.id && $0.isEnabled }
        var conflicts: [PolicyRule] = []

        for other in allRules {
            // Same action = not a conflict
            if other.action == rule.action { continue }

            // Check tool pattern overlap
            let toolOverlap = patternsOverlap(rule.toolPattern, other.toolPattern)
            guard toolOverlap else { continue }

            // Check command pattern overlap (both empty = overlap, one empty = overlap with wildcard)
            let cmdOverlap = rule.commandPattern.isEmpty || other.commandPattern.isEmpty ||
                rule.commandPattern == other.commandPattern
            guard cmdOverlap else { continue }

            // Check path pattern overlap
            let pathOverlap = rule.pathPattern.isEmpty || other.pathPattern.isEmpty ||
                rule.pathPattern == other.pathPattern
            guard pathOverlap else { continue }

            // Agent overlap
            let agentOverlap = rule.agent == .any || other.agent == .any || rule.agent == other.agent
            guard agentOverlap else { continue }

            conflicts.append(other)
        }

        return conflicts
    }

    /// Check if two glob patterns could match the same string.
    private func patternsOverlap(_ a: String, _ b: String) -> Bool {
        if a == "*" || b == "*" { return true }
        if a == b { return true }
        // Check if either pattern contains the other's literal parts
        let aParts = Set(a.components(separatedBy: "|"))
        let bParts = Set(b.components(separatedBy: "|"))
        return !aParts.isDisjoint(with: bParts)
    }
```

**Step 2: Create tests**

```swift
import XCTest
import SwiftData
@testable import Gus

final class RuleConflictTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for:
            PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
            PolicyMetrics.self, Project.self, ProjectRules.self,
            configurations: config
        )
        return ModelContext(container)
    }

    func testNoConflictsWhenSameAction() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Rule A", toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Rule B", toolPattern: "Bash", action: .approve, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertTrue(conflicts.isEmpty, "Same action should not be a conflict")
    }

    func testConflictDetectedDifferentActions() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow Bash", toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Bash", toolPattern: "Bash", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.name, "Deny Bash")
    }

    func testWildcardConflictsWithSpecific() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow all", toolPattern: "*", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Write", toolPattern: "Write", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertEqual(conflicts.count, 1)
    }

    func testNoConflictDifferentAgents() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow Claude Bash", agent: .claudeCode, toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny DC Bash", agent: .desktopCommander, toolPattern: "Bash", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertTrue(conflicts.isEmpty, "Different agents should not conflict")
    }

    func testDisabledRulesNotConsidered() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow Bash", toolPattern: "Bash", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Bash", toolPattern: "Bash", action: .deny, priority: 20)
        r2.isEnabled = false
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertTrue(conflicts.isEmpty, "Disabled rules should not be considered")
    }

    func testPipePatternOverlap() throws {
        let ctx = try makeContext()
        let engine = PolicyEngine(modelContext: ctx)

        let r1 = PolicyRule(name: "Allow reads", toolPattern: "Read|Glob|Grep", action: .approve, priority: 10)
        let r2 = PolicyRule(name: "Deny Glob", toolPattern: "Glob", action: .deny, priority: 20)
        ctx.insert(r1)
        ctx.insert(r2)
        try ctx.save()

        let conflicts = engine.detectConflicts(for: r1)
        XCTAssertEqual(conflicts.count, 1)
    }
}
```

**Step 3: Regenerate, build, and test**

Run: `xcodegen generate && xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All tests pass

**Step 4: Commit**

```bash
git add Gus/Services/PolicyEngine.swift GusTests/RuleConflictTests.swift
git commit -m "feat: add rule conflict detection to PolicyEngine with tests"
```

---

### Task 5: RuleTemplateProvider Service

**Files:**
- Create: `Gus/Services/RuleTemplateProvider.swift`
- Create: `GusTests/RuleTemplateTests.swift`

**Step 1: Create the template provider**

```swift
import Foundation

struct RuleTemplate: Identifiable {
    let id = UUID()
    let name: String
    let description: String
    let rules: [RuleTemplateDef]
}

struct RuleTemplateDef: Identifiable {
    let id = UUID()
    let name: String
    let toolPattern: String
    let commandPattern: String
    let pathPattern: String
    let riskLevel: RiskLevel
    let action: PolicyAction
    let priority: Int
}

struct RuleTemplateProvider {
    static let templates: [RuleTemplate] = [
        RuleTemplate(
            name: "Swift / Xcode",
            description: "Rules for Swift and Xcode projects",
            rules: [
                RuleTemplateDef(name: "Allow reads", toolPattern: "Read|Glob|Grep|LS", commandPattern: "", pathPattern: "", riskLevel: .low, action: .approve, priority: 100),
                RuleTemplateDef(name: "Allow xcodebuild/xcodegen", toolPattern: "Bash", commandPattern: "^(xcodebuild|xcodegen)", pathPattern: "", riskLevel: .low, action: .approve, priority: 90),
                RuleTemplateDef(name: "Allow swift build/test", toolPattern: "Bash", commandPattern: "^swift (build|test|package)", pathPattern: "", riskLevel: .low, action: .approve, priority: 85),
                RuleTemplateDef(name: "Deny rm -rf", toolPattern: "Bash", commandPattern: "rm -rf", pathPattern: "", riskLevel: .high, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
            ]
        ),
        RuleTemplate(
            name: "Node.js",
            description: "Rules for Node.js and npm projects",
            rules: [
                RuleTemplateDef(name: "Allow reads", toolPattern: "Read|Glob|Grep|LS", commandPattern: "", pathPattern: "", riskLevel: .low, action: .approve, priority: 100),
                RuleTemplateDef(name: "Allow npm test/build/lint", toolPattern: "Bash", commandPattern: "^npm (test|run test|run build|run lint)", pathPattern: "", riskLevel: .low, action: .approve, priority: 90),
                RuleTemplateDef(name: "Ask on npm install", toolPattern: "Bash", commandPattern: "^npm install", pathPattern: "", riskLevel: .medium, action: .ask, priority: 70),
                RuleTemplateDef(name: "Deny npm publish", toolPattern: "Bash", commandPattern: "^npm publish", pathPattern: "", riskLevel: .high, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
            ]
        ),
        RuleTemplate(
            name: "Python",
            description: "Rules for Python projects",
            rules: [
                RuleTemplateDef(name: "Allow reads", toolPattern: "Read|Glob|Grep|LS", commandPattern: "", pathPattern: "", riskLevel: .low, action: .approve, priority: 100),
                RuleTemplateDef(name: "Allow pytest", toolPattern: "Bash", commandPattern: "^(pytest|python -m pytest)", pathPattern: "", riskLevel: .low, action: .approve, priority: 90),
                RuleTemplateDef(name: "Allow pip list/show", toolPattern: "Bash", commandPattern: "^pip (list|show|freeze)", pathPattern: "", riskLevel: .low, action: .approve, priority: 85),
                RuleTemplateDef(name: "Ask on pip install", toolPattern: "Bash", commandPattern: "^pip install", pathPattern: "", riskLevel: .medium, action: .ask, priority: 70),
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
            ]
        ),
        RuleTemplate(
            name: "General Safety",
            description: "Universal safety rules for any project",
            rules: [
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny sudo", toolPattern: "Bash", commandPattern: "^sudo", pathPattern: "", riskLevel: .critical, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny force-push", toolPattern: "Bash", commandPattern: "git push (--force|-f)", pathPattern: "", riskLevel: .high, action: .deny, priority: 190),
                RuleTemplateDef(name: "Ask on all deletes", toolPattern: "Bash", commandPattern: "^rm ", pathPattern: "", riskLevel: .medium, action: .ask, priority: 80),
            ]
        ),
    ]
}
```

**Step 2: Create tests**

```swift
import XCTest
@testable import Gus

final class RuleTemplateTests: XCTestCase {

    func testTemplatesNotEmpty() {
        XCTAssertFalse(RuleTemplateProvider.templates.isEmpty)
    }

    func testEachTemplateHasRules() {
        for template in RuleTemplateProvider.templates {
            XCTAssertFalse(template.rules.isEmpty, "\(template.name) should have rules")
            XCTAssertFalse(template.name.isEmpty)
            XCTAssertFalse(template.description.isEmpty)
        }
    }

    func testSwiftTemplateContents() {
        let swift = RuleTemplateProvider.templates.first { $0.name == "Swift / Xcode" }
        XCTAssertNotNil(swift)
        XCTAssertTrue(swift!.rules.count >= 4)
        XCTAssertTrue(swift!.rules.contains { $0.name == "Allow xcodebuild/xcodegen" })
    }

    func testGeneralSafetyTemplateContents() {
        let safety = RuleTemplateProvider.templates.first { $0.name == "General Safety" }
        XCTAssertNotNil(safety)
        XCTAssertTrue(safety!.rules.contains { $0.name == "Deny sudo" })
        XCTAssertTrue(safety!.rules.contains { $0.name == "Deny force-push" })
    }

    func testAllRulesHaveValidPriority() {
        for template in RuleTemplateProvider.templates {
            for rule in template.rules {
                XCTAssertGreaterThanOrEqual(rule.priority, 0)
                XCTAssertLessThanOrEqual(rule.priority, 200)
            }
        }
    }
}
```

**Step 3: Regenerate, build, and test**

Run: `xcodegen generate && xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All tests pass

**Step 4: Commit**

```bash
git add Gus/Services/RuleTemplateProvider.swift GusTests/RuleTemplateTests.swift
git commit -m "feat: add RuleTemplateProvider with Swift/Node/Python/Safety templates"
```

---

### Task 6: AutopilotViewModel Extensions

**Files:**
- Modify: `Gus/ViewModels/AutopilotViewModel.swift`

**Step 1: Add new properties and methods**

Add these to `AutopilotViewModel`:

```swift
    // New data
    private(set) var policyMetrics: [PolicyMetrics] = []

    // Segmented control
    var selectedSegment: AutopilotSegment = .rules

    // Overnight settings
    var overnightEnabled: Bool = false
    var overnightStartHour: Int = 22
    var overnightEndHour: Int = 7

    // Audit detail
    var selectedAuditEntry: PolicyAuditEntry? = nil
    var showingAuditDetail: Bool = false

    // Template sheet
    var showingTemplates: Bool = false
```

Add this enum at file scope (above the class):

```swift
enum AutopilotSegment: String, CaseIterable {
    case rules = "Rules"
    case patterns = "Patterns"
    case analytics = "Analytics"
    case settings = "Settings"
}
```

Add these methods:

```swift
    // MARK: - Metrics

    func refreshMetrics() {
        let calendar = Calendar.current
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -30, to: end)!
        policyMetrics = PolicyMetricsService.metrics(from: start, to: end, modelContext: modelContext)
    }

    var todayMetrics: PolicyMetrics? {
        let today = Calendar.current.startOfDay(for: Date())
        return policyMetrics.first { Calendar.current.isDate($0.date, inSameDayAs: today) }
    }

    var weekApprovalRate: Double {
        let weekMetrics = policyMetrics.suffix(7)
        let total = weekMetrics.reduce(0) { $0 + $1.totalDecisions }
        let approved = weekMetrics.reduce(0) { $0 + $1.totalApproved }
        guard total > 0 else { return 0 }
        return Double(approved) / Double(total) * 100
    }

    // MARK: - Templates

    func applyTemplate(_ template: RuleTemplate) {
        for def in template.rules {
            createRule(
                name: def.name,
                toolPattern: def.toolPattern,
                commandPattern: def.commandPattern,
                pathPattern: def.pathPattern,
                riskLevel: def.riskLevel,
                action: def.action,
                priority: def.priority
            )
        }
    }

    func applyTemplateRule(_ def: RuleTemplateDef) {
        createRule(
            name: def.name,
            toolPattern: def.toolPattern,
            commandPattern: def.commandPattern,
            pathPattern: def.pathPattern,
            riskLevel: def.riskLevel,
            action: def.action,
            priority: def.priority
        )
    }

    // MARK: - Conflicts

    func conflictsFor(_ rule: PolicyRule) -> [PolicyRule] {
        policyEngine.detectConflicts(for: rule)
    }

    // MARK: - Trust Pattern Analytics

    var graduatedPatterns: [TrustPattern] {
        trustPatterns.filter { $0.isAutoApproved }.sorted { ($0.graduatedAt ?? .distantPast) > ($1.graduatedAt ?? .distantPast) }
    }

    var learningPatterns: [TrustPattern] {
        trustPatterns.filter { !$0.isAutoApproved }
    }

    var trustPatternSummary: String {
        let total = trustPatterns.count
        let graduated = trustPatterns.filter(\.isAutoApproved).count
        let learning = total - graduated
        return "\(total) total, \(graduated) auto-approved, \(learning) learning"
    }

    func exportTrustPatterns() -> Data? {
        let exportable = trustPatterns.map { p in
            [
                "toolSignature": p.toolSignature,
                "agent": p.agentRaw,
                "approvalCount": "\(p.approvalCount)",
                "threshold": "\(p.autoApproveThreshold)",
                "isAutoApproved": "\(p.isAutoApproved)"
            ]
        }
        return try? JSONSerialization.data(withJSONObject: exportable, options: .prettyPrinted)
    }

    func resetAllTrustPatterns() {
        for pattern in trustPatterns {
            pattern.approvalCount = 0
            pattern.isAutoApproved = false
            pattern.graduatedAt = nil
            pattern.approvalHistoryData = nil
        }
        try? modelContext.save()
        refresh()
    }

    // MARK: - Overnight

    func loadOvernightSettings() {
        overnightEnabled = policyEngine.isOvernightMode
        if let startStr = KeychainHelper.load(key: .overnightStartHour), let h = Int(startStr) {
            overnightStartHour = h
        }
        if let endStr = KeychainHelper.load(key: .overnightEndHour), let h = Int(endStr) {
            overnightEndHour = h
        }
    }

    func saveOvernightSettings() {
        policyEngine.isOvernightMode = overnightEnabled
        KeychainHelper.save(key: .overnightStartHour, value: "\(overnightStartHour)")
        KeychainHelper.save(key: .overnightEndHour, value: "\(overnightEndHour)")
    }
```

Update `refresh()` to also refresh metrics:

```swift
    func refresh() {
        rules = policyEngine.allRules()
        auditEntries = policyEngine.recentAuditEntries(limit: 200)
        trustPatterns = policyEngine.allTrustPatterns()
        refreshMetrics()
        loadOvernightSettings()
    }
```

**Step 2: Add KeychainHelper keys**

In `Gus/Utilities/KeychainHelper.swift`, add to the `Key` enum:

```swift
case overnightStartHour
case overnightEndHour
```

**Step 3: Build and test**

Run: `xcodegen generate && xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All tests pass

**Step 4: Commit**

```bash
git add Gus/ViewModels/AutopilotViewModel.swift Gus/Utilities/KeychainHelper.swift
git commit -m "feat: extend AutopilotViewModel with metrics, templates, conflicts, overnight settings"
```

---

### Task 7: AuditDetailSheet View

**Files:**
- Create: `Gus/Views/Components/AuditDetailSheet.swift`
- Modify: `Gus/Views/Components/AuditLogView.swift`

**Step 1: Create the detail sheet**

```swift
import SwiftUI

struct AuditDetailSheet: View {
    let entry: PolicyAuditEntry
    let viewModel: AutopilotViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Text("Audit Entry Detail")
                    .font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            // Summary
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tool").font(.caption).foregroundStyle(.secondary)
                    Text(entry.tool).font(.body.monospaced().weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Agent").font(.caption).foregroundStyle(.secondary)
                    Text(entry.agent.label).font(.body)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Risk").font(.caption).foregroundStyle(.secondary)
                    Text(entry.riskLevel.label)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color(hex: entry.riskLevel.color))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Decision").font(.caption).foregroundStyle(.secondary)
                    Label(entry.decision.label, systemImage: entry.decision.icon)
                        .font(.body)
                }
                Spacer()
            }

            // Matched Rule
            if let ruleID = entry.ruleID {
                let matchedRule = viewModel.rules.first { $0.id == ruleID }
                EditorSection("Matched Rule") {
                    if let rule = matchedRule {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.name).font(.body.weight(.medium))
                            Text("Pattern: \(rule.toolPattern)").font(.caption.monospaced())
                            if !rule.commandPattern.isEmpty {
                                Text("Command: \(rule.commandPattern)").font(.caption.monospaced())
                            }
                            Text("Action: \(rule.action.label)").font(.caption)
                        }
                    } else {
                        Text("Rule \(ruleID.uuidString.prefix(8))... (deleted)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                EditorSection("Matched Rule") {
                    Text("Default risk-based decision (\(entry.riskLevel.label) risk)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            // Full Arguments
            EditorSection("Arguments") {
                if let data = entry.fullArgumentsData,
                   let json = try? JSONSerialization.jsonObject(with: data),
                   let pretty = try? JSONSerialization.data(withJSONObject: json, options: .prettyPrinted),
                   let str = String(data: pretty, encoding: .utf8) {
                    ScrollView {
                        Text(str)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200)
                } else {
                    Text(entry.argumentsSummary.isEmpty ? "No arguments" : entry.argumentsSummary)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Actions
            HStack {
                Button("Create Rule from This") {
                    createRuleFromEntry()
                    dismiss()
                }

                Spacer()

                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 550, minHeight: 400)
    }

    private func createRuleFromEntry() {
        viewModel.editingRule = nil
        // Pre-populate will happen via the tool/command from entry
        let command = extractCommand()
        viewModel.createRule(
            name: "Rule from \(entry.tool)",
            toolPattern: entry.tool,
            commandPattern: command,
            riskLevel: entry.riskLevel,
            action: .ask,
            priority: 50
        )
    }

    private func extractCommand() -> String {
        guard let data = entry.fullArgumentsData,
              let args = try? JSONDecoder().decode([String: String].self, from: data) else { return "" }
        return args["command"] ?? ""
    }
}
```

**Step 2: Modify AuditLogView to add tap handler**

Replace the `ForEach` in `AuditLogView.body` to accept an `onSelect` closure. Change the struct:

```swift
struct AuditLogView: View {
    let entries: [PolicyAuditEntry]
    var onSelect: ((PolicyAuditEntry) -> Void)? = nil
```

Wrap `auditRow(entry)` in a Button:

```swift
ForEach(entries, id: \.id) { entry in
    Button {
        onSelect?(entry)
    } label: {
        auditRow(entry)
    }
    .buttonStyle(.plain)
}
```

**Step 3: Build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

**Step 4: Commit**

```bash
git add Gus/Views/Components/AuditDetailSheet.swift Gus/Views/Components/AuditLogView.swift
git commit -m "feat: add AuditDetailSheet with full arguments, matched rule, and create-rule action"
```

---

### Task 8: RuleTemplateSheet View

**Files:**
- Create: `Gus/Views/Components/RuleTemplateSheet.swift`

**Step 1: Create the view**

```swift
import SwiftUI

struct RuleTemplateSheet: View {
    let viewModel: AutopilotViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTemplate: RuleTemplate?
    @State private var selectedRuleIDs: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Rule Templates")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            if let template = selectedTemplate {
                templateDetail(template)
            } else {
                templateList
            }

            Divider()

            HStack {
                if selectedTemplate != nil {
                    Button("Back") { selectedTemplate = nil; selectedRuleIDs = [] }
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .frame(width: 500, height: 450)
    }

    private var templateList: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(RuleTemplateProvider.templates) { template in
                    Button {
                        selectedTemplate = template
                        selectedRuleIDs = Set(template.rules.map(\.id))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name)
                                    .font(.body.weight(.medium))
                                Text(template.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(template.rules.count) rules")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.03))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
    }

    private func templateDetail(_ template: RuleTemplate) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(template.name)
                        .font(.title3.weight(.semibold))
                    Text(template.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 8)

                    ForEach(template.rules) { rule in
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(
                                get: { selectedRuleIDs.contains(rule.id) },
                                set: { isOn in
                                    if isOn { selectedRuleIDs.insert(rule.id) }
                                    else { selectedRuleIDs.remove(rule.id) }
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()

                            Text(rule.name)
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(rule.toolPattern)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)

                            Text(rule.action.label)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.1))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                    }
                }
                .padding(24)
            }

            Divider()

            HStack {
                Button("Select All") { selectedRuleIDs = Set(template.rules.map(\.id)) }
                    .font(.caption)
                Button("Select None") { selectedRuleIDs = [] }
                    .font(.caption)
                Spacer()
                Button("Apply \(selectedRuleIDs.count) Rules") {
                    let selected = template.rules.filter { selectedRuleIDs.contains($0.id) }
                    for rule in selected {
                        viewModel.applyTemplateRule(rule)
                    }
                    dismiss()
                }
                .disabled(selectedRuleIDs.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
    }
}
```

**Step 2: Build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

**Step 3: Commit**

```bash
git add Gus/Views/Components/RuleTemplateSheet.swift
git commit -m "feat: add RuleTemplateSheet with template browsing and cherry-pick apply"
```

---

### Task 9: AutopilotAnalyticsView

**Files:**
- Create: `Gus/Views/Components/AutopilotAnalyticsView.swift`

**Step 1: Create the analytics view**

```swift
import SwiftUI
import Charts

struct AutopilotAnalyticsView: View {
    @Bindable var viewModel: AutopilotViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            summaryCards
            decisionTrendChart
            HStack(alignment: .top, spacing: 16) {
                riskDistributionChart
                agentActivityChart
            }
            exportSection
        }
    }

    // MARK: - Summary Cards

    private var summaryCards: some View {
        HStack(spacing: 12) {
            MetricCard(
                title: "Today",
                value: "\(viewModel.todayMetrics?.totalDecisions ?? viewModel.policyEngine.decisionsToday)",
                subtitle: "decisions"
            )
            MetricCard(
                title: "Approval Rate",
                value: String(format: "%.0f%%", viewModel.weekApprovalRate),
                subtitle: "this week"
            )
            MetricCard(
                title: "Avg Risk",
                value: avgRiskLabel,
                subtitle: "last 30 days"
            )
            MetricCard(
                title: "Top Agent",
                value: topAgent,
                subtitle: "most active"
            )
        }
    }

    private var avgRiskLabel: String {
        let avg = viewModel.policyMetrics.isEmpty ? 0 :
            viewModel.policyMetrics.map(\.avgRiskScore).reduce(0, +) / Double(viewModel.policyMetrics.count)
        switch avg {
        case ..<0.5: return "Low"
        case ..<1.5: return "Med"
        case ..<2.5: return "High"
        default: return "Crit"
        }
    }

    private var topAgent: String {
        var counts: [String: Int] = [:]
        for m in viewModel.policyMetrics {
            for (agent, count) in m.byAgent { counts[agent, default: 0] += count }
        }
        let top = counts.max(by: { $0.value < $1.value })
        return (AgentType(rawValue: top?.key ?? "")?.label ?? "None").components(separatedBy: " ").first ?? "None"
    }

    // MARK: - Decision Trend

    private var decisionTrendChart: some View {
        EditorSection("Decision Trend (30 days)") {
            Chart {
                ForEach(viewModel.policyMetrics, id: \.id) { m in
                    LineMark(x: .value("Date", m.date), y: .value("Count", m.totalApproved))
                        .foregroundStyle(.green)
                    LineMark(x: .value("Date", m.date), y: .value("Count", m.totalDenied))
                        .foregroundStyle(.red)
                    LineMark(x: .value("Date", m.date), y: .value("Count", m.totalAsked))
                        .foregroundStyle(.orange)
                }
            }
            .chartForegroundStyleScale(["Approved": .green, "Denied": .red, "Asked": .orange])
            .frame(height: 180)
        }
    }

    // MARK: - Risk Distribution

    private var riskDistributionChart: some View {
        EditorSection("Risk Distribution") {
            let dist = aggregateRisk
            Chart(dist, id: \.0) { item in
                SectorMark(angle: .value("Count", item.1))
                    .foregroundStyle(Color(hex: (RiskLevel(rawValue: item.0) ?? .medium).color))
            }
            .frame(height: 160)
        }
    }

    private var aggregateRisk: [(String, Int)] {
        var combined: [String: Int] = [:]
        for m in viewModel.policyMetrics {
            for (k, v) in m.byRisk { combined[k, default: 0] += v }
        }
        return RiskLevel.allCases.compactMap { level in
            let count = combined[level.rawValue] ?? 0
            return count > 0 ? (level.rawValue, count) : nil
        }
    }

    // MARK: - Agent Activity

    private var agentActivityChart: some View {
        EditorSection("Agent Activity") {
            let activity = aggregateAgents
            Chart(activity, id: \.0) { item in
                BarMark(x: .value("Count", item.1), y: .value("Agent", item.0))
                    .foregroundStyle(.blue)
            }
            .frame(height: 160)
        }
    }

    private var aggregateAgents: [(String, Int)] {
        var combined: [String: Int] = [:]
        for m in viewModel.policyMetrics {
            for (k, v) in m.byAgent { combined[k, default: 0] += v }
        }
        return combined.map { (AgentType(rawValue: $0.key)?.label ?? $0.key, $0.value) }
            .sorted { $0.1 > $1.1 }
    }

    // MARK: - Export

    private var exportSection: some View {
        HStack {
            Spacer()
            Button("Export Audit CSV") {
                exportCSV()
            }
            .font(.caption)
        }
    }

    private func exportCSV() {
        let header = "timestamp,agent,tool,risk,decision,arguments\n"
        let rows = viewModel.auditEntries.map { e in
            "\(e.timestamp.ISO8601Format()),\(e.agentRaw),\(e.tool),\(e.riskLevelRaw),\(e.decisionRaw),\"\(e.argumentsSummary.replacingOccurrences(of: "\"", with: "\"\""))\""
        }.joined(separator: "\n")

        let csv = header + rows
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "autopilot-audit-\(Date().ISO8601Format().prefix(10)).csv"
        if panel.runModal() == .OK, let url = panel.url {
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - MetricCard

private struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(8)
    }
}
```

**Step 2: Build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

**Step 3: Commit**

```bash
git add Gus/Views/Components/AutopilotAnalyticsView.swift
git commit -m "feat: add AutopilotAnalyticsView with charts, summary cards, CSV export"
```

---

### Task 10: OvernightModeSettings View

**Files:**
- Create: `Gus/Views/Components/OvernightModeSettings.swift`

**Step 1: Create the view**

```swift
import SwiftUI

struct OvernightModeSettings: View {
    @Bindable var viewModel: AutopilotViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Enable toggle
            HStack {
                Toggle("Enable Overnight Restrictions", isOn: $viewModel.overnightEnabled)
                    .onChange(of: viewModel.overnightEnabled) { _, _ in
                        viewModel.saveOvernightSettings()
                    }
            }

            if viewModel.overnightEnabled {
                // Time window
                EditorSection("Restriction Window") {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Start Hour").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: $viewModel.overnightStartHour) {
                                ForEach(0..<24, id: \.self) { h in
                                    Text(formatHour(h)).tag(h)
                                }
                            }
                            .frame(width: 120)
                            .onChange(of: viewModel.overnightStartHour) { _, _ in
                                viewModel.saveOvernightSettings()
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("End Hour").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: $viewModel.overnightEndHour) {
                                ForEach(0..<24, id: \.self) { h in
                                    Text(formatHour(h)).tag(h)
                                }
                            }
                            .frame(width: 120)
                            .onChange(of: viewModel.overnightEndHour) { _, _ in
                                viewModel.saveOvernightSettings()
                            }
                        }
                    }
                }

                // Restriction summary
                EditorSection("What Overnight Mode Does") {
                    VStack(alignment: .leading, spacing: 6) {
                        restrictionRow("Only low-risk operations auto-approved", icon: "shield.fill", color: .green)
                        restrictionRow("Network writes blocked (curl POST, git push, npm publish)", icon: "network.slash", color: .red)
                        restrictionRow("Credential file access denied", icon: "lock.fill", color: .red)
                        restrictionRow("File writes restricted to project directories only", icon: "folder.fill", color: .orange)
                    }
                }
            }
        }
    }

    private func formatHour(_ hour: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h a"
        let date = Calendar.current.date(from: DateComponents(hour: hour)) ?? Date()
        return formatter.string(from: date)
    }

    private func restrictionRow(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
                .frame(width: 16)
            Text(text)
                .font(.caption)
        }
    }
}
```

**Step 2: Build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

**Step 3: Commit**

```bash
git add Gus/Views/Components/OvernightModeSettings.swift
git commit -m "feat: add OvernightModeSettings view with time window and restriction summary"
```

---

### Task 11: Wire Everything into AutopilotView

**Files:**
- Modify: `Gus/Views/MainWindow/AutopilotView.swift`
- Modify: `Gus/Views/MainWindow/PolicyRuleEditor.swift`

**Step 1: Rewrite AutopilotView body with segmented control**

Replace the `body` in AutopilotView with:

```swift
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusBar
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            // Segmented picker
            Picker("", selection: $viewModel.selectedSegment) {
                ForEach(AutopilotSegment.allCases, id: \.self) { seg in
                    Text(seg.rawValue).tag(seg)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch viewModel.selectedSegment {
                    case .rules:
                        policyRulesSection
                    case .patterns:
                        trustPatternStatsRow
                        trustPatternsSection
                        graduationHistorySection
                    case .analytics:
                        AutopilotAnalyticsView(viewModel: viewModel)
                    case .settings:
                        OvernightModeSettings(viewModel: viewModel)
                    }

                    // Audit log always visible
                    auditLogSection
                }
                .padding(16)
            }
        }
        .onAppear { viewModel.refresh() }
        .sheet(isPresented: $viewModel.showingAuditDetail) {
            if let entry = viewModel.selectedAuditEntry {
                AuditDetailSheet(entry: entry, viewModel: viewModel)
            }
        }
    }
```

**Step 2: Add trust pattern stats row and graduation history**

```swift
    private var trustPatternStatsRow: some View {
        HStack {
            Text(viewModel.trustPatternSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Reset All") { viewModel.resetAllTrustPatterns() }
                .font(.caption)
            Button("Export") { exportPatterns() }
                .font(.caption)
        }
    }

    private var graduationHistorySection: some View {
        EditorSection("Recently Graduated") {
            let graduated = viewModel.graduatedPatterns.prefix(10)
            if graduated.isEmpty {
                Text("No patterns have graduated yet.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(graduated, id: \.id) { pattern in
                        HStack {
                            Text(pattern.toolSignature)
                                .font(.caption.monospaced())
                            Text(pattern.agent.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let date = pattern.graduatedAt {
                                Text(date, style: .date)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Text("AUTO")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.15))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private func exportPatterns() {
        guard let data = viewModel.exportTrustPatterns() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "trust-patterns.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url)
        }
    }
```

**Step 3: Update policyRulesSection to include Templates button and conflict warnings**

In `policyRulesSection`, add the Templates button next to "Add Rule":

```swift
    private var policyRulesSection: some View {
        EditorSection("Policy Rules") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(RiskLevel.allCases, id: \.self) { risk in
                    let rulesForRisk = viewModel.rulesByRisk[risk] ?? []
                    if !rulesForRisk.isEmpty {
                        riskGroupHeader(risk)
                        ForEach(rulesForRisk, id: \.id) { rule in
                            ruleRow(rule)
                        }
                    }
                }

                if viewModel.rules.isEmpty {
                    Text("No rules configured. Use Templates or create a rule.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }

                HStack {
                    Button {
                        viewModel.showingTemplates = true
                    } label: {
                        Label("Templates", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .sheet(isPresented: $viewModel.showingTemplates) {
                        RuleTemplateSheet(viewModel: viewModel)
                    }

                    Button {
                        viewModel.editingRule = nil
                        viewModel.showingRuleEditor = true
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                            .font(.caption)
                    }
                    .sheet(isPresented: $viewModel.showingRuleEditor) {
                        PolicyRuleEditor(
                            viewModel: viewModel,
                            existingRule: viewModel.editingRule
                        )
                    }
                }
            }
        }
    }
```

**Step 4: Add conflict warning to ruleRow**

Update `ruleRow` to show a warning icon when conflicts exist:

```swift
    private func ruleRow(_ rule: PolicyRule) -> some View {
        let conflicts = viewModel.conflictsFor(rule)
        return HStack(spacing: 8) {
            // ... existing row content ...

            if !conflicts.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                    .help("Conflicts with: \(conflicts.map(\.name).joined(separator: ", "))")
            }

            // ... existing edit/delete buttons ...
        }
        // ... existing modifiers ...
    }
```

**Step 5: Update auditLogSection to wire onSelect**

```swift
    private var auditLogSection: some View {
        EditorSection("Audit Log") {
            VStack(alignment: .leading, spacing: 8) {
                // Existing filters ...

                AuditLogView(entries: viewModel.filteredAuditEntries) { entry in
                    viewModel.selectedAuditEntry = entry
                    viewModel.showingAuditDetail = true
                }
            }
        }
    }
```

**Step 6: Add conflict warning to PolicyRuleEditor**

In `PolicyRuleEditor.swift`, add a `@State private var conflicts: [PolicyRule] = []` property. After the Priority section, add:

```swift
    // Conflict warning
    if !conflicts.isEmpty {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Potential conflicts detected")
                    .font(.caption.weight(.medium))
                ForEach(conflicts, id: \.id) { c in
                    Text("• \(c.name) (\(c.action.label), priority \(c.priority))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.yellow.opacity(0.1))
        .cornerRadius(8)
    }
```

Add an `.onChange` to detect conflicts when patterns change:

```swift
    .onChange(of: toolPattern) { _, _ in checkConflicts() }
    .onChange(of: commandPattern) { _, _ in checkConflicts() }
    .onChange(of: action) { _, _ in checkConflicts() }
```

And the check method:

```swift
    private func checkConflicts() {
        let tempRule = existingRule ?? PolicyRule(name: name)
        tempRule.toolPattern = toolPattern
        tempRule.commandPattern = commandPattern
        tempRule.pathPattern = pathPattern
        tempRule.action = action
        tempRule.agent = agent
        conflicts = viewModel.policyEngine.detectConflicts(for: tempRule)
    }
```

**Step 7: Build and test**

Run: `xcodegen generate && xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -10`
Expected: All tests pass. Fix any compilation issues that arise from the view restructuring.

**Step 8: Commit**

```bash
git add Gus/Views/MainWindow/AutopilotView.swift Gus/Views/MainWindow/PolicyRuleEditor.swift
git commit -m "feat: wire segmented Autopilot UI with analytics, templates, conflicts, overnight settings"
```

---

### Task 12: Final Verification

**Step 1: Full test suite**

Run: `xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -15`
Expected: All tests pass (existing 432 + new ~20 = ~452+)

**Step 2: Verify no warnings**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep "warning:" | head -10`
Expected: No warnings (or only pre-existing ones)

**Step 3: Commit any final fixes, then mark complete**
