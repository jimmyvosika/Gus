# Agent Config Versioning UI + Skills Packages + Project Config Export/Import

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Three related features on one branch: 5C adds diff/revert UI to the existing append-only role versioning; 6C adds a portable skill-package format with export/import service and Settings UI; 6D wraps 6C with a project-level config bundle.

**Architecture:** 5C is pure UI (no new service — existing `AgentRoleGalleryViewModel` gets a `revertToVersion` method). 6C adds `SkillPackageService` actor + `AgentRoleCodable` Codable struct + new `SkillsSettingsPane`. 6D adds a thin `ProjectConfigService` actor that delegates to `SkillPackageService` and adds export/import buttons to `ProjectSettingsView`.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, Foundation (JSONEncoder/Decoder, FileManager), Swift Testing

---

## File Map

### 5C — Created
- `Gus/Views/Settings/AgentRoleDiffView.swift` — side-by-side line diff of two `AgentRole` system prompts + field summary header

### 5C — Modified
- `Gus/Models/AuditEventKind.swift` — add `agentRoleReverted(slug:fromVersion:toVersion:)` case + discriminator
- `Gus/ViewModels/AgentRoleGalleryViewModel.swift` — add `revertToVersion(_:auditLedger:)` + `diffSummary(old:new:)` helpers
- `Gus/Views/Settings/AgentRoleDetailSheet.swift` — rework version history section: show diff summaries, "Revert" button per row, tap to open diff sheet
- `GusTests/AgentRoleVersioningTests.swift` — new test file for revert logic and diff summary

### 6C — Created
- `Gus/Models/AgentRoleCodable.swift` — Codable struct that serializes/deserializes `AgentRole` (decoding JSON strings to real arrays)
- `Gus/Models/SkillPackageManifest.swift` — Codable struct for `skill.json` + `ImportResult` + `CollisionStrategy`
- `Gus/Services/SkillPackageService.swift` — actor: export, import, list installed packages, generate SKILL.md
- `Gus/Views/Settings/SkillsSettingsPane.swift` — installed list, export sheet, import with preview and collision UI, drag-and-drop

### 6C — Modified
- `Gus/Views/Settings/SettingsView.swift` — add `.skills` section
- `GusTests/SkillPackageServiceTests.swift` — round-trip export→import, collision strategies

### 6D — Created
- `Gus/Models/ProjectConfigManifest.swift` — Codable struct for `project.json`
- `Gus/Services/ProjectConfigService.swift` — actor: exportProjectConfig, importProjectConfig

### 6D — Modified
- `Gus/Views/MainWindow/ProjectSettingsView.swift` — add export/import config buttons
- `Gus/Views/Settings/SettingsView.swift` — pass `skillPackageService` + `projectConfigService` to new panes
- `GusTests/ProjectConfigServiceTests.swift` — export bundle structure, import round-trip

---

## Chunk 1: 5C — Audit Event + Revert Logic

### Task 1: Add `agentRoleReverted` audit event

**Files:**
- Modify: `Gus/Models/AuditEventKind.swift`

- [ ] **Step 1: Write failing test**

```swift
// GusTests/AgentRoleVersioningTests.swift  (new file)
import Testing
import Foundation
@testable import Gus

struct AgentRoleVersioningTests {

    @Test func agentRoleRevertedDiscriminator() {
        let kind = AuditEventKind.agentRoleReverted(slug: "code-surgeon", fromVersion: "v3", toVersion: "v1")
        #expect(kind.discriminator == "agentRoleReverted")
    }
}
```

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/AgentRoleVersioningTests/agentRoleRevertedDiscriminator 2>&1 | tail -5`
Expected: FAIL — `agentRoleReverted` doesn't exist yet

- [ ] **Step 2: Add the case to `AuditEventKind`**

In `Gus/Models/AuditEventKind.swift`, add after the `matrixRebuilt` line:
```swift
// Role versioning events
case agentRoleReverted(slug: String, fromVersion: String, toVersion: String)
```

In the `discriminator` switch, add:
```swift
case .agentRoleReverted: "agentRoleReverted"
```

- [ ] **Step 3: Run test — expect PASS**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/AgentRoleVersioningTests 2>&1 | tail -5`

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/AuditEventKind.swift GusTests/AgentRoleVersioningTests.swift
git commit -m "feat(5C): add agentRoleReverted audit event"
```

---

### Task 2: `diffSummary` helper + `revertToVersion` on ViewModel

**Files:**
- Modify: `Gus/ViewModels/AgentRoleGalleryViewModel.swift`

- [ ] **Step 1: Write failing tests**

Add to `GusTests/AgentRoleVersioningTests.swift`:

```swift
@Test func diffSummaryDetectsPromptChange() {
    let old = AgentRole(); old.systemPrompt = "You are A"; old.promptHash = AgentRole.computePromptHash(for: "You are A"); old.temperature = 0.5; old.category = "review"
    let new = AgentRole(); new.systemPrompt = "You are B"; new.promptHash = AgentRole.computePromptHash(for: "You are B"); new.temperature = 0.5; new.category = "review"
    let vm = AgentRoleGalleryViewModel.__testMake()
    let changes = vm.diffSummary(old: old, new: new)
    #expect(changes.contains("System prompt changed"))
    #expect(!changes.contains("Temperature"))
}

@Test func diffSummaryDetectsTemperatureChange() {
    let old = AgentRole(); old.systemPrompt = "X"; old.promptHash = AgentRole.computePromptHash(for: "X"); old.temperature = 0.5; old.category = "review"
    let new = AgentRole(); new.systemPrompt = "X"; new.promptHash = AgentRole.computePromptHash(for: "X"); new.temperature = 0.8; new.category = "review"
    let vm = AgentRoleGalleryViewModel.__testMake()
    let changes = vm.diffSummary(old: old, new: new)
    #expect(changes.contains { $0.contains("Temperature") })
}

@Test func diffSummaryNoChanges() {
    let r = AgentRole(); r.systemPrompt = "X"; r.promptHash = AgentRole.computePromptHash(for: "X"); r.temperature = 0.7; r.category = "review"
    let vm = AgentRoleGalleryViewModel.__testMake()
    let changes = vm.diffSummary(old: r, new: r)
    #expect(changes == ["No field changes (metadata only)"])
}

@Test func revertActivatesOldVersion() throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, configurations: config)
    let ctx = ModelContext(container)

    let v1 = AgentRole(); v1.slug = "test-role"; v1.versionTag = "v1"; v1.isActive = false; v1.systemPrompt = "Old"
    v1.promptHash = AgentRole.computePromptHash(for: "Old")
    let v2 = AgentRole(); v2.slug = "test-role"; v2.versionTag = "v2"; v2.isActive = true; v2.systemPrompt = "New"
    v2.promptHash = AgentRole.computePromptHash(for: "New")
    ctx.insert(v1); ctx.insert(v2)
    try ctx.save()

    let vm = AgentRoleGalleryViewModel(modelContext: ctx)
    vm.revertToVersion(v1, auditLedger: nil)

    let versions = vm.versionHistory(for: "test-role")
    let active = versions.filter { $0.isActive }
    #expect(active.count == 1)
    #expect(active.first?.versionTag == "v1")
}
```

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/AgentRoleVersioningTests 2>&1 | tail -8`
Expected: FAIL — `__testMake`, `diffSummary`, `revertToVersion` don't exist

- [ ] **Step 2: Add `__testMake`, `diffSummary`, `revertToVersion` to ViewModel**

In `AgentRoleGalleryViewModel.swift`, add a new `// MARK: - Testing` section at the bottom:

```swift
// MARK: - Testing

/// Creates a lightweight instance with an in-memory container for unit tests.
static func __testMake() -> AgentRoleGalleryViewModel {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: AgentRole.self, configurations: config)
    return AgentRoleGalleryViewModel(modelContext: ModelContext(container))
}
```

Add a `// MARK: - Diff` section:

```swift
// MARK: - Diff

func diffSummary(old: AgentRole, new: AgentRole) -> [String] {
    var changes: [String] = []
    if old.promptHash != new.promptHash {
        changes.append("System prompt changed")
    }
    if old.temperature != new.temperature {
        changes.append("Temperature: \(String(format: "%.1f", old.temperature)) → \(String(format: "%.1f", new.temperature))")
    }
    if old.negativeConstraintsData != new.negativeConstraintsData {
        changes.append("Negative constraints changed")
    }
    if old.pipelinePhasesData != new.pipelinePhasesData {
        changes.append("Pipeline phases changed")
    }
    if old.category != new.category {
        changes.append("Category: \(old.category) → \(new.category)")
    }
    return changes.isEmpty ? ["No field changes (metadata only)"] : changes
}
```

