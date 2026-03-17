# Budget Enforcement (4E) Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per-personality monthly budget caps that pause agents when spending exceeds configured limits.

**Architecture:** New `PersonalityBudget` SwiftData model tracks monthly spend per personality. `BudgetEnforcementService` checks budgets before pipeline steps and records spend after. Dedicated `BudgetsSettingsPane` provides a table UI for configuring and monitoring budgets.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, macOS 15+, XcodeGen

---

## File Structure

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/PersonalityBudget.swift` | SwiftData model — per-personality monthly budget with spend tracking |
| `Gus/Services/BudgetEnforcementService.swift` | Core enforcement service — canExecute, recordSpend, reset, resume |
| `Gus/Views/Settings/BudgetsSettingsPane.swift` | Dedicated Settings tab — table of personalities with budget editing |
| `GusTests/BudgetEnforcementTests.swift` | Tests for model and service |

### Modified Files
| File | Change |
|------|--------|
| `Gus/GusApp.swift` | Register schema, create service, wire to scheduler/settings, add to DMS timer |
| `Gus/Services/AgentPipeline.swift` | Add budgetEnforcementService property, check before steps, record spend after steps |
| `Gus/Services/AgentScheduler.swift` | Add budgetEnforcementService property, wire into pipeline creation |
| `Gus/Views/Settings/SettingsView.swift` | Add budgets case + property |

---

## Chunk 1: Model + Service

### Task 1: PersonalityBudget Model

**Files:**
- Create: `Gus/Models/PersonalityBudget.swift`
- Create: `GusTests/BudgetEnforcementTests.swift`
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/BudgetEnforcementTests.swift`:

```swift
import XCTest
import SwiftData
@testable import Gus

final class BudgetEnforcementTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([PersonalityBudget.self, TokenUsageRecord.self, BudgetAlertRecord.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    // MARK: - PersonalityBudget Model

    func testPersonalityBudgetDefaults() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 5000)
        context.insert(budget)

        XCTAssertEqual(budget.personalityID, "systems-architect")
        XCTAssertEqual(budget.monthlyLimitCents, 5000)
        XCTAssertEqual(budget.softWarningPercent, 80)
        XCTAssertEqual(budget.currentMonthSpendCents, 0)
        XCTAssertFalse(budget.isPaused)
    }

    func testPersonalityBudgetUnlimited() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "code-reviewer")
        context.insert(budget)

        XCTAssertEqual(budget.monthlyLimitCents, 0) // unlimited
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(error:.*PersonalityBudget|BUILD)'`
Expected: FAIL — `PersonalityBudget` not found

- [ ] **Step 3: Create PersonalityBudget model**

Create `Gus/Models/PersonalityBudget.swift`:

```swift
import Foundation
import SwiftData

@Model
final class PersonalityBudget {
    var id: UUID = UUID()
    var personalityID: String = ""
    var monthlyLimitCents: Int = 0
    var softWarningPercent: Int = 80
    var currentMonthSpendCents: Int = 0
    var lastResetDate: Date = Date()
    var isPaused: Bool = false

    init(personalityID: String, monthlyLimitCents: Int = 0) {
        self.id = UUID()
        self.personalityID = personalityID
        self.monthlyLimitCents = monthlyLimitCents
        self.lastResetDate = Date()
    }
}
```

- [ ] **Step 4: Register in GusApp schema**

In `Gus/GusApp.swift`, find the schema array (line 34). Find the closing of the array (line 65-66):

```swift
        BudgetAlertRecord.self,
        EmergencyContact.self
    ])
```

Add `PersonalityBudget.self` before the closing:

```swift
        BudgetAlertRecord.self,
        EmergencyContact.self,
        PersonalityBudget.self
    ])
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(Test Case.*BudgetEnforcement|BUILD)'`
Expected: 2 tests PASS

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/PersonalityBudget.swift GusTests/BudgetEnforcementTests.swift Gus/GusApp.swift
git commit -m "feat: add PersonalityBudget model for per-personality monthly budgets"
```

---

### Task 2: BudgetEnforcementService — Core Logic

**Files:**
- Create: `Gus/Services/BudgetEnforcementService.swift`
- Modify: `GusTests/BudgetEnforcementTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `BudgetEnforcementTests`:

