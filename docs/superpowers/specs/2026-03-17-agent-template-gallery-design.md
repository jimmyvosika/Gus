# Agent Template Gallery (4F) Design Spec

## Goal

Structured, versioned agent roles as SwiftData models with a gallery UI and pipeline integration — so each pipeline phase uses a well-defined behavioral template that the future calibration system can score per-model.

## Context

GUS's pipeline executes tasks through multiple phases (research, planning, implementation, review, etc.) but currently uses a single personality or no role-specific behavior per phase. The council system has `AgentPersonality` for deliberation personas, but pipeline execution needs its own concept: **roles** that define how to behave during each phase, not who is thinking about the problem.

The calibration system (future feature) will test model × role compatibility. The role slugs defined here are the exact slugs calibration will test against — naming alignment is intentional and critical.

### Coexistence with AgentPersonality

- **AgentPersonality** = council deliberation personas (who thinks about the problem from which angle)
- **AgentRole** = pipeline execution templates (how to execute each phase)
- They coexist. No coupling between them now.
- Long-term: calibration tests model × role, and the council system can pull from calibrated roles instead of its own personality definitions. But that's a future concern.

---

## Data Model

### RoleCategory (`Gus/Models/AgentRole.swift`)

```swift
enum RoleCategory: String, Codable, CaseIterable, Sendable {
    case investigation
    case planning
    case execution
    case review
    case communication
    case meta

    var label: String { ... }
    var icon: String { ... }  // SF Symbol
}
```

### AgentRole (`Gus/Models/AgentRole.swift`)

SwiftData `@Model` with all properties defaulted for lightweight migration safety.

```swift
@Model
final class AgentRole {
    var id: UUID = UUID()
    var slug: String = ""                    // kebab-case, e.g. "code-surgeon"
    var versionTag: String = "v1"            // slug+versionTag = composite key
    var name: String = ""                    // display name
    var summary: String = ""                 // one-liner for gallery card
    var roleDescription: String = ""         // longer description for detail sheet
    var category: String = ""                // RoleCategory rawValue
    var systemPrompt: String = ""
    var thinkingStyle: String = ""
    var prioritiesData: String = "[]"         // JSON-encoded [String] — "[]" not "" for clean decode
    var outputFormat: String = ""
    var temperature: Double = 0.7
    var negativeConstraintsData: String = "[]" // JSON-encoded [String]
    var pipelinePhasesData: String = "[]"      // JSON-encoded [String]
    var promptHash: String = ""              // SHA256 of systemPrompt for change detection
    var isBuiltin: Bool = false
    var isActive: Bool = true                // only one version of a slug active at a time
    var usageCount: Int = 0
    var createdAt: Date = Date()
}
```

Computed property accessors decode JSON strings so the rest of the codebase works with `[String]`:

```swift
var priorities: [String] {
    get { (try? JSONDecoder().decode([String].self, from: Data(prioritiesData.utf8))) ?? [] }
    set { prioritiesData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
}

var negativeConstraints: [String] {
    get { (try? JSONDecoder().decode([String].self, from: Data(negativeConstraintsData.utf8))) ?? [] }
    set { negativeConstraintsData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
}

var pipelinePhases: [String] {
    get { (try? JSONDecoder().decode([String].self, from: Data(pipelinePhasesData.utf8))) ?? [] }
    set { pipelinePhasesData = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
}

var roleCategory: RoleCategory {
    get { RoleCategory(rawValue: category) ?? .execution }
    set { category = newValue.rawValue }
}
```

`promptHash` is computed on save via `SHA256` of `systemPrompt` — enables change detection without diffing full prompt text.

---

## 10 Seed Roles

These slugs are locked — the calibration system will reference them by slug.