Add a `// MARK: - Revert` section:

```swift
// MARK: - Revert

func revertToVersion(_ target: AgentRole, auditLedger: AuditLedgerService?) {
    let slug = target.slug
    // Find current active version for audit log
    let currentActive = roles.first(where: { $0.slug == slug && $0.isActive })
    let fromTag = currentActive?.versionTag ?? "unknown"

    // Deactivate all versions of this slug
    for v in roles.filter({ $0.slug == slug }) {
        v.isActive = false
    }
    // Activate the target
    target.isActive = true
    try? modelContext.save()
    loadRoles()

    // Audit
    auditLedger?.record(
        .agentRoleReverted(slug: slug, fromVersion: fromTag, toVersion: target.versionTag),
        taskID: nil, personalityID: nil, modelID: nil
    )
    logger.info("Reverted \(slug) from \(fromTag) to \(target.versionTag)")
}
```

- [ ] **Step 3: Run tests — expect PASS**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/AgentRoleVersioningTests 2>&1 | tail -8`

- [ ] **Step 4: Commit**

```bash
git add Gus/ViewModels/AgentRoleGalleryViewModel.swift GusTests/AgentRoleVersioningTests.swift
git commit -m "feat(5C): diffSummary helper and revertToVersion on AgentRoleGalleryViewModel"
```

---

### Task 3: `AgentRoleDiffView` — inline line diff

**Files:**
- Create: `Gus/Views/Settings/AgentRoleDiffView.swift`

- [ ] **Step 1: Create the diff view**

```swift
import SwiftUI

/// Inline line-by-line diff of two AgentRole system prompts.
/// Lines only in `from` (old) show red; lines only in `to` (new) show green; shared lines are plain.
struct AgentRoleDiffView: View {
    let from: AgentRole   // older / being replaced
    let to: AgentRole     // newer / target

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Diff: \(from.versionTag) → \(to.versionTag)")
                    .font(.title3.bold())
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Field summary
                    fieldSummarySection

                    Divider()