```swift
    // MARK: - BudgetEnforcementService

    func testCanExecuteAllowedWhenNoBudget() throws {
        let context = try makeContext()
        let service = BudgetEnforcementService(modelContext: context)

        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .allowed)
    }

    func testCanExecuteAllowedWhenUnlimited() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 0)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .allowed)
    }

    func testCanExecuteAllowedUnderThreshold() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 500 // 50%
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .allowed)
    }

    func testCanExecuteWarningAtSoftThreshold() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 850 // 85% > 80% default warning
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        if case .warning(let percent) = status {
            XCTAssertEqual(percent, 85)
        } else {
            XCTFail("Expected .warning, got \(status)")
        }
    }

    func testCanExecutePausedAtLimit() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 1000 // 100%
        budget.isPaused = true
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        let status = service.canExecute(personalityID: "systems-architect")
        XCTAssertEqual(status, .paused)
    }

    func testRecordSpendIncrements() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.recordSpend(personalityID: "systems-architect", cents: 200)

        XCTAssertEqual(budget.currentMonthSpendCents, 200)
    }

    func testRecordSpendPausesAtLimit() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 900
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.recordSpend(personalityID: "systems-architect", cents: 150)

        XCTAssertTrue(budget.isPaused)
        XCTAssertEqual(budget.currentMonthSpendCents, 1050)
    }

    func testResumeUnpausesBudget() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.isPaused = true
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.resume(personalityID: "systems-architect")

        XCTAssertFalse(budget.isPaused)
    }

    func testResetIfNewMonthZeroesSpend() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 800
        budget.isPaused = true
        // Set lastResetDate to last month
        budget.lastResetDate = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.resetIfNewMonth()

        XCTAssertEqual(budget.currentMonthSpendCents, 0)
        XCTAssertFalse(budget.isPaused)
    }

    func testResetIfNewMonthDoesNothingThisMonth() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        budget.currentMonthSpendCents = 800
        // lastResetDate is today (default)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.resetIfNewMonth()

        XCTAssertEqual(budget.currentMonthSpendCents, 800) // unchanged
    }

    func testSetBudgetCreatesNew() throws {
        let context = try makeContext()
        let service = BudgetEnforcementService(modelContext: context)
        service.setBudget(personalityID: "systems-architect", monthlyLimitCents: 5000)

        let budgets = service.budgets()
        XCTAssertEqual(budgets.count, 1)
        XCTAssertEqual(budgets.first?.monthlyLimitCents, 5000)
    }

    func testSetBudgetUpdatesExisting() throws {
        let context = try makeContext()
        let budget = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        context.insert(budget)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.setBudget(personalityID: "systems-architect", monthlyLimitCents: 5000)

        XCTAssertEqual(budget.monthlyLimitCents, 5000)
        XCTAssertEqual(service.budgets().count, 1) // no duplicate
    }

    func testSetAllBudgets() throws {
        let context = try makeContext()
        let b1 = PersonalityBudget(personalityID: "systems-architect", monthlyLimitCents: 1000)
        let b2 = PersonalityBudget(personalityID: "code-reviewer", monthlyLimitCents: 2000)
        context.insert(b1)
        context.insert(b2)
        try context.save()

        let service = BudgetEnforcementService(modelContext: context)
        service.setAllBudgets(monthlyLimitCents: 3000)

        XCTAssertEqual(b1.monthlyLimitCents, 3000)
        XCTAssertEqual(b2.monthlyLimitCents, 3000)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(error:.*BudgetEnforcement|BUILD)'`
Expected: FAIL — `BudgetEnforcementService` not found

- [ ] **Step 3: Create BudgetEnforcementService**

Create `Gus/Services/BudgetEnforcementService.swift`:

```swift
import Foundation
import SwiftData
import os

enum BudgetStatus: Sendable, Equatable {
    case allowed
    case warning(percent: Int)
    case paused
}

@Observable
final class BudgetEnforcementService: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "BudgetEnforcement")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Enforcement

    /// Check if a personality is allowed to execute based on its monthly budget.
    func canExecute(personalityID: String) -> BudgetStatus {
        guard let budget = fetchBudget(for: personalityID) else { return .allowed }
        guard budget.monthlyLimitCents > 0 else { return .allowed } // unlimited

        if budget.isPaused {
            return .paused
        }

        let percent = budget.currentMonthSpendCents * 100 / budget.monthlyLimitCents
        if percent >= 100 {
            return .paused
        } else if percent >= budget.softWarningPercent {
            return .warning(percent: percent)
        }
        return .allowed
    }

    /// Record cost for a personality. May trigger pause if budget exceeded.
    func recordSpend(personalityID: String, cents: Int) {
        guard cents > 0 else { return }

        let budget: PersonalityBudget
        if let existing = fetchBudget(for: personalityID) {
            budget = existing
        } else {
            // No budget configured — nothing to enforce
            return
        }

        guard budget.monthlyLimitCents > 0 else { return } // unlimited

        budget.currentMonthSpendCents += cents

        let percent = budget.currentMonthSpendCents * 100 / budget.monthlyLimitCents
        if percent >= 100 && !budget.isPaused {
            budget.isPaused = true
            logger.warning("Budget exceeded for \(personalityID): \(budget.currentMonthSpendCents)¢ / \(budget.monthlyLimitCents)¢")
        }

        try? modelContext.save()
    }

    /// Manual resume — allows execution to continue even if over budget.
    func resume(personalityID: String) {
        guard let budget = fetchBudget(for: personalityID) else { return }
        budget.isPaused = false
        try? modelContext.save()
        logger.info("Budget resumed for \(personalityID)")
    }

    // MARK: - Monthly Reset

    /// Reset all budgets where lastResetDate is in a previous calendar month.
    func resetIfNewMonth() {
        let desc = FetchDescriptor<PersonalityBudget>()
        guard let budgets = try? modelContext.fetch(desc) else { return }

        let calendar = Calendar.current
        let now = Date()

        for budget in budgets {
            let resetMonth = calendar.component(.month, from: budget.lastResetDate)
            let resetYear = calendar.component(.year, from: budget.lastResetDate)
            let currentMonth = calendar.component(.month, from: now)
            let currentYear = calendar.component(.year, from: now)

            if resetYear < currentYear || (resetYear == currentYear && resetMonth < currentMonth) {
                budget.currentMonthSpendCents = 0
                budget.isPaused = false
                budget.lastResetDate = now
                logger.info("Monthly reset for \(budget.personalityID)")
            }
        }

        try? modelContext.save()
    }

    // MARK: - CRUD

    /// Get all personality budgets.
    func budgets() -> [PersonalityBudget] {
        let desc = FetchDescriptor<PersonalityBudget>(sortBy: [SortDescriptor(\.personalityID)])
        return (try? modelContext.fetch(desc)) ?? []
    }

    /// Set or create a budget for a personality.
    func setBudget(personalityID: String, monthlyLimitCents: Int) {
        if let existing = fetchBudget(for: personalityID) {
            existing.monthlyLimitCents = monthlyLimitCents
        } else {
            let budget = PersonalityBudget(personalityID: personalityID, monthlyLimitCents: monthlyLimitCents)
            modelContext.insert(budget)
        }
        try? modelContext.save()
    }

    /// Set the same monthly limit on all existing budgets.
    func setAllBudgets(monthlyLimitCents: Int) {
        for budget in budgets() {
            budget.monthlyLimitCents = monthlyLimitCents
        }
        try? modelContext.save()
    }

    // MARK: - Private

    private func fetchBudget(for personalityID: String) -> PersonalityBudget? {
        let desc = FetchDescriptor<PersonalityBudget>(
            predicate: #Predicate<PersonalityBudget> { $0.personalityID == personalityID }
        )
        return try? modelContext.fetch(desc).first
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep -E '(Test Case.*BudgetEnforcement|BUILD)'`
Expected: All 15 tests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/BudgetEnforcementService.swift GusTests/BudgetEnforcementTests.swift
git commit -m "feat: add BudgetEnforcementService with per-personality monthly budget enforcement"
```

---

## Chunk 2: Pipeline Integration

### Task 3: Wire BudgetEnforcementService into AgentPipeline

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Modify: `Gus/Services/AgentScheduler.swift`

- [ ] **Step 1: Add budgetEnforcementService property to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, find the existing service properties (around line 18-19, after `var blastRadiusGuard: BlastRadiusGuard?` and `var tokenBudgetMonitor: TokenBudgetMonitor?`). Add:

```swift
    /// Budget enforcement for per-personality monthly budget caps
    var budgetEnforcementService: BudgetEnforcementService?