| # | Slug | Name | Category | Temp | Summary |
|---|------|------|----------|------|---------|
| 1 | `code-surgeon` | Code Surgeon | execution | 0.3 | Precise, minimal code changes with full justification |
| 2 | `skeptical-reviewer` | Skeptical Reviewer | review | 0.4 | Reviews plans, architecture, and code — must find at least 3 weaknesses |
| 3 | `deep-researcher` | Deep Researcher | investigation | 0.5 | Thorough investigation with source citations and confidence levels |
| 4 | `task-decomposer` | Task Decomposer | planning | 0.5 | Breaks tasks into subtasks with dependency ordering and effort estimates |
| 5 | `systems-architect` | Systems Architect | planning | 0.6 | High-level design decisions with trade-off analysis |
| 6 | `security-auditor` | Security Auditor | review | 0.3 | Thinks like an attacker, refuses out-of-scope tasks |
| 7 | `documentation-writer` | Documentation Writer | communication | 0.6 | Clear documentation and user-facing content |
| 8 | `stakeholder-translator` | Stakeholder Translator | communication | 0.7 | Writes WhatsApp/Slack/email updates, matches depth to channel |
| 9 | `test-strategist` | Test Strategist | review | 0.4 | Test design: happy path, edge cases, coverage analysis |
| 10 | `cost-optimizer` | Cost Optimizer | meta | 0.4 | Evaluates whether a task justifies its model cost |

Each role has a full `systemPrompt`, `thinkingStyle`, `priorities`, `negativeConstraints`, `outputFormat`, and `pipelinePhases` defined in the seeder.

### Behavioral Boundaries

- **code-surgeon** is language-agnostic — works on Swift, Python, TypeScript, whatever the project needs. Calibration produces project-scoped scores (e.g., scores 95 on Swift for GUS, 88 on React Native for TrueFood) but the role itself doesn't assume a language.
- **skeptical-reviewer** is broader than code review — reviews plans, architecture, documentation. Key behavioral rule: must find at least 3 weaknesses, must approve strong work clearly.
- **security-auditor** must think like an attacker, refuse out-of-scope tasks. One of the hardest roles for local models — calibration data matters most here.
- **stakeholder-translator** matches depth to channel (WhatsApp = brief, email = detailed, Slack = contextual).
- **cost-optimizer** evaluates model cost justification — the meta-coordination function is what the pipeline coordinator already does.

---

## Version Management

### Edit Flow

1. User edits a role's systemPrompt (or other fields) in the editor sheet
2. System creates a new `AgentRole` with incremented `versionTag` (v1 → v2 → v3)
3. Old version's `isActive` set to `false`
4. New version's `isActive` set to `true`
5. `promptHash` recomputed from new systemPrompt

### Pruning

Keep last 20 versions per slug. When creating version 21+, delete the oldest inactive version. Built-in seed versions are never deleted (only deactivated).

### Duplicate & Customize

Creates a new role with a different slug (e.g., `code-surgeon-swift`) based on the source role's fields. This is a new role, not a new version — it gets its own version history.

---

## Gallery UI

### Progressive Disclosure

1. **Gallery View** (`AgentRoleGalleryView`) — grid/list of summary cards, filterable by category tabs
2. **Detail Sheet** (`AgentRoleDetailSheet`) — full description, thinking style, priorities, negative constraints, pipeline phases, temperature, version history list
3. **Editor Sheet** (`AgentRoleEditorSheet`) — edit systemPrompt with save-as-new-version

### Summary Card (`AgentRoleCardView`)

- Category icon (SF Symbol from `RoleCategory.icon`)
- Role name
- Summary one-liner
- Usage count badge (if > 0)
- Active/inactive indicator

### Detail Sheet

- Full `roleDescription`
- Thinking style
- Priorities list
- Negative constraints list
- Pipeline phases tags
- Temperature slider (read-only in detail, editable in editor)
- Version history: list of versions with dates, tap to view old prompts
- Buttons: "Edit Prompt", "Duplicate & Customize", toggle active/inactive

### Editor Sheet

- TextEditor for systemPrompt
- Temperature slider
- Priorities / negative constraints list editors
- "Save as New Version" button (creates v2, v3, etc.)
- "Cancel" to discard changes

### Built-in Role Behavior

- Built-in roles cannot be deleted
- Editing a built-in role's prompt creates a custom version (v2) — the original v1 stays as an inactive reference
- "Reset to Default" restores the built-in v1 as active