                    // Prompt diff
                    promptDiffSection
                }
                .padding()
            }
        }
        .frame(minWidth: 560, minHeight: 500)
    }

    // MARK: - Field Summary

    @ViewBuilder
    private var fieldSummarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Field Changes")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            ForEach(fieldChanges, id: \.self) { change in
                Text(change)
                    .font(.subheadline)
                    .foregroundStyle(change.hasPrefix("No field") ? .secondary : .primary)
            }
        }
    }

    private var fieldChanges: [String] {
        var changes: [String] = []
        if from.temperature != to.temperature {
            changes.append("Temperature: \(String(format: "%.1f", from.temperature)) → \(String(format: "%.1f", to.temperature))")
        }
        if from.negativeConstraintsData != to.negativeConstraintsData {
            changes.append("Negative constraints changed")
        }
        if from.pipelinePhasesData != to.pipelinePhasesData {
            changes.append("Pipeline phases changed")
        }
        if from.category != to.category {
            changes.append("Category: \(from.category) → \(to.category)")
        }
        return changes.isEmpty ? ["No field changes (metadata only)"] : changes
    }

    // MARK: - Prompt Diff

    @ViewBuilder
    private var promptDiffSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("System Prompt")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)

            if from.promptHash == to.promptHash {
                Text("No changes to system prompt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(diffLines, id: \.offset) { item in
                        diffRow(item.element)
                    }
                }
                .font(.caption.monospaced())
            }
        }
    }

    private func diffRow(_ line: DiffLine) -> some View {
        HStack(spacing: 0) {
            Text(line.prefix)
                .foregroundStyle(line.kind == .added ? Color.green : line.kind == .removed ? Color.red : Color.secondary)
                .frame(width: 16, alignment: .leading)
            Text(line.text)
                .foregroundStyle(line.kind == .added ? Color.green : line.kind == .removed ? Color.red : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(line.kind == .added ? Color.green.opacity(0.08) : line.kind == .removed ? Color.red.opacity(0.08) : Color.clear)
    }

    private var diffLines: [(offset: Int, element: DiffLine)] {
        Array(computeDiff(old: from.systemPrompt, new: to.systemPrompt).enumerated())
    }

    // MARK: - Simple line diff (no LCS — sequential merge, good enough for prompts)

    private enum DiffKind { case added, removed, same }
    private struct DiffLine {
        let text: String
        let kind: DiffKind
        var prefix: String { kind == .added ? "+" : kind == .removed ? "−" : " " }
    }

    private func computeDiff(old: String, new: String) -> [DiffLine] {
        let oldLines = old.components(separatedBy: "\n")
        let newLines = new.components(separatedBy: "\n")
        let oldSet = Set(oldLines)
        let newSet = Set(newLines)

        var result: [DiffLine] = []
        // Removed lines (in old but not new)
        for line in oldLines where !newSet.contains(line) {
            result.append(DiffLine(text: line, kind: .removed))
        }
        // Added lines (in new but not old)
        for line in newLines where !oldSet.contains(line) {
            result.append(DiffLine(text: line, kind: .added))
        }
        // Shared lines
        for line in newLines where oldSet.contains(line) {
            result.append(DiffLine(text: line, kind: .same))
        }
        // Sort: removed first, then added, then same — keeps context readable
        return result.sorted { a, b in
            let order: (DiffKind) -> Int = { k in k == .removed ? 0 : k == .added ? 1 : 2 }
            return order(a.kind) < order(b.kind)
        }
    }
}
```

- [ ] **Step 2: Build to verify it compiles**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|BUILD)"` — expect `BUILD SUCCEEDED`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Settings/AgentRoleDiffView.swift
git commit -m "feat(5C): AgentRoleDiffView with line-by-line prompt comparison"
```

---

### Task 4: Update `AgentRoleDetailSheet` — diff summaries, revert button, diff sheet tap

**Files:**
- Modify: `Gus/Views/Settings/AgentRoleDetailSheet.swift`
- Modify: `Gus/Views/Settings/AgentRoleGalleryView.swift` (thread new callbacks through)

The `AgentRoleDetailSheet` already receives `versionHistory: [AgentRole]`. Add two new callbacks and a `@State` for the diff sheet.

- [ ] **Step 1: Add callbacks to `AgentRoleDetailSheet`**

Replace the struct declaration and property block:

```swift
struct AgentRoleDetailSheet: View {
    let role: AgentRole
    let versionHistory: [AgentRole]           // all versions, newest first
    var onEdit: () -> Void
    var onDuplicate: () -> Void
    var onToggleActive: () -> Void
    var onReset: (() -> Void)?
    var onRevert: ((AgentRole) -> Void)?      // NEW: called with the version to revert to

    @State private var diffingVersion: AgentRole? = nil   // NEW: drives diff sheet
```

- [ ] **Step 2: Replace the Version History section**

Replace the existing `if versionHistory.count > 1` block with:

```swift
// Version History
if versionHistory.count > 1 {
    section("Version History (\(versionHistory.count) versions)") {
        ForEach(versionHistory) { version in
            HStack(alignment: .top) {
                // Left: tag + badges
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(version.versionTag)
                            .font(.subheadline.monospaced())
                        if version.isActive {
                            Text("active")
                                .font(.caption2).bold()
                                .foregroundStyle(.green)
                        }
                        if version.isBuiltin {
                            Text("builtin")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                        }
                    }
                    // Diff summary against the active version
                    if !version.isActive {
                        let summary = diffSummaryLines(version)
                        ForEach(summary, id: \.self) { line in
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(version.createdAt, style: .date)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                // Right: Diff + Revert buttons for inactive versions
                if !version.isActive {
                    HStack(spacing: 6) {
                        Button("Diff") {
                            diffingVersion = version
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if let onRevert {
                            Button("Revert") {
                                onRevert(version)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(.orange)
                        }
                    }
                }
            }
            .padding(.vertical, 4)

            if version.id != versionHistory.last?.id {
                Divider()
            }
        }
    }
}
```

- [ ] **Step 3: Add the diff sheet modifier and helper**

Before the closing `}` of `body`, add the sheet:

```swift
.sheet(item: $diffingVersion) { oldVersion in
    AgentRoleDiffView(from: oldVersion, to: role)
}
```

Add helper method (the active version is `role`, the old version is `version`):

```swift
private func diffSummaryLines(_ version: AgentRole) -> [String] {
    var changes: [String] = []
    if version.promptHash != role.promptHash { changes.append("System prompt changed") }
    if version.temperature != role.temperature {
        changes.append("Temp: \(String(format: "%.1f", version.temperature)) → \(String(format: "%.1f", role.temperature))")
    }
    if version.negativeConstraintsData != role.negativeConstraintsData { changes.append("Constraints changed") }
    if version.pipelinePhasesData != role.pipelinePhasesData { changes.append("Phases changed") }
    if version.category != role.category { changes.append("Category changed") }
    return changes.isEmpty ? ["Metadata only"] : changes
}
```

- [ ] **Step 4: Wire `onRevert` in `AgentRoleGalleryView`**

In `AgentRoleGalleryView.swift`, update the `AgentRoleDetailSheet(...)` call to add:

```swift
onRevert: { versionToRestore in
    viewModel.revertToVersion(versionToRestore, auditLedger: nil)
    selectedRole = nil
},
```

(Pass `auditLedger` if it's available in the view; `nil` is fine for now since the gallery doesn't hold a reference to it.)

- [ ] **Step 5: Build**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|BUILD)"` — expect `BUILD SUCCEEDED`

- [ ] **Step 6: Run all tests**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5` — expect all pass

- [ ] **Step 7: Commit**

```bash
git add Gus/Views/Settings/AgentRoleDetailSheet.swift Gus/Views/Settings/AgentRoleGalleryView.swift
git commit -m "feat(5C): version history with diff summaries, Diff sheet, and Revert button"
```

---

## Chunk 2: 6C — Codable Structs + SkillPackageService

### Task 5: `AgentRoleCodable` and `SkillPackageManifest` structs

**Files:**
- Create: `Gus/Models/AgentRoleCodable.swift`
- Create: `Gus/Models/SkillPackageManifest.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/SkillPackageServiceTests.swift`:

```swift
import Testing
import Foundation
import SwiftData
@testable import Gus

struct SkillPackageServiceTests {

    @Test func agentRoleCodableRoundTrip() throws {
        let role = AgentRole()
        role.slug = "test-analyst"
        role.versionTag = "v1"
        role.name = "Test Analyst"
        role.summary = "Analyses things"
        role.roleDescription = "A test role"
        role.category = "review"
        role.systemPrompt = "You are a test analyst."
        role.thinkingStyle = "Methodical"
        role.priorities = ["accuracy", "speed"]
        role.outputFormat = "Markdown"
        role.temperature = 0.6
        role.negativeConstraints = ["No speculation"]
        role.pipelinePhases = ["verify"]
        role.projectScope = "myproject"
        role.domain = "testing"
        role.promptHash = AgentRole.computePromptHash(for: role.systemPrompt)

        let encoded = AgentRoleCodable(from: role)
        let data = try JSONEncoder().encode(encoded)
        let decoded = try JSONDecoder().decode(AgentRoleCodable.self, from: data)

        #expect(decoded.slug == "test-analyst")
        #expect(decoded.priorities == ["accuracy", "speed"])
        #expect(decoded.negativeConstraints == ["No speculation"])
        #expect(decoded.pipelinePhases == ["verify"])
        #expect(decoded.temperature == 0.6)
    }

    @Test func skillPackageManifestCodable() throws {
        let manifest = SkillPackageManifest(
            name: "Test Pack",
            version: "1.0.0",
            description: "A test pack",
            author: "Tester",
            projectScope: "myproject",
            domain: "testing",
            roles: ["test-analyst"],
            createdAt: Date(),
            gusMinVersion: "1.0.0"
        )
        let data = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(SkillPackageManifest.self, from: data)
        #expect(decoded.name == "Test Pack")
        #expect(decoded.roles == ["test-analyst"])
    }
}
```

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/SkillPackageServiceTests 2>&1 | tail -5` — expect FAIL

- [ ] **Step 2: Create `AgentRoleCodable.swift`**

```swift
import Foundation

/// Portable, Codable representation of an AgentRole for skill package serialization.
/// Decodes the JSON-string fields (prioritiesData, etc.) into proper arrays.
struct AgentRoleCodable: Codable {
    var slug: String
    var versionTag: String
    var name: String
    var summary: String
    var roleDescription: String
    var category: String
    var systemPrompt: String
    var thinkingStyle: String
    var priorities: [String]
    var outputFormat: String
    var temperature: Double
    var negativeConstraints: [String]
    var pipelinePhases: [String]
    var projectScope: String?
    var domain: String?
    var parentSlug: String?

    /// Initialize from a live AgentRole, decoding its JSON string fields.
    init(from role: AgentRole) {
        slug = role.slug
        versionTag = role.versionTag
        name = role.name
        summary = role.summary
        roleDescription = role.roleDescription
        category = role.category
        systemPrompt = role.systemPrompt
        thinkingStyle = role.thinkingStyle
        priorities = role.priorities
        outputFormat = role.outputFormat
        temperature = role.temperature
        negativeConstraints = role.negativeConstraints
        pipelinePhases = role.pipelinePhases
        projectScope = role.projectScope
        domain = role.domain
        parentSlug = role.parentSlug
    }

    /// Produce an AgentRole from this codable snapshot.
    /// Always marks isBuiltin=false, isActive=true, usageCount=0.
    /// Recomputes promptHash from systemPrompt (don't trust the file).
    func toAgentRole() -> AgentRole {
        let role = AgentRole()
        role.slug = slug
        role.versionTag = versionTag
        role.name = name
        role.summary = summary
        role.roleDescription = roleDescription
        role.category = category
        role.systemPrompt = systemPrompt
        role.thinkingStyle = thinkingStyle
        role.priorities = priorities
        role.outputFormat = outputFormat
        role.temperature = temperature
        role.negativeConstraints = negativeConstraints
        role.pipelinePhases = pipelinePhases
        role.projectScope = projectScope
        role.domain = domain
        role.parentSlug = parentSlug
        role.promptHash = AgentRole.computePromptHash(for: systemPrompt)
        role.isBuiltin = false
        role.isActive = true
        role.autoGenerated = false
        role.usageCount = 0
        return role
    }
}
```

- [ ] **Step 3: Create `SkillPackageManifest.swift`**

```swift
import Foundation

struct SkillPackageManifest: Codable, Identifiable {
    var id: String { name }
    var name: String
    var version: String
    var description: String
    var author: String
    var projectScope: String?
    var domain: String?
    var roles: [String]    // role slugs
    var createdAt: Date
    var gusMinVersion: String

    private enum CodingKeys: String, CodingKey {
        case name, version, description, author, projectScope, domain, roles, createdAt, gusMinVersion
    }
}

enum CollisionStrategy: String, CaseIterable, Identifiable {
    case skip       // Keep existing, don't import
    case replace    // Deactivate existing, import new
    case rename     // Import with slug suffixed "-imported"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .skip:    "Skip (keep existing)"
        case .replace: "Replace (deactivate existing)"
        case .rename:  "Rename (add -imported suffix)"
        }
    }
}

struct ImportResult {
    var rolesImported: Int = 0
    var rolesSkipped: Int = 0
    var rolesReplaced: Int = 0
    var testPromptsImported: Int = 0
    var warnings: [String] = []
}

/// Codable snapshot of a CalibrationTestPrompt for skill package serialization.
struct TestPromptCodable: Codable {
    var domain: String
    var promptText: String
    var expectedBehavior: String?
    var targetRoleSlugs: [String]
    var projectScope: String?
    var difficulty: Int

    init(from prompt: CalibrationTestPrompt) {
        domain = prompt.domain
        promptText = prompt.promptText
        expectedBehavior = prompt.expectedBehavior
        targetRoleSlugs = prompt.targetRoleSlugs
        projectScope = prompt.projectScope
        difficulty = prompt.difficulty
    }

    func toPrompt() -> CalibrationTestPrompt {
        let p = CalibrationTestPrompt()
        p.domain = domain
        p.promptText = promptText
        p.expectedBehavior = expectedBehavior
        p.targetRoleSlugs = targetRoleSlugs
        p.projectScope = projectScope
        p.difficulty = difficulty
        return p
    }
}
```

- [ ] **Step 4: Run tests — expect PASS**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/SkillPackageServiceTests 2>&1 | tail -5`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/AgentRoleCodable.swift Gus/Models/SkillPackageManifest.swift GusTests/SkillPackageServiceTests.swift
git commit -m "feat(6C): AgentRoleCodable + SkillPackageManifest codable structs"
```

---

### Task 6: `SkillPackageService` — export

**Files:**
- Create: `Gus/Services/SkillPackageService.swift`

- [ ] **Step 1: Write failing test for export**

Add to `GusTests/SkillPackageServiceTests.swift`:

```swift
@Test func exportCreatesDirectoryWithManifest() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
    let ctx = ModelContext(container)

    let role = AgentRole()
    role.slug = "export-analyst"; role.name = "Export Analyst"; role.versionTag = "v1"
    role.systemPrompt = "You are an export analyst."
    role.promptHash = AgentRole.computePromptHash(for: role.systemPrompt)
    role.isActive = true; role.category = "review"
    ctx.insert(role)
    try ctx.save()

    let service = SkillPackageService(modelContext: ctx)
    let url = try await service.exportSkillPackage(
        roleSlugs: ["export-analyst"],
        name: "TestPack",
        description: "A test",
        includeTestPrompts: false
    )

    let manifestURL = url.appendingPathComponent("skill.json")
    #expect(FileManager.default.fileExists(atPath: manifestURL.path))

    let data = try Data(contentsOf: manifestURL)
    let manifest = try JSONDecoder().decode(SkillPackageManifest.self, from: data)
    #expect(manifest.roles.contains("export-analyst"))

    // Cleanup
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent().appendingPathComponent("TestPack"))
}
```

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/SkillPackageServiceTests/exportCreatesDirectoryWithManifest 2>&1 | tail -5` — expect FAIL

- [ ] **Step 2: Create `SkillPackageService.swift`**

```swift
import Foundation
import SwiftData
import os

actor SkillPackageService {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "SkillPackageService")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Storage

    static var skillsDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Gus/Skills", isDirectory: true)
    }

    // MARK: - Export

    func exportSkillPackage(
        roleSlugs: [String],
        name: String,
        description: String,
        includeTestPrompts: Bool = true
    ) async throws -> URL {
        // 1. Fetch active versions of each role
        let descriptor = FetchDescriptor<AgentRole>()
        let allRoles = (try? modelContext.fetch(descriptor)) ?? []
        let activeRoles = allRoles.filter { roleSlugs.contains($0.slug) && $0.isActive }

        guard !activeRoles.isEmpty else {
            throw SkillPackageError.noRolesFound(roleSlugs)
        }

        // 2. Determine output directory
        let packageDir = Self.skillsDirectory.appendingPathComponent(name, isDirectory: true)
        let rolesDir = packageDir.appendingPathComponent("roles", isDirectory: true)
        let promptsDir = packageDir.appendingPathComponent("test-prompts", isDirectory: true)

        try FileManager.default.createDirectory(at: rolesDir, withIntermediateDirectories: true)
        if includeTestPrompts {
            try FileManager.default.createDirectory(at: promptsDir, withIntermediateDirectories: true)
        }

        // 3. Write role JSON files
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        for role in activeRoles {
            let codable = AgentRoleCodable(from: role)
            let data = try encoder.encode(codable)
            let fileURL = rolesDir.appendingPathComponent("\(role.slug).json")
            try data.write(to: fileURL)
        }

        // 4. Write test prompt JSON files
        var promptSlugs: [String] = []
        if includeTestPrompts {
            let promptDescriptor = FetchDescriptor<CalibrationTestPrompt>()
            let allPrompts = (try? modelContext.fetch(promptDescriptor)) ?? []
            let relevantPrompts = allPrompts.filter { prompt in
                let targets = prompt.targetRoleSlugs
                return !targets.isEmpty && targets.contains(where: { roleSlugs.contains($0) })
            }
            for (idx, prompt) in relevantPrompts.enumerated() {
                let codable = TestPromptCodable(from: prompt)
                let data = try encoder.encode(codable)
                let fileURL = promptsDir.appendingPathComponent("prompt-\(idx + 1).json")
                try data.write(to: fileURL)
            }
            promptSlugs = relevantPrompts.flatMap { $0.targetRoleSlugs }
        }

        // 5. Generate SKILL.md
        let markdown = generateSkillMd(name: name, description: description, roles: activeRoles)
        try markdown.write(to: packageDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // 6. Write skill.json manifest
        let manifest = SkillPackageManifest(
            name: name,
            version: "1.0.0",
            description: description,
            author: ProcessInfo.processInfo.fullUserName,
            projectScope: activeRoles.first?.projectScope,
            domain: activeRoles.first?.domain,
            roles: activeRoles.map(\.slug),
            createdAt: Date(),
            gusMinVersion: "1.0.0"
        )
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: packageDir.appendingPathComponent("skill.json"))

        logger.info("Exported skill package '\(name)' with \(activeRoles.count) roles to \(packageDir.path)")
        return packageDir
    }

    // MARK: - SKILL.md Generation

    private func generateSkillMd(name: String, description: String, roles: [AgentRole]) -> String {
        var md = "# \(name)\n\n\(description)\n\n## Roles Included\n\n"
        md += "| Role | Category | Domain | Summary |\n"
        md += "|------|----------|--------|---------|\n"
        for role in roles.sorted(by: { $0.name < $1.name }) {
            let domain = role.domain ?? "—"
            let summary = role.summary.prefix(60)
            md += "| \(role.name) | \(role.category) | \(domain) | \(summary)... |\n"
        }
        md += "\n## Installation\n\nImport this skill pack via GUS Settings → Skills → Import.\n"
        return md
    }

    // MARK: - Import

    func importSkillPackage(
        from url: URL,
        collisionStrategy: CollisionStrategy = .skip
    ) async throws -> ImportResult {
        var result = ImportResult()

        // Unzip if .zip
        let packageDir: URL
        if url.pathExtension == "zip" {
            packageDir = try unzip(url)
        } else {
            packageDir = url
        }

        // Parse manifest
        let manifestURL = packageDir.appendingPathComponent("skill.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw SkillPackageError.missingManifest(packageDir)
        }
        let manifestData = try Data(contentsOf: manifestURL)
        let _ = try JSONDecoder().decode(SkillPackageManifest.self, from: manifestData)

        // Fetch existing active roles for collision detection
        let existingDescriptor = FetchDescriptor<AgentRole>()
        let existingRoles = (try? modelContext.fetch(existingDescriptor)) ?? []
        let activeSlugs = Set(existingRoles.filter(\.isActive).map(\.slug))

        // Import roles
        let rolesDir = packageDir.appendingPathComponent("roles")
        if FileManager.default.fileExists(atPath: rolesDir.path) {
            let roleFiles = try FileManager.default.contentsOfDirectory(at: rolesDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
            let decoder = JSONDecoder()
            for file in roleFiles {
                let data = try Data(contentsOf: file)
                let codable = try decoder.decode(AgentRoleCodable.self, from: data)
                let slug = codable.slug

                if activeSlugs.contains(slug) {
                    switch collisionStrategy {
                    case .skip:
                        result.rolesSkipped += 1
                        result.warnings.append("Skipped '\(slug)' — already exists")
                    case .replace:
                        // Deactivate existing
                        for existing in existingRoles.filter({ $0.slug == slug && $0.isActive }) {
                            existing.isActive = false
                        }
                        let role = codable.toAgentRole()
                        modelContext.insert(role)
                        result.rolesReplaced += 1
                    case .rename:
                        var modified = codable
                        modified = AgentRoleCodable(from: codable.toAgentRole()) // copy
                        let role = modified.toAgentRole()
                        role.slug = "\(slug)-imported"
                        role.name = "\(codable.name) (Imported)"
                        modelContext.insert(role)
                        result.rolesImported += 1
                    }
                } else {
                    let role = codable.toAgentRole()
                    modelContext.insert(role)
                    result.rolesImported += 1
                }
            }
        }

        // Import test prompts
        let promptsDir = packageDir.appendingPathComponent("test-prompts")
        if FileManager.default.fileExists(atPath: promptsDir.path) {
            let promptFiles = try FileManager.default.contentsOfDirectory(at: promptsDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
            let decoder = JSONDecoder()
            for file in promptFiles {
                let data = try Data(contentsOf: file)
                let codable = try decoder.decode(TestPromptCodable.self, from: data)
                modelContext.insert(codable.toPrompt())
                result.testPromptsImported += 1
            }
        }

        try? modelContext.save()
        logger.info("Imported: \(result.rolesImported) roles, \(result.rolesSkipped) skipped, \(result.rolesReplaced) replaced, \(result.testPromptsImported) prompts")
        return result
    }

    // MARK: - List Installed

    func installedPackages() -> [SkillPackageManifest] {
        let dir = Self.skillsDirectory
        guard let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        let decoder = JSONDecoder()
        return contents.compactMap { packageDir in
            let manifestURL = packageDir.appendingPathComponent("skill.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(SkillPackageManifest.self, from: data) else { return nil }
            return manifest
        }
    }

    /// Delete the package directory from disk. Imported roles are NOT removed from SwiftData.
    func deletePackage(named name: String) throws {
        let dir = Self.skillsDirectory.appendingPathComponent(name)
        try FileManager.default.removeItem(at: dir)
        logger.info("Deleted skill package '\(name)' from disk")
    }

    // MARK: - Private

    private func unzip(_ zipURL: URL) throws -> URL {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        // Use Process to call ditto (macOS built-in)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-xk", zipURL.path, dest.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw SkillPackageError.unzipFailed(zipURL)
        }
        // Find the first directory inside dest
        let contents = try FileManager.default.contentsOfDirectory(at: dest, includingPropertiesForKeys: [.isDirectoryKey])
        if let first = contents.first { return first }
        return dest
    }
}

// MARK: - Errors

enum SkillPackageError: Error, LocalizedError {
    case noRolesFound([String])
    case missingManifest(URL)
    case unzipFailed(URL)

    var errorDescription: String? {
        switch self {
        case .noRolesFound(let slugs): "No active roles found for slugs: \(slugs.joined(separator: ", "))"
        case .missingManifest(let url): "skill.json not found in \(url.lastPathComponent)"
        case .unzipFailed(let url): "Failed to unzip \(url.lastPathComponent)"
        }
    }
}

// CollisionStrategy rename helper needs access to AgentRoleCodable init
private extension AgentRoleCodable {
    init(from other: AgentRoleCodable) {
        self = other
    }
}
```

- [ ] **Step 3: Run export test — expect PASS**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/SkillPackageServiceTests/exportCreatesDirectoryWithManifest 2>&1 | tail -5`

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/SkillPackageService.swift
git commit -m "feat(6C): SkillPackageService with export, SKILL.md generation, and install list"
```

---

### Task 7: `SkillPackageService` — import + collision + round-trip test

- [ ] **Step 1: Write failing round-trip test**

Add to `GusTests/SkillPackageServiceTests.swift`:

```swift
@Test func importRoundTrip() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
    let ctx = ModelContext(container)

    let role = AgentRole()
    role.slug = "round-trip-role"; role.name = "Round Trip"; role.versionTag = "v1"
    role.systemPrompt = "You are a round trip."
    role.promptHash = AgentRole.computePromptHash(for: role.systemPrompt)
    role.isActive = true; role.category = "review"
    role.priorities = ["accuracy"]; role.negativeConstraints = ["No guessing"]
    ctx.insert(role); try ctx.save()

    let service = SkillPackageService(modelContext: ctx)
    let exportURL = try await service.exportSkillPackage(
        roleSlugs: ["round-trip-role"],
        name: "RoundTripPack",
        description: "Round trip test",
        includeTestPrompts: false
    )

    // Delete the original so we're importing fresh
    ctx.delete(role); try ctx.save()

    let result = try await service.importSkillPackage(from: exportURL, collisionStrategy: .skip)
    #expect(result.rolesImported == 1)
    #expect(result.rolesSkipped == 0)

    let descriptor = FetchDescriptor<AgentRole>(predicate: #Predicate { $0.slug == "round-trip-role" })
    let imported = (try? ctx.fetch(descriptor)) ?? []
    #expect(imported.count == 1)
    #expect(imported.first?.priorities == ["accuracy"])
    #expect(imported.first?.negativeConstraints == ["No guessing"])
    #expect(imported.first?.isBuiltin == false)

    // Cleanup
    try? FileManager.default.removeItem(at: exportURL)
}

@Test func importCollisionSkip() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
    let ctx = ModelContext(container)

    let existing = AgentRole()
    existing.slug = "collision-role"; existing.name = "Existing"; existing.versionTag = "v1"
    existing.systemPrompt = "Existing prompt"
    existing.promptHash = AgentRole.computePromptHash(for: "Existing prompt")
    existing.isActive = true; existing.category = "review"
    ctx.insert(existing); try ctx.save()

    // Make a package with the same slug
    let service = SkillPackageService(modelContext: ctx)
    let exportURL = try await service.exportSkillPackage(
        roleSlugs: ["collision-role"],
        name: "CollisionPack",
        description: "Collision test",
        includeTestPrompts: false
    )

    let result = try await service.importSkillPackage(from: exportURL, collisionStrategy: .skip)
    #expect(result.rolesSkipped == 1)
    #expect(result.rolesImported == 0)

    try? FileManager.default.removeItem(at: exportURL)
}

@Test func importCollisionRename() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
    let ctx = ModelContext(container)

    let existing = AgentRole()
    existing.slug = "rename-role"; existing.name = "Existing"; existing.versionTag = "v1"
    existing.systemPrompt = "Existing"
    existing.promptHash = AgentRole.computePromptHash(for: "Existing")
    existing.isActive = true; existing.category = "review"
    ctx.insert(existing); try ctx.save()

    let service = SkillPackageService(modelContext: ctx)
    let exportURL = try await service.exportSkillPackage(
        roleSlugs: ["rename-role"],
        name: "RenamePack",
        description: "Rename test",
        includeTestPrompts: false
    )

    let result = try await service.importSkillPackage(from: exportURL, collisionStrategy: .rename)
    #expect(result.rolesImported == 1)

    let descriptor = FetchDescriptor<AgentRole>(predicate: #Predicate { $0.slug == "rename-role-imported" })
    let renamed = (try? ctx.fetch(descriptor)) ?? []
    #expect(renamed.count == 1)

    try? FileManager.default.removeItem(at: exportURL)
}
```

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/SkillPackageServiceTests 2>&1 | tail -8` — all should pass (service already written)

- [ ] **Step 2: Fix any failures, then commit**

```bash
git add Gus/Services/SkillPackageService.swift GusTests/SkillPackageServiceTests.swift
git commit -m "test(6C): round-trip and collision strategy tests for SkillPackageService"
```

---

## Chunk 3: 6C — Skills Settings UI

### Task 8: `SkillsSettingsPane` — installed list + import

**Files:**
- Create: `Gus/Views/Settings/SkillsSettingsPane.swift`

- [ ] **Step 1: Create the pane**

```swift
import SwiftUI
import UniformTypeIdentifiers

struct SkillsSettingsPane: View {
    let skillPackageService: SkillPackageService

    @State private var installedPackages: [SkillPackageManifest] = []
    @State private var showImportPicker = false
    @State private var showImportPreview = false
    @State private var importURL: URL? = nil
    @State private var importResult: ImportResult? = nil
    @State private var collisionStrategy: CollisionStrategy = .skip
    @State private var isImporting = false
    @State private var importError: String? = nil
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                Text("Skills")
                    .font(.title2.bold())
                Spacer()
                Button {
                    showImportPicker = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }
            .padding()

            Divider()

            if installedPackages.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No skill packages installed")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("Import a .zip or folder containing a skill.json manifest.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(installedPackages) { package in
                        packageRow(package)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            // Drop target hint
            HStack {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(.secondary)
                Text("Drag a skill package (.zip or folder) here to import")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(isDropTargeted ? Color.accentColor.opacity(0.1) : Color.clear)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
        }
        .task { await loadPackages() }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.zip, .folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                importURL = url
                showImportPreview = true
            }
        }
        .sheet(isPresented: $showImportPreview) {
            importPreviewSheet
        }
    }

    // MARK: - Package Row

    @ViewBuilder
    private func packageRow(_ package: SkillPackageManifest) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(package.name)
                    .font(.headline)
                HStack(spacing: 8) {
                    Text("v\(package.version)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Text("\(package.roles.count) roles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let scope = package.projectScope {
                        Text(scope)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                Text(package.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button(role: .destructive) {
                Task {
                    try? await skillPackageService.deletePackage(named: package.name)
                    await loadPackages()
                }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Import Preview Sheet

    @ViewBuilder
    private var importPreviewSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Import Skill Package")
                    .font(.title3.bold())
                Spacer()
                Button("Cancel") { showImportPreview = false }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                if let url = importURL {
                    Text("From: \(url.lastPathComponent)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text("If imported roles already exist:")
                    .font(.subheadline.bold())

                Picker("Collision strategy", selection: $collisionStrategy) {
                    ForEach(CollisionStrategy.allCases) { strategy in
                        Text(strategy.label).tag(strategy)
                    }
                }
                .pickerStyle(.radioGroup)

                if let result = importResult {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Import complete").font(.headline)
                        Text("✓ \(result.rolesImported) roles imported")
                        if result.rolesSkipped > 0 { Text("⊘ \(result.rolesSkipped) skipped") }
                        if result.rolesReplaced > 0 { Text("↺ \(result.rolesReplaced) replaced") }
                        if result.testPromptsImported > 0 { Text("✓ \(result.testPromptsImported) test prompts imported") }
                        ForEach(result.warnings, id: \.self) { w in
                            Text("⚠ \(w)").foregroundStyle(.orange)
                        }
                    }
                    .font(.subheadline)
                }

                if let err = importError {
                    Text("Error: \(err)").foregroundStyle(.red).font(.subheadline)
                }
            }
            .padding()

            Spacer()

            HStack {
                Spacer()
                if importResult == nil {
                    Button("Import") {
                        performImport()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isImporting)
                } else {
                    Button("Done") {
                        showImportPreview = false
                        importResult = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .frame(width: 400, height: 380)
    }

    // MARK: - Actions

    private func loadPackages() async {
        installedPackages = await skillPackageService.installedPackages()
    }

    private func performImport() {
        guard let url = importURL else { return }
        isImporting = true
        importError = nil
        Task {
            do {
                let result = try await skillPackageService.importSkillPackage(from: url, collisionStrategy: collisionStrategy)
                importResult = result
                await loadPackages()
            } catch {
                importError = error.localizedDescription
            }
            isImporting = false
        }
    }

    private func handleDrop(providers: [any NSItemProvider]) -> Bool {
        // NOTE: NSItemProvider is not available via this spelling in strict concurrency.
        // Use the non-generic version:
        for provider in providers as [NSItemProvider] {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                DispatchQueue.main.async {
                    importURL = url
                    showImportPreview = true
                }
            }
        }
        return true
    }
}
```

- [ ] **Step 2: Build check**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|BUILD)"` — fix any compile errors, then expect `BUILD SUCCEEDED`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Settings/SkillsSettingsPane.swift
git commit -m "feat(6C): SkillsSettingsPane with installed list, import preview, drop target"
```

---

### Task 9: Export sheet in `SkillsSettingsPane`

The export sheet lets the user pick roles by checkbox and name the package.

- [ ] **Step 1: Add export state and sheet to `SkillsSettingsPane`**

Add these `@State` properties to `SkillsSettingsPane`:

```swift
@State private var showExportSheet = false
@State private var exportableRoles: [AgentRole] = []
@State private var selectedExportSlugs: Set<String> = []
@State private var exportName: String = ""
@State private var exportDescription: String = ""
@State private var exportIncludePrompts: Bool = true
@State private var isExporting: Bool = false
@State private var exportedURL: URL? = nil
@State private var exportError: String? = nil
```

Add `modelContext: ModelContext` property to the struct and in the toolbar add an Export button:

```swift
Button {
    loadExportableRoles()
    showExportSheet = true
} label: {
    Label("Export", systemImage: "square.and.arrow.up")
}
.buttonStyle(.bordered)
```

Add the export sheet modifier:

```swift
.sheet(isPresented: $showExportSheet) {
    exportSheet
}
```

Add the `exportSheet` computed view:

```swift
@ViewBuilder
private var exportSheet: some View {
    VStack(spacing: 0) {
        HStack {
            Text("Export Skill Package")
                .font(.title3.bold())
            Spacer()
            Button("Cancel") {
                showExportSheet = false
                exportedURL = nil
                exportError = nil
            }
        }
        .padding()
        Divider()

        if let url = exportedURL {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle).foregroundStyle(.green)
                Text("Exported to:").font(.headline)
                Text(url.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
                    }
                    Button("Done") { showExportSheet = false; exportedURL = nil }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Package Name", text: $exportName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Description", text: $exportDescription)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Include test prompts", isOn: $exportIncludePrompts)

                    Divider()

                    Text("Select Roles (\(selectedExportSlugs.count) selected)")
                        .font(.subheadline.bold())

                    ForEach(exportableRoles, id: \.id) { role in
                        HStack {
                            Toggle("", isOn: Binding(
                                get: { selectedExportSlugs.contains(role.slug) },
                                set: { if $0 { selectedExportSlugs.insert(role.slug) } else { selectedExportSlugs.remove(role.slug) } }
                            ))
                            .labelsHidden()
                            VStack(alignment: .leading) {
                                Text(role.name).font(.subheadline)
                                Text(role.slug).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let scope = role.projectScope {
                                Text(scope).font(.caption2).foregroundStyle(.blue)
                            }
                        }
                    }

                    if let err = exportError {
                        Text("Error: \(err)").foregroundStyle(.red).font(.caption)
                    }
                }
                .padding()
            }

            Divider()
            HStack {
                Spacer()
                Button("Export") { performExport() }
                    .buttonStyle(.borderedProminent)
                    .disabled(exportName.isEmpty || selectedExportSlugs.isEmpty || isExporting)
            }
            .padding()
        }
    }
    .frame(width: 440, height: 520)
}