```

- [ ] **Step 2: Add budget check in executeSteps()**

In `executeSteps()`, find the token budget check (line 735-745):

```swift
            // a2. Check token budget
            if let monitor = tokenBudgetMonitor {
```

Insert BEFORE this block (after the pause check at line 730-733):

```swift
            // a1. Check personality budget
            if let budgetService = budgetEnforcementService,
               let personalityID = activePersonality?.id {
                switch budgetService.canExecute(personalityID: personalityID) {
                case .paused:
                    isPaused = true
                    postMessage(content: "Budget exceeded for \(activePersonality?.name ?? personalityID) — pipeline paused", type: .status)
                    return
                case .warning(let percent):
                    postMessage(content: "Budget warning: \(activePersonality?.name ?? personalityID) at \(percent)% of monthly limit", type: .status)
                case .allowed:
                    break
                }
            }
```

- [ ] **Step 3: Record spend after cost is recorded**

Find the two places in `executeSteps()` where `costGuard.recordCost()` and `recordTokenUsage()` are called together.

**Location 1 (smart executor success path, around line 1072-1073):**

```swift
                    costGuard.recordCost(taskID: taskID, cents: costCents)
                    recordTokenUsage(provider: currentProvider, usage: callResult.usage, label: "step-\(step.stepNumber)")
```

Add after:

```swift
                    if let budgetService = budgetEnforcementService,
                       let personalityID = activePersonality?.id {
                        budgetService.recordSpend(personalityID: personalityID, cents: costCents)
                    }
```

**Location 2 (fallback executor success path, around line 1245-1246):**

```swift
                                costGuard.recordCost(taskID: taskID, cents: costCents)
                                recordTokenUsage(provider: currentProvider, usage: result.usage, label: "step-\(step.stepNumber)")
```

Add after:

```swift
                                if let budgetService = budgetEnforcementService,
                                   let personalityID = activePersonality?.id {
                                    budgetService.recordSpend(personalityID: personalityID, cents: costCents)
                                }
```

- [ ] **Step 4: Add property to AgentScheduler**

In `Gus/Services/AgentScheduler.swift`, find the existing budget properties (lines 28-29):

```swift
    var blastRadiusGuard: BlastRadiusGuard?
    var tokenBudgetMonitor: TokenBudgetMonitor?
```

Add after:

```swift
    var budgetEnforcementService: BudgetEnforcementService?
```

- [ ] **Step 5: Wire into pipeline creation**

In `AgentScheduler.swift`, find the two places where `blastRadiusGuard` and `tokenBudgetMonitor` are wired into pipelines:

**Location 1 (resume pipeline, around line 1329-1330):**

```swift
        pipeline.blastRadiusGuard = blastRadiusGuard
        pipeline.tokenBudgetMonitor = tokenBudgetMonitor
```

Add after:

```swift
        pipeline.budgetEnforcementService = budgetEnforcementService
```

**Location 2 (start pipeline, around line 1376-1377):**

```swift
        pipeline.blastRadiusGuard = blastRadiusGuard
        pipeline.tokenBudgetMonitor = tokenBudgetMonitor
```

Add after:

```swift
        pipeline.budgetEnforcementService = budgetEnforcementService
```

- [ ] **Step 6: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Run all tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | tail -10`
Expected: All tests pass

- [ ] **Step 8: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/Services/AgentScheduler.swift
git commit -m "feat: wire BudgetEnforcementService into AgentPipeline and AgentScheduler"
```

---

## Chunk 3: Settings UI + GusApp Wiring

### Task 4: Budgets Settings Pane

**Files:**
- Create: `Gus/Views/Settings/BudgetsSettingsPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Add budgets case to SettingsSection**

In `Gus/Views/Settings/SettingsView.swift`, find the enum (line 3). Add after `case safety = "Safety"` (line 13):

```swift
    case budgets = "Budgets"
```

In the `icon` computed property switch (line 17-29), add the case before the closing brace:

```swift
        case .budgets: "dollarsign.arrow.circlepath"
```

- [ ] **Step 2: Add properties and navigation case to SettingsView**

In the `SettingsView` struct, find the properties (lines 45-46). Add after `var tokenBudgetMonitor: TokenBudgetMonitor?`:

```swift
    var budgetEnforcementService: BudgetEnforcementService?
    var personalityRegistryForBudgets: PersonalityRegistry?
```

Note: We need a second reference to the registry for the budgets pane. The existing `personalityRegistry` property (line 43) can be reused — check if it's already accessible. If it is, just use it directly and don't add `personalityRegistryForBudgets`.

Actually, `personalityRegistry` already exists on line 43. Use that. Only add:

```swift
    var budgetEnforcementService: BudgetEnforcementService?
```

In the navigation switch (line 64-100), add after the `.safety` case (line 99):

```swift
                case .budgets:
                    BudgetsSettingsPane(
                        budgetEnforcementService: budgetEnforcementService,
                        personalityRegistry: personalityRegistry
                    )
```

- [ ] **Step 3: Create BudgetsSettingsPane**

Create `Gus/Views/Settings/BudgetsSettingsPane.swift`:

```swift
import SwiftUI

struct BudgetsSettingsPane: View {
    var budgetEnforcementService: BudgetEnforcementService?
    var personalityRegistry: PersonalityRegistry?

    @State private var bulkAmount: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Summary
                if let service = budgetEnforcementService {
                    let allBudgets = service.budgets()
                    let totalSpent = allBudgets.reduce(0) { $0 + $1.currentMonthSpendCents }
                    let totalAllocated = allBudgets.filter { $0.monthlyLimitCents > 0 }.reduce(0) { $0 + $1.monthlyLimitCents }

                    HStack(spacing: 20) {
                        VStack {
                            Text("Spent This Month")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(formatCents(totalSpent))
                                .font(.title2.weight(.semibold))
                        }
                        VStack {
                            Text("Total Allocated")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(totalAllocated > 0 ? formatCents(totalAllocated) : "—")
                                .font(.title2.weight(.semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(.quaternary.opacity(0.5))
                    .cornerRadius(8)
                }

                // Bulk action
                GroupBox("Bulk Actions") {
                    HStack {
                        Text("Set all budgets to:")
                        TextField("$ amount", text: $bulkAmount)
                            .frame(width: 80)
                        Button("Apply") {
                            if let dollars = Double(bulkAmount) {
                                budgetEnforcementService?.setAllBudgets(monthlyLimitCents: Int(dollars * 100))
                                bulkAmount = ""
                            }
                        }
                        .disabled(Double(bulkAmount) == nil)
                    }
                    .padding(4)
                }

                // Per-personality table
                GroupBox("Per-Personality Budgets") {
                    VStack(spacing: 0) {
                        // Header
                        HStack {
                            Text("Personality").font(.caption.weight(.semibold)).frame(width: 140, alignment: .leading)
                            Text("Category").font(.caption.weight(.semibold)).frame(width: 80, alignment: .leading)
                            Text("Limit/mo").font(.caption.weight(.semibold)).frame(width: 70, alignment: .trailing)
                            Text("Spent").font(.caption.weight(.semibold)).frame(width: 60, alignment: .trailing)
                            Text("Usage").font(.caption.weight(.semibold)).frame(width: 80)
                            Text("Status").font(.caption.weight(.semibold)).frame(width: 70)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)

                        Divider()

                        if let registry = personalityRegistry {
                            ForEach(registry.enabledPersonalities) { personality in
                                BudgetRow(
                                    personality: personality,
                                    budget: budgetEnforcementService?.budgets().first { $0.personalityID == personality.id },
                                    onSetLimit: { cents in
                                        budgetEnforcementService?.setBudget(personalityID: personality.id, monthlyLimitCents: cents)
                                    },
                                    onResume: {
                                        budgetEnforcementService?.resume(personalityID: personality.id)
                                    }
                                )
                            }
                        }
                    }
                    .padding(4)
                }
            }
            .padding()
        }
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}

private struct BudgetRow: View {
    let personality: AgentPersonality
    let budget: PersonalityBudget?
    let onSetLimit: (Int) -> Void
    let onResume: () -> Void

    @State private var limitText: String = ""
    @State private var isEditing = false

    var body: some View {
        let spent = budget?.currentMonthSpendCents ?? 0
        let limit = budget?.monthlyLimitCents ?? 0
        let percent = limit > 0 ? min(spent * 100 / limit, 100) : 0
        let isPaused = budget?.isPaused ?? false

        HStack {
            Text(personality.name)
                .font(.caption)
                .frame(width: 140, alignment: .leading)
                .lineLimit(1)

            Text(personality.category.rawValue)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)

            // Editable limit
            if isEditing {
                TextField("$", text: $limitText, onCommit: {
                    if let dollars = Double(limitText) {
                        onSetLimit(Int(dollars * 100))
                    }
                    isEditing = false
                })
                .font(.caption)
                .frame(width: 70)
                .textFieldStyle(.roundedBorder)
            } else {
                Text(limit > 0 ? formatCents(limit) : "—")
                    .font(.caption)
                    .frame(width: 70, alignment: .trailing)
                    .onTapGesture {
                        limitText = limit > 0 ? String(format: "%.2f", Double(limit) / 100.0) : ""
                        isEditing = true
                    }
            }

            // Spent
            Text(formatCents(spent))
                .font(.caption)
                .frame(width: 60, alignment: .trailing)

            // Utilization bar
            if limit > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.quaternary)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(barColor(percent: percent))
                            .frame(width: geo.size.width * CGFloat(min(percent, 100)) / 100.0)
                    }
                }
                .frame(width: 80, height: 12)
            } else {
                Text("—")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(width: 80)
            }

            // Status
            if isPaused {
                HStack(spacing: 2) {
                    Text("Paused")
                        .font(.caption2)
                        .foregroundStyle(.red)
                    Button("Resume") { onResume() }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                }
                .frame(width: 70)
            } else if limit > 0 && percent >= 80 {
                Text("Warning")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .frame(width: 70)
            } else {
                Text("Active")
                    .font(.caption2)
                    .foregroundStyle(.green)
                    .frame(width: 70)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    private func barColor(percent: Int) -> Color {
        if percent >= 100 { return .red }
        if percent >= 80 { return .orange }
        return .green
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}
```

- [ ] **Step 4: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Settings/BudgetsSettingsPane.swift Gus/Views/Settings/SettingsView.swift
git commit -m "feat: add Budgets settings pane with per-personality budget table"
```

---

### Task 5: GusApp Wiring

**Files:**
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Add stored property**

In `GusApp`, find the existing stored properties (lines 27-32). Add after `private var dmsTimer: Timer?`:

```swift
    private var budgetEnforcementService: BudgetEnforcementService?
```

- [ ] **Step 2: Create and wire service in init()**

In `GusApp.init()`, find the Enhanced Circuit Breakers section (line 190-215). After the AgentScheduler wiring (line 210: `vm.agentScheduler.tokenBudgetMonitor = budgetMonitor`), add:

```swift
        // Budget Enforcement
        let budgetService = BudgetEnforcementService(modelContext: circuitBreakerContext)
        budgetService.resetIfNewMonth()
        self.budgetEnforcementService = budgetService
        vm.agentScheduler.budgetEnforcementService = budgetService
```

- [ ] **Step 3: Add budget reset to DMS timer**

Find the DMS timer (line 213-215):

```swift
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms] _ in
            dms?.checkAndTrip()
        }