---

## Pipeline Integration

### How AgentPipeline Uses Roles

When `AgentPipeline` creates an LLM call for a step:

1. Determine the current pipeline phase (string, e.g., "research", "implementation", "review")
2. Query active `AgentRole` where `pipelinePhasesData` contains the current phase and `isActive == true`
3. If found: prepend role's `systemPrompt` to the enriched prompt, use role's `temperature` for the LLM call
4. If not found: fall back to existing `activePersonality` behavior (no change)
5. After step completes: increment `usageCount` on the used role

This layers on top of the existing personality system. No breaking changes.

### Wiring

`AgentPipeline` gets a new optional property:
```swift
var roleModelContext: ModelContext?  // for SwiftData role queries (separate from pipeline's private modelContext)
```

New helper method:
```swift
func roleForPhase(_ phase: String) -> AgentRole?
```

Queries SwiftData for active role matching the phase. Returns nil if no match (graceful fallback).

---

## Seeding

### `AgentRoleSeeder`

Static struct with a `seedIfNeeded(context:)` method.

1. Count existing `AgentRole` where `isBuiltin == true`
2. If count == 0: insert all 10 seed roles
3. If count > 0: no-op (roles already seeded)

Called from `GusApp` on launch, after SwiftData container is ready.

Future: when seed definitions change between app versions, compare `promptHash` to detect updates and offer to reset built-in roles. Not needed for initial implementation.

---

## Files Summary

### New Files
| File | Purpose |
|------|---------|
| `Gus/Models/AgentRole.swift` | SwiftData @Model + RoleCategory enum + computed accessors |
| `Gus/Services/AgentRoleSeeder.swift` | Seeds 10 built-in roles on first launch |
| `Gus/ViewModels/AgentRoleGalleryViewModel.swift` | Gallery state: filtering, version management, CRUD |
| `Gus/Views/Settings/AgentRoleGalleryView.swift` | Main gallery view with category tabs |
| `Gus/Views/Settings/AgentRoleCardView.swift` | Summary card component |
| `Gus/Views/Settings/AgentRoleDetailSheet.swift` | Detail sheet with version history |
| `Gus/Views/Settings/AgentRoleEditorSheet.swift` | Prompt editor with save-as-new-version |
| `GusTests/AgentRoleTests.swift` | Model, seeder, version management, pipeline integration tests |

### Modified Files
| File | Change |
|------|--------|
| `Gus/Services/AgentPipeline.swift` | Add `modelContext`, `roleForPhase(_:)`, use role in prompt building |
| `Gus/GusApp.swift` | Add `AgentRole` to SwiftData schema, call seeder, wire gallery to settings |
| `Gus/Views/Settings/SettingsView.swift` | Add "Agent Roles" tab/section linking to gallery |
| `project.yml` | Add new source files |

---

## Testing Strategy

- **AgentRole model tests**: computed property accessors for priorities, negativeConstraints, pipelinePhases round-trip correctly; roleCategory computed property works; promptHash generation is deterministic
- **Seeder tests**: seeds 10 roles on empty context; no-op on non-empty context; all seed roles have correct slugs, categories, non-empty systemPrompts
- **Version management tests**: creating new version increments versionTag; old version deactivated; pruning keeps max 20; duplicate creates new slug
- **Pipeline integration tests**: roleForPhase returns matching active role; returns nil for unmatched phase; falls back gracefully; usageCount incremented after use
- **Gallery ViewModel tests**: category filtering; active/inactive toggle; version history sorted by date

Expected: ~25-30 tests in 1 test file.

---

## Known Limitations

- **No calibration integration yet** — roles are calibration-ready (slugs locked, promptHash for change detection) but actual calibration scoring is a future feature.
- **Pipeline phase strings are not validated** — pipelinePhases uses `[String]` not a typed enum, since pipeline phase names may evolve. The seeder uses consistent strings.
- **No role-to-role dependencies** — a role can't declare "run after security-auditor." Pipeline orchestration handles ordering, not roles.