private func loadExportableRoles() {
    let descriptor = FetchDescriptor<AgentRole>(
        predicate: #Predicate<AgentRole> { $0.isActive == true },
        sortBy: [SortDescriptor(\.name)]
    )
    exportableRoles = (try? modelContext.fetch(descriptor)) ?? []
}

private func performExport() {
    isExporting = true
    exportError = nil
    Task {
        do {
            let url = try await skillPackageService.exportSkillPackage(
                roleSlugs: Array(selectedExportSlugs),
                name: exportName,
                description: exportDescription,
                includeTestPrompts: exportIncludePrompts
            )
            exportedURL = url
            await loadPackages()
        } catch {
            exportError = error.localizedDescription
        }
        isExporting = false
    }
}
```

Update `SkillsSettingsPane` initializer to accept `modelContext`:
```swift
let skillPackageService: SkillPackageService
let modelContext: ModelContext
```

- [ ] **Step 2: Build check**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|BUILD)"`

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Settings/SkillsSettingsPane.swift
git commit -m "feat(6C): export sheet with role picker, name, description, and Finder reveal"
```

---

### Task 10: Wire Skills section into `SettingsView`

**Files:**
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Add `.skills` to `SettingsSection`**

In `SettingsView.swift`:

Add after `.calibration = "Calibration"`:
```swift
case skills = "Skills"
```

Add icon:
```swift
case .skills: "puzzlepiece.extension"
```

Add property to `SettingsView`:
```swift
var skillPackageService: SkillPackageService?
```

Add case in the switch:
```swift
case .skills:
    if let sps = skillPackageService, let ctx = modelContext {
        SkillsSettingsPane(skillPackageService: sps, modelContext: ctx)
    } else {
        Text("Skills unavailable").foregroundStyle(.secondary)
    }