```

Change to:

```swift
        self.dmsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak dms, weak budgetService] _ in
            dms?.checkAndTrip()
            budgetService?.resetIfNewMonth()
        }
```

- [ ] **Step 4: Wire into SettingsView**

Find where `SettingsView` is instantiated (lines 320-333). Add `budgetEnforcementService` after `tokenBudgetMonitor`:

```swift
            SettingsView(
                agentScheduler: menuBarViewModel?.agentScheduler,
                whatsAppService: menuBarViewModel?.whatsAppService,
                oauthService: menuBarViewModel?.oauthService,
                idleDetectionService: menuBarViewModel?.idleDetectionService,
                calendarService: menuBarViewModel?.calendarService,
                ollamaService: menuBarViewModel?.ollamaService,
                bitNetService: bitNetService,
                sanityChecker: sanityChecker,
                personalityRegistry: personalityRegistry,
                calibrationEngine: calibrationEngine,
                deadManSwitch: deadManSwitch,
                tokenBudgetMonitor: tokenBudgetMonitor,
                budgetEnforcementService: budgetEnforcementService
            )
```

- [ ] **Step 5: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Run all tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | tail -10`
Expected: All tests pass

- [ ] **Step 7: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat: wire BudgetEnforcementService in GusApp with monthly reset timer"
```

---

### Task 6: Full Build + Test Verification

**Files:** None (verification only)

- [ ] **Step 1: Generate and build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | tail -20`
Expected: All tests pass

- [ ] **Step 3: Count new tests**

Run: `grep -c 'func test' GusTests/BudgetEnforcementTests.swift`
Expected: ~15 tests

- [ ] **Step 4: Verify no regressions**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -derivedDataPath /Users/jimmyvosika/Library/Developer/Xcode/DerivedData/Gus-worktree test 2>&1 | grep FAILED`
Expected: No output (no failures)