```

- [ ] **Step 2: Wire in `GusApp.swift`**

In `GusApp.swift`, create `SkillPackageService` (it needs a `ModelContext` — use the same pattern as other services):

```swift
private var skillPackageService: SkillPackageService?
```

In `init()`, after the other services are created:
```swift
let skillCtx = ModelContext(sharedModelContainer)
skillPackageService = SkillPackageService(modelContext: skillCtx)
```

Pass to `SettingsView`:
```swift
vm.settingsView.skillPackageService = skillPackageService
```

(Follow the same pattern used for `roleCalibrationEngine` passing.)

- [ ] **Step 3: Build + test**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|BUILD)"` — expect `BUILD SUCCEEDED`

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5` — expect all pass

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Settings/SettingsView.swift Gus/GusApp.swift
git commit -m "feat(6C): Skills settings section wired in SettingsView and GusApp"
```

---

## Chunk 4: 6D — Project Config Service + UI

### Task 11: `ProjectConfigManifest` + `ProjectConfigService`

**Files:**
- Create: `Gus/Models/ProjectConfigManifest.swift`
- Create: `Gus/Services/ProjectConfigService.swift`

- [ ] **Step 1: Write failing tests**

Create `GusTests/ProjectConfigServiceTests.swift`:

```swift
import Testing
import Foundation
import SwiftData
@testable import Gus

struct ProjectConfigServiceTests {

    @Test func exportCreatesProjectJson() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
        let ctx = ModelContext(container)

        // Seed a role with projectScope matching the project slug
        let role = AgentRole()
        role.slug = "proj-role"; role.name = "Project Role"; role.versionTag = "v1"
        role.systemPrompt = "You are a project role."
        role.promptHash = AgentRole.computePromptHash(for: role.systemPrompt)
        role.isActive = true; role.category = "review"
        role.projectScope = "testproject"
        ctx.insert(role); try ctx.save()

        let skillService = SkillPackageService(modelContext: ctx)
        let projectService = ProjectConfigService(skillPackageService: skillService, modelContext: ctx)

        let url = try await projectService.exportProjectConfig(
            projectSlug: "testproject",
            projectName: "Test Project",
            projectPath: "/tmp"
        )

        let projectJSON = url.appendingPathComponent("project.json")
        #expect(FileManager.default.fileExists(atPath: projectJSON.path))

        let data = try Data(contentsOf: projectJSON)
        let manifest = try JSONDecoder().decode(ProjectConfigManifest.self, from: data)
        #expect(manifest.slug == "testproject")
        #expect(!manifest.skillPackages.isEmpty)

        // Cleanup
        try? FileManager.default.removeItem(at: url)
    }
}
```

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/ProjectConfigServiceTests 2>&1 | tail -5` — expect FAIL

- [ ] **Step 2: Create `ProjectConfigManifest.swift`**

```swift
import Foundation

struct ProjectConfigManifest: Codable {
    var name: String
    var slug: String
    var description: String
    var techStack: [String]
    var skillPackages: [String]   // package names bundled in skills/ subdirectory
    var exportedAt: Date
    var gusMinVersion: String
}
```

- [ ] **Step 3: Create `ProjectConfigService.swift`**

```swift
import Foundation
import SwiftData
import os

actor ProjectConfigService {
    private let skillPackageService: SkillPackageService
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "ProjectConfigService")

    init(skillPackageService: SkillPackageService, modelContext: ModelContext) {
        self.skillPackageService = skillPackageService
        self.modelContext = modelContext
    }

    // MARK: - Export

    func exportProjectConfig(
        projectSlug: String,
        projectName: String,
        projectPath: String
    ) async throws -> URL {
        // Output directory: ~/Library/Application Support/Gus/ProjectConfigs/{slug}/
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let outputDir = support
            .appendingPathComponent("Gus/ProjectConfigs/\(projectSlug)", isDirectory: true)
        let skillsSubdir = outputDir.appendingPathComponent("skills", isDirectory: true)
        try FileManager.default.createDirectory(at: skillsSubdir, withIntermediateDirectories: true)

        // 1. Find all active roles with this projectScope
        let descriptor = FetchDescriptor<AgentRole>()
        let allRoles = (try? modelContext.fetch(descriptor)) ?? []
        let projectRoles = allRoles.filter { $0.projectScope == projectSlug && $0.isActive }
        let roleSlugs = projectRoles.map(\.slug)

        var packageNames: [String] = []

        if !roleSlugs.isEmpty {
            // 2. Export as a skill package
            let packageName = "\(projectSlug)-specialists"
            let exportedPackageURL = try await skillPackageService.exportSkillPackage(
                roleSlugs: roleSlugs,
                name: packageName,
                description: "\(projectName) role specialists",
                includeTestPrompts: true
            )
            // Copy into our bundle's skills/ subdirectory
            let dest = skillsSubdir.appendingPathComponent(packageName, isDirectory: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: exportedPackageURL, to: dest)
            packageNames.append(packageName)
        }

        // 3. Copy MCP config if present
        let mcpSource = URL(fileURLWithPath: projectPath).appendingPathComponent(".gus/mcp.json")
        if FileManager.default.fileExists(atPath: mcpSource.path) {
            let mcpDest = outputDir.appendingPathComponent("mcp-config.json")
            try? FileManager.default.copyItem(at: mcpSource, to: mcpDest)
            logger.info("Bundled MCP config from \(mcpSource.path)")
        }

        // 4. Write project.json
        let manifest = ProjectConfigManifest(
            name: projectName,
            slug: projectSlug,
            description: "\(projectName) project configuration",
            techStack: [],
            skillPackages: packageNames,
            exportedAt: Date(),
            gusMinVersion: "1.0.0"
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: outputDir.appendingPathComponent("project.json"))

        logger.info("Exported project config for '\(projectSlug)' to \(outputDir.path)")
        return outputDir
    }

    // MARK: - Import

    func importProjectConfig(
        from url: URL,
        projectPath: String,
        collisionStrategy: CollisionStrategy = .skip
    ) async throws -> ProjectImportResult {
        // Parse project.json
        let manifestURL = url.appendingPathComponent("project.json")
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(ProjectConfigManifest.self, from: manifestData)

        var rolesTotal = ImportResult()

        // Import skill packages
        let skillsDir = url.appendingPathComponent("skills")
        if FileManager.default.fileExists(atPath: skillsDir.path) {
            let packages = (try? FileManager.default.contentsOfDirectory(at: skillsDir, includingPropertiesForKeys: nil)) ?? []
            for packageDir in packages {
                let result = try await skillPackageService.importSkillPackage(from: packageDir, collisionStrategy: collisionStrategy)
                rolesTotal.rolesImported += result.rolesImported
                rolesTotal.rolesSkipped += result.rolesSkipped
                rolesTotal.rolesReplaced += result.rolesReplaced
                rolesTotal.testPromptsImported += result.testPromptsImported
                rolesTotal.warnings += result.warnings
            }
        }

        // Restore MCP config (with user confirmation implied by calling this method)
        let mcpBundle = url.appendingPathComponent("mcp-config.json")
        var mcpRestored = false
        if FileManager.default.fileExists(atPath: mcpBundle.path) {
            let mcpDest = URL(fileURLWithPath: projectPath).appendingPathComponent(".gus/mcp.json")
            try? FileManager.default.createDirectory(at: mcpDest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: mcpBundle, to: mcpDest)
            mcpRestored = true
        }

        logger.info("Imported project config '\(manifest.name)': \(rolesTotal.rolesImported) roles")
        return ProjectImportResult(importResult: rolesTotal, mcpRestored: mcpRestored, projectName: manifest.name)
    }
}

struct ProjectImportResult {
    var importResult: ImportResult
    var mcpRestored: Bool
    var projectName: String
}
```

- [ ] **Step 4: Run tests — expect PASS**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/ProjectConfigServiceTests 2>&1 | tail -5`

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/ProjectConfigManifest.swift Gus/Services/ProjectConfigService.swift GusTests/ProjectConfigServiceTests.swift
git commit -m "feat(6D): ProjectConfigManifest + ProjectConfigService with export/import"
```

---

### Task 12: Export/Import buttons on `ProjectSettingsView`

**Files:**
- Modify: `Gus/Views/MainWindow/ProjectSettingsView.swift`

- [ ] **Step 1: Read the existing file to understand its structure**

Read `Gus/Views/MainWindow/ProjectSettingsView.swift` and identify where to add the export/import buttons (likely near the bottom, in an "Advanced" or separate section).

- [ ] **Step 2: Add export/import state and buttons**

Add properties:

```swift
var projectConfigService: ProjectConfigService?
@State private var isExportingConfig = false
@State private var exportConfigURL: URL? = nil
@State private var exportConfigError: String? = nil
@State private var showImportConfigPicker = false
@State private var importConfigResult: ProjectImportResult? = nil
```

Add a "Project Config" section at the bottom of the form/scroll view (before the closing `}`):

```swift
// Project Config Export/Import
Section("Project Config") {
    VStack(alignment: .leading, spacing: 8) {
        Text("Bundle all project roles and MCP config into a portable package.")
            .font(.caption)
            .foregroundStyle(.secondary)

        HStack(spacing: 12) {
            Button {
                exportConfig()
            } label: {
                Label("Export Config", systemImage: "square.and.arrow.up")
            }
            .disabled(isExportingConfig || projectConfigService == nil)

            Button {
                showImportConfigPicker = true
            } label: {
                Label("Import Config", systemImage: "square.and.arrow.down")
            }
            .disabled(projectConfigService == nil)
        }

        if let url = exportConfigURL {
            HStack {
                Image(systemName: "checkmark.circle").foregroundStyle(.green)
                Text("Exported")
                Button("Show in Finder") {
                    NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.accentColor)
            }
            .font(.caption)
        }

        if let err = exportConfigError {
            Text("Error: \(err)").font(.caption).foregroundStyle(.red)
        }

        if let result = importConfigResult {
            Text("✓ Imported '\(result.projectName)': \(result.importResult.rolesImported) roles")
                .font(.caption)
                .foregroundStyle(.green)
        }
    }
}
.fileImporter(
    isPresented: $showImportConfigPicker,
    allowedContentTypes: [.folder, .zip],
    allowsMultipleSelection: false
) { result in
    if case .success(let urls) = result, let url = urls.first {
        importConfig(from: url)
    }
}
```

Add helper methods:

```swift
private func exportConfig() {
    guard let service = projectConfigService else { return }
    isExportingConfig = true
    exportConfigError = nil
    exportConfigURL = nil
    Task {
        do {
            let url = try await service.exportProjectConfig(
                projectSlug: project.name.lowercased().replacingOccurrences(of: " ", with: ""),
                projectName: project.name,
                projectPath: project.localFolderPath
            )
            exportConfigURL = url
        } catch {
            exportConfigError = error.localizedDescription
        }
        isExportingConfig = false
    }
}

private func importConfig(from url: URL) {
    guard let service = projectConfigService else { return }
    importConfigResult = nil
    Task {
        let result = try? await service.importProjectConfig(
            from: url,
            projectPath: project.localFolderPath
        )
        importConfigResult = result
    }
}
```

- [ ] **Step 3: Wire `projectConfigService` from wherever `ProjectSettingsView` is instantiated**

Search for `ProjectSettingsView(` and pass `projectConfigService:`. In `GusApp.swift` or wherever the view model holds the reference:

```swift
private var projectConfigService: ProjectConfigService?
// In init(), after skillPackageService is created:
if let sps = skillPackageService {
    let projCtx = ModelContext(sharedModelContainer)
    projectConfigService = ProjectConfigService(skillPackageService: sps, modelContext: projCtx)
}
```

Then pass it through to wherever `ProjectSettingsView` is constructed (follow the existing pattern for how other services reach this view).

- [ ] **Step 4: Build + all tests**

Run: `xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|BUILD)"` — expect `BUILD SUCCEEDED`

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -5` — expect all pass

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/MainWindow/ProjectSettingsView.swift Gus/GusApp.swift
git commit -m "feat(6D): export/import project config buttons on ProjectSettingsView"
```

---

## Chunk 5: Final Tests + Merge

### Task 13: Additional edge-case tests

**Files:**
- Modify: `GusTests/AgentRoleVersioningTests.swift`
- Modify: `GusTests/SkillPackageServiceTests.swift`
- Modify: `GusTests/ProjectConfigServiceTests.swift`

- [ ] **Step 1: Add edge-case tests for 5C**

```swift
// In AgentRoleVersioningTests.swift

@Test func revertDoesNotAllowMultipleActiveVersions() throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, configurations: config)
    let ctx = ModelContext(container)

    // Three versions of same slug, v3 currently active
    let v1 = AgentRole(); v1.slug = "multi-active"; v1.versionTag = "v1"; v1.isActive = false
    v1.systemPrompt = "v1"; v1.promptHash = AgentRole.computePromptHash(for: "v1")
    let v2 = AgentRole(); v2.slug = "multi-active"; v2.versionTag = "v2"; v2.isActive = false
    v2.systemPrompt = "v2"; v2.promptHash = AgentRole.computePromptHash(for: "v2")
    let v3 = AgentRole(); v3.slug = "multi-active"; v3.versionTag = "v3"; v3.isActive = true
    v3.systemPrompt = "v3"; v3.promptHash = AgentRole.computePromptHash(for: "v3")
    ctx.insert(v1); ctx.insert(v2); ctx.insert(v3); try ctx.save()

    let vm = AgentRoleGalleryViewModel(modelContext: ctx)
    vm.revertToVersion(v1, auditLedger: nil)

    let activeVersions = vm.versionHistory(for: "multi-active").filter { $0.isActive }
    #expect(activeVersions.count == 1)
    #expect(activeVersions.first?.versionTag == "v1")
}

@Test func diffSummaryAllFieldsDifferent() {
    let old = AgentRole()
    old.systemPrompt = "Old"; old.promptHash = AgentRole.computePromptHash(for: "Old")
    old.temperature = 0.3; old.category = "review"
    old.negativeConstraints = ["A"]; old.pipelinePhases = ["plan"]

    let new = AgentRole()
    new.systemPrompt = "New"; new.promptHash = AgentRole.computePromptHash(for: "New")
    new.temperature = 0.9; new.category = "execution"
    new.negativeConstraints = ["B"]; new.pipelinePhases = ["verify"]

    let vm = AgentRoleGalleryViewModel.__testMake()
    let changes = vm.diffSummary(old: old, new: new)
    #expect(changes.count == 5) // prompt, temp, constraints, phases, category
}
```

- [ ] **Step 2: Add edge-case test for skill package with test prompts**

```swift
// In SkillPackageServiceTests.swift

@Test func exportIncludesTestPromptsForTargetedRoles() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
    let ctx = ModelContext(container)

    let role = AgentRole()
    role.slug = "prompt-test-role"; role.name = "Prompt Test"; role.versionTag = "v1"
    role.systemPrompt = "Test"; role.promptHash = AgentRole.computePromptHash(for: "Test")
    role.isActive = true; role.category = "review"
    ctx.insert(role)

    let prompt = CalibrationTestPrompt()
    prompt.domain = "engineering"
    prompt.promptText = "Test the code"
    prompt.targetRoleSlugs = ["prompt-test-role"]
    ctx.insert(prompt)
    try ctx.save()

    let service = SkillPackageService(modelContext: ctx)
    let url = try await service.exportSkillPackage(
        roleSlugs: ["prompt-test-role"],
        name: "PromptTestPack",
        description: "Prompt test",
        includeTestPrompts: true
    )

    let promptsDir = url.appendingPathComponent("test-prompts")
    let promptFiles = (try? FileManager.default.contentsOfDirectory(at: promptsDir, includingPropertiesForKeys: nil)) ?? []
    #expect(promptFiles.count == 1)

    try? FileManager.default.removeItem(at: url)
}
```

- [ ] **Step 3: Run full test suite**

Run: `xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | grep -E "(Passed|Failed|error:)" | tail -10`

Expected: All tests pass, 0 failures.

- [ ] **Step 4: Commit all tests**

```bash
git add GusTests/AgentRoleVersioningTests.swift GusTests/SkillPackageServiceTests.swift GusTests/ProjectConfigServiceTests.swift
git commit -m "test(5C/6C/6D): edge-case tests for revert, diff, skill package with prompts"
```

---

### Task 14: Final build verification + merge

- [ ] **Step 1: Full clean build**

```bash
xcodebuild clean -scheme Gus 2>&1 | tail -3
xcodebuild -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "(error:|warning:|BUILD)"
```

Expected: `BUILD SUCCEEDED`, zero errors.

- [ ] **Step 2: Full test run**

```bash
xcodebuild test -scheme Gus -destination 'platform=macOS' 2>&1 | tail -8
```

Expected: All tests pass.

- [ ] **Step 3: Merge to main**

```bash
git checkout main
git merge feature/5c-6c-6d-versioning-skills-packages --no-ff -m "feat: agent config versioning UI, skills packages, project config export/import"
git push
```

---

## Notes for Implementor

### Swift 6 Actor Isolation Reminders
- `SkillPackageService` and `ProjectConfigService` are actors — callers must `await` all method calls
- `AgentRoleCodable` and the manifest structs are plain `Codable` structs (`Sendable` by default)
- Do NOT access `@Model` properties across actor boundaries — always pass snapshots (`AgentRoleCodable`) instead of live model objects

### SwiftData in Tests
All tests use `ModelConfiguration(isStoredInMemoryOnly: true)` — never write to disk in tests.

### The `CollisionStrategy.rename` branch
The `AgentRoleCodable` copy extension in `SkillPackageService` is a workaround since `AgentRoleCodable` is a struct (value type). If the extension causes a "redundant conformance" error, just inline the copy: `var modified = codable` then mutate after `toAgentRole()`.

### `ProjectSettingsView` Wiring
Run `grep -rn "ProjectSettingsView(" Gus/` to find all call sites before adding the new parameter to avoid missed initializations.

### Drag-and-Drop `NSItemProvider`
The `handleDrop` method uses `NSItemProvider` directly (not generic). In Swift 6 strict concurrency mode, wrap the callback body in `@Sendable` if the compiler complains: `provider.loadItem(...) { @Sendable item, _ in ... }`.
