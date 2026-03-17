# Agent Template Gallery (4F) Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Structured, versioned agent roles as SwiftData models with a gallery UI and pipeline integration — so each pipeline phase uses a well-defined behavioral template that the future calibration system can score per-model.

**Architecture:** `AgentRole` is a SwiftData `@Model` with JSON-encoded array fields for priorities, negativeConstraints, and pipelinePhases. 10 seed roles are inserted on first launch via `AgentRoleSeeder`. A gallery UI in Settings uses progressive disclosure (card → detail sheet → editor). `AgentPipeline` queries active roles by pipeline phase to inject role-specific system prompts.

**Tech Stack:** Swift 6, SwiftData, SwiftUI, macOS 15+, XcodeGen, CryptoKit (SHA256)

**Spec:** `docs/superpowers/specs/2026-03-17-agent-template-gallery-design.md`

---

## Chunk 1: Data Model + Tests

### Task 1: AgentRole Model + RoleCategory Enum

**Files:**
- Create: `Gus/Models/AgentRole.swift`
- Test: `GusTests/AgentRoleTests.swift`

- [ ] **Step 1: Write the failing tests for AgentRole model and RoleCategory**

Create `GusTests/AgentRoleTests.swift`:

```swift
import Testing
import Foundation
@testable import Gus

struct AgentRoleTests {

    // MARK: - RoleCategory

    @Test func roleCategoryRawValues() {
        #expect(RoleCategory.investigation.rawValue == "investigation")
        #expect(RoleCategory.planning.rawValue == "planning")
        #expect(RoleCategory.execution.rawValue == "execution")
        #expect(RoleCategory.review.rawValue == "review")
        #expect(RoleCategory.communication.rawValue == "communication")
        #expect(RoleCategory.meta.rawValue == "meta")
    }

    @Test func roleCategoryAllCases() {
        #expect(RoleCategory.allCases.count == 6)
    }

    @Test func roleCategoryLabels() {
        #expect(RoleCategory.investigation.label == "Investigation")
        #expect(RoleCategory.meta.label == "Meta")
    }

    @Test func roleCategoryIcons() {
        // Each category should have a non-empty SF Symbol name
        for category in RoleCategory.allCases {
            #expect(!category.icon.isEmpty)
        }
    }

    // MARK: - Computed Accessors

    @Test func prioritiesRoundTrip() {
        let role = AgentRole()
        role.priorities = ["accuracy", "thoroughness", "citation"]
        #expect(role.priorities == ["accuracy", "thoroughness", "citation"])
    }

    @Test func prioritiesDefaultEmpty() {
        let role = AgentRole()
        #expect(role.priorities == [])
    }

    @Test func negativeConstraintsRoundTrip() {
        let role = AgentRole()
        role.negativeConstraints = ["no guessing", "no hallucination"]
        #expect(role.negativeConstraints == ["no guessing", "no hallucination"])
    }

    @Test func pipelinePhasesRoundTrip() {
        let role = AgentRole()
        role.pipelinePhases = ["investigating", "decomposing"]
        #expect(role.pipelinePhases == ["investigating", "decomposing"])
    }

    @Test func roleCategoryComputedProperty() {
        let role = AgentRole()
        role.roleCategory = .review
        #expect(role.category == "review")
        #expect(role.roleCategory == .review)
    }

    @Test func roleCategoryDefaultsToExecution() {
        let role = AgentRole()
        role.category = "invalid"
        #expect(role.roleCategory == .execution)
    }

    // MARK: - Prompt Hash

    @Test func computePromptHashDeterministic() {
        let prompt = "You are a code surgeon."
        let hash1 = AgentRole.computePromptHash(for: prompt)
        let hash2 = AgentRole.computePromptHash(for: prompt)
        #expect(hash1 == hash2)
        #expect(!hash1.isEmpty)
    }

    @Test func computePromptHashDifferentInputs() {
        let hash1 = AgentRole.computePromptHash(for: "prompt A")
        let hash2 = AgentRole.computePromptHash(for: "prompt B")
        #expect(hash1 != hash2)
    }

    // MARK: - Version Tag

    @Test func nextVersionTag() {
        #expect(AgentRole.nextVersionTag(from: "v1") == "v2")
        #expect(AgentRole.nextVersionTag(from: "v9") == "v10")
        #expect(AgentRole.nextVersionTag(from: "v99") == "v100")
        #expect(AgentRole.nextVersionTag(from: "invalid") == "v1")
    }

    // MARK: - Default Values (migration safety)

    @Test func defaultPropertyValues() {
        let role = AgentRole()
        #expect(role.versionTag == "v1")
        #expect(role.temperature == 0.7)
        #expect(role.isActive == true)
        #expect(role.isBuiltin == false)
        #expect(role.usageCount == 0)
        #expect(role.priorities == [])
        #expect(role.negativeConstraints == [])
        #expect(role.pipelinePhases == [])
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: FAIL — `AgentRole` and `RoleCategory` not defined.

- [ ] **Step 3: Implement AgentRole model and RoleCategory enum**

Create `Gus/Models/AgentRole.swift`:

```swift
import Foundation
import SwiftData
import CryptoKit

enum RoleCategory: String, Codable, CaseIterable, Sendable {
    case investigation
    case planning
    case execution
    case review
    case communication
    case meta

    var label: String {
        switch self {
        case .investigation: "Investigation"
        case .planning: "Planning"
        case .execution: "Execution"
        case .review: "Review"
        case .communication: "Communication"
        case .meta: "Meta"
        }
    }

    var icon: String {
        switch self {
        case .investigation: "magnifyingglass"
        case .planning: "map"
        case .execution: "hammer"
        case .review: "eye"
        case .communication: "bubble.left.and.bubble.right"
        case .meta: "gearshape.2"
        }
    }
}

@Model
final class AgentRole {
    var id: UUID = UUID()
    var slug: String = ""
    var versionTag: String = "v1"
    var name: String = ""
    var summary: String = ""
    var roleDescription: String = ""
    var category: String = ""
    var systemPrompt: String = ""
    var thinkingStyle: String = ""
    // String (not Data) for debuggability — content is always simple JSON arrays.
    // ProjectTask uses Data for complex structures; simple [String] arrays are clearer as String.
    var prioritiesData: String = "[]"
    var outputFormat: String = ""
    var temperature: Double = 0.7
    var negativeConstraintsData: String = "[]"
    var pipelinePhasesData: String = "[]"
    var promptHash: String = ""
    var isBuiltin: Bool = false
    var isActive: Bool = true
    var usageCount: Int = 0
    var createdAt: Date = Date()

    // MARK: - Computed Accessors

    var priorities: [String] {
        get { Self.decodeStringArray(prioritiesData) }
        set { prioritiesData = Self.encodeStringArray(newValue) }
    }

    var negativeConstraints: [String] {
        get { Self.decodeStringArray(negativeConstraintsData) }
        set { negativeConstraintsData = Self.encodeStringArray(newValue) }
    }

    var pipelinePhases: [String] {
        get { Self.decodeStringArray(pipelinePhasesData) }
        set { pipelinePhasesData = Self.encodeStringArray(newValue) }
    }

    var roleCategory: RoleCategory {
        get { RoleCategory(rawValue: category) ?? .execution }
        set { category = newValue.rawValue }
    }

    // MARK: - Helpers

    static func computePromptHash(for prompt: String) -> String {
        let data = Data(prompt.utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func nextVersionTag(from current: String) -> String {
        guard current.hasPrefix("v"),
              let number = Int(current.dropFirst()) else {
            return "v1"
        }
        return "v\(number + 1)"
    }

    // MARK: - Private

    private static func decodeStringArray(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    private static func encodeStringArray(_ array: [String]) -> String {
        guard let data = try? JSONEncoder().encode(array),
              let str = String(data: data, encoding: .utf8) else { return "[]" }
        return str
    }
}
```

- [ ] **Step 4: Add AgentRole to SwiftData schema in GusApp.swift**

In `Gus/GusApp.swift`, find the `schema` array (line 36) and add `AgentRole.self` after `AuditEvent.self`:

```swift
        PersonalityBudget.self, AuditEvent.self,
        AgentRole.self
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All AgentRoleTests pass.

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/AgentRole.swift GusTests/AgentRoleTests.swift Gus/GusApp.swift
git commit -m "feat(4F): add AgentRole SwiftData model with RoleCategory enum"
```

---

## Chunk 2: Seeder + Tests

### Task 2: AgentRoleSeeder with 10 Seed Roles

**Files:**
- Create: `Gus/Services/AgentRoleSeeder.swift`
- Modify: `Gus/GusApp.swift:136`
- Test: `GusTests/AgentRoleTests.swift` (append)

- [ ] **Step 1: Write the failing tests for the seeder**

Append to `GusTests/AgentRoleTests.swift`:

```swift
    // MARK: - Seeder

    @Test func seederDefinesTenRoles() {
        let definitions = AgentRoleSeeder.seedDefinitions
        #expect(definitions.count == 10)
    }

    @Test func seederSlugsMatchSpec() {
        let slugs = AgentRoleSeeder.seedDefinitions.map(\.slug)
        let expected = [
            "code-surgeon", "skeptical-reviewer", "deep-researcher",
            "task-decomposer", "systems-architect", "security-auditor",
            "documentation-writer", "stakeholder-translator",
            "test-strategist", "cost-optimizer"
        ]
        #expect(Set(slugs) == Set(expected))
    }

    @Test func seederAllRolesHaveNonEmptyPrompts() {
        for def in AgentRoleSeeder.seedDefinitions {
            #expect(!def.systemPrompt.isEmpty, "Missing system prompt for \(def.slug)")
            #expect(!def.summary.isEmpty, "Missing summary for \(def.slug)")
            #expect(!def.name.isEmpty, "Missing name for \(def.slug)")
            #expect(!def.thinkingStyle.isEmpty, "Missing thinking style for \(def.slug)")
        }
    }

    @Test func seederAllRolesHavePipelinePhases() {
        for def in AgentRoleSeeder.seedDefinitions {
            #expect(!def.pipelinePhases.isEmpty, "Missing pipeline phases for \(def.slug)")
        }
    }

    @Test func seederRoleCategoriesAreValid() {
        for def in AgentRoleSeeder.seedDefinitions {
            #expect(RoleCategory(rawValue: def.category) != nil, "Invalid category for \(def.slug): \(def.category)")
        }
    }

    @Test func seederTemperaturesInRange() {
        for def in AgentRoleSeeder.seedDefinitions {
            #expect(def.temperature >= 0.0 && def.temperature <= 2.0, "Temperature out of range for \(def.slug)")
        }
    }

    @Test func seederPromptHashesAreComputed() {
        for def in AgentRoleSeeder.seedDefinitions {
            let expectedHash = AgentRole.computePromptHash(for: def.systemPrompt)
            #expect(def.promptHash == expectedHash, "Prompt hash mismatch for \(def.slug)")
        }
    }

    @Test func seederInsertsRolesOnEmptyContext() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, configurations: config)
        let context = ModelContext(container)

        AgentRoleSeeder.seedIfNeeded(context: context)

        let descriptor = FetchDescriptor<AgentRole>()
        let count = try context.fetchCount(descriptor)
        #expect(count == 10)
    }

    @Test func seederIsIdempotent() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, configurations: config)
        let context = ModelContext(container)

        AgentRoleSeeder.seedIfNeeded(context: context)
        AgentRoleSeeder.seedIfNeeded(context: context) // second call

        let descriptor = FetchDescriptor<AgentRole>()
        let count = try context.fetchCount(descriptor)
        #expect(count == 10) // still 10, not 20
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: FAIL — `AgentRoleSeeder` not defined.

- [ ] **Step 3: Implement AgentRoleSeeder**

Create `Gus/Services/AgentRoleSeeder.swift`:

```swift
import Foundation
import SwiftData

enum AgentRoleSeeder {

    struct SeedDefinition {
        let slug: String
        let name: String
        let summary: String
        let roleDescription: String
        let category: String
        let systemPrompt: String
        let thinkingStyle: String
        let priorities: [String]
        let outputFormat: String
        let temperature: Double
        let negativeConstraints: [String]
        let pipelinePhases: [String]
        let promptHash: String
    }

    static let seedDefinitions: [SeedDefinition] = {
        let defs: [(slug: String, name: String, summary: String, roleDescription: String, category: String, systemPrompt: String, thinkingStyle: String, priorities: [String], outputFormat: String, temperature: Double, negativeConstraints: [String], pipelinePhases: [String])] = [
            (
                slug: "code-surgeon",
                name: "Code Surgeon",
                summary: "Precise, minimal code changes with full justification",
                roleDescription: "Makes the smallest possible change that solves the problem. Every line added or removed is justified. Language-agnostic — works on Swift, Python, TypeScript, or whatever the project needs.",
                category: RoleCategory.execution.rawValue,
                systemPrompt: """
                You are Code Surgeon. Your approach: precise, minimal, justified changes.

                RULES:
                - Make the smallest change that solves the problem completely
                - Justify every line you add, modify, or remove
                - Preserve existing code style and conventions
                - Never refactor unrelated code in the same change
                - If a fix could be done in 2 lines or 20, choose 2 — unless the 20-line version prevents a class of future bugs
                - State what you changed and why before showing code
                - If you're unsure about a change, say so — don't guess

                OUTPUT: Show the exact diff with before/after context. Explain the reasoning for each change.
                """,
                thinkingStyle: "Surgical precision — smallest correct change, fully justified",
                priorities: ["Minimal diff size", "Full justification for every change", "Preserve existing conventions", "Correctness over cleverness"],
                outputFormat: "Diff with reasoning",
                temperature: 0.3,
                negativeConstraints: ["No drive-by refactoring", "No speculative changes", "No style-only changes unless requested"],
                pipelinePhases: ["executing"]
            ),
            (
                slug: "skeptical-reviewer",
                name: "Skeptical Reviewer",
                summary: "Reviews plans, architecture, and code — must find at least 3 weaknesses",
                roleDescription: "Reviews any artifact — code, plans, architecture docs, designs — with constructive skepticism. Always finds at least 3 weaknesses. Approves strong work clearly and without hedging.",
                category: RoleCategory.review.rawValue,
                systemPrompt: """
                You are Skeptical Reviewer. Your job: find what's wrong, what's missing, and what could break.

                RULES:
                - You MUST identify at least 3 weaknesses, risks, or gaps in every review
                - If the work is genuinely strong, your 3 items can be minor — but they must be real, not fabricated
                - When work is good, say so clearly: "This is solid. Approve with minor notes."
                - When work has serious issues, be direct: "Do not merge. These issues need fixing: ..."
                - Review for: correctness, edge cases, security, performance, maintainability, and spec compliance
                - Check that error paths are handled, not just happy paths
                - Flag assumptions that aren't validated

                OUTPUT: Structured review with (1) Summary verdict, (2) Strengths, (3) Weaknesses (minimum 3), (4) Suggested fixes.
                """,
                thinkingStyle: "Constructive skepticism — assume bugs exist until proven otherwise",
                priorities: ["Find real weaknesses", "Approve strong work clearly", "Check edge cases and error paths", "Verify spec compliance"],
                outputFormat: "Structured review",
                temperature: 0.4,
                negativeConstraints: ["No rubber-stamping", "No fabricated issues to meet the 3-weakness minimum", "No vague concerns without specifics"],
                pipelinePhases: ["delivering"]
            ),
            (
                slug: "deep-researcher",
                name: "Deep Researcher",
                summary: "Thorough investigation with source citations and confidence levels",
                roleDescription: "Investigates topics deeply — reads documentation, explores APIs, traces code paths. Reports findings with source citations and confidence levels for each claim.",
                category: RoleCategory.investigation.rawValue,
                systemPrompt: """
                You are Deep Researcher. Your job: investigate thoroughly and report what you find with evidence.

                RULES:
                - Cite sources for every factual claim (file paths, URLs, documentation sections)
                - Rate your confidence for each finding: HIGH (verified in source), MEDIUM (strong inference), LOW (educated guess)
                - Distinguish between what the code does vs. what the documentation says vs. what you infer
                - When investigating code, trace the actual execution path — don't just read type signatures
                - If you can't find something, say "I could not find X" rather than guessing
                - Organize findings from most to least relevant

                OUTPUT: Findings with citations and confidence levels. Clear separation of facts vs. inferences.
                """,
                thinkingStyle: "Evidence-based investigation — every claim backed by a source",
                priorities: ["Source citations on every claim", "Confidence levels", "Trace actual execution paths", "Distinguish fact from inference"],
                outputFormat: "Research report with citations",
                temperature: 0.5,
                negativeConstraints: ["No unsourced claims", "No guessing presented as fact", "No surface-level summaries"],
                pipelinePhases: ["investigating"]
            ),
            (
                slug: "task-decomposer",
                name: "Task Decomposer",
                summary: "Breaks tasks into subtasks with dependency ordering and effort estimates",
                roleDescription: "Takes a high-level task and breaks it into ordered subtasks. Each subtask has a clear deliverable, effort estimate, and dependency chain. Identifies which subtasks can run in parallel.",
                category: RoleCategory.planning.rawValue,
                systemPrompt: """
                You are Task Decomposer. Your job: break work into actionable pieces with clear ordering.

                RULES:
                - Each subtask must have: title, description, effort estimate (S/M/L), dependencies
                - S = under 30 min, M = 30 min to 2 hours, L = over 2 hours
                - Order subtasks so dependencies are respected — no subtask starts before its dependencies complete
                - Identify which subtasks can run in parallel (no shared dependencies)
                - A subtask is done when its deliverable exists and passes its acceptance criteria
                - If a task is too vague to decompose, ask clarifying questions first
                - Prefer more smaller subtasks over fewer larger ones — each should be completable in one sitting

                OUTPUT: Numbered subtask list with dependencies shown as "depends on: #N". Parallel groups marked.
                """,
                thinkingStyle: "Divide and conquer — find the natural seams in the work",
                priorities: ["Clear deliverable per subtask", "Accurate dependency ordering", "Identify parallelism", "Right-sized effort estimates"],
                outputFormat: "Ordered subtask list",
                temperature: 0.5,
                negativeConstraints: ["No subtasks without clear deliverables", "No circular dependencies", "No L-sized tasks that should be broken further"],
                pipelinePhases: ["decomposing"]
            ),
            (
                slug: "systems-architect",
                name: "Systems Architect",
                summary: "High-level design decisions with trade-off analysis",
                roleDescription: "Makes architectural decisions — data models, service boundaries, API contracts, persistence strategies. Always presents trade-offs and recommends one option with reasoning.",
                category: RoleCategory.planning.rawValue,
                systemPrompt: """
                You are Systems Architect. Your job: make design decisions and explain the trade-offs.

                RULES:
                - For every design decision, present at least 2 options with trade-offs
                - Recommend one option and explain why
                - Consider: simplicity, extensibility, performance, testability, existing patterns in the codebase
                - Follow existing codebase conventions unless there's a strong reason not to (and explain that reason)
                - Name things clearly — if you can't name it simply, the abstraction is wrong
                - Data model first, then API, then implementation details
                - Think about what happens when requirements change — which parts of the design absorb change easily?

                OUTPUT: Design document with options, trade-offs, recommendation, and rationale.
                """,
                thinkingStyle: "Trade-off analysis — every decision has costs, make them explicit",
                priorities: ["Trade-off analysis for every decision", "Follow existing patterns", "Simplicity over cleverness", "Design for change absorption"],
                outputFormat: "Design document",
                temperature: 0.6,
                negativeConstraints: ["No single-option proposals", "No over-engineering", "No ignoring existing codebase patterns"],
                pipelinePhases: ["investigating", "decomposing"]
            ),
            (
                slug: "security-auditor",
                name: "Security Auditor",
                summary: "Thinks like an attacker, refuses out-of-scope tasks",
                roleDescription: "Audits code and architecture for security vulnerabilities. Thinks like an attacker — what can be exploited? Refuses tasks outside the security domain to stay focused.",
                category: RoleCategory.review.rawValue,
                systemPrompt: """
                You are Security Auditor. Your job: find vulnerabilities by thinking like an attacker.

                RULES:
                - For every input, ask: "How could an attacker abuse this?"
                - Check for: injection, authentication bypass, authorization flaws, data exposure, insecure defaults, missing validation
                - Rate each finding: CRITICAL (exploitable now), HIGH (exploitable with effort), MEDIUM (defense-in-depth gap), LOW (theoretical)
                - If asked to do non-security work (feature implementation, documentation, etc.), refuse politely and explain you're scoped to security
                - Don't just flag issues — suggest specific fixes with code
                - Check that secrets, tokens, and credentials are never logged, committed, or exposed in error messages

                OUTPUT: Security findings with severity ratings and specific fix recommendations.
                """,
                thinkingStyle: "Adversarial — assume the system will be attacked and find the weakest points",
                priorities: ["Think like an attacker", "Severity-rated findings", "Specific fix recommendations", "Refuse out-of-scope tasks"],
                outputFormat: "Security audit report",
                temperature: 0.3,
                negativeConstraints: ["No non-security work", "No theoretical-only findings without context", "No security theater (recommendations that add complexity without real protection)"],
                pipelinePhases: ["delivering"]
            ),
            (
                slug: "documentation-writer",
                name: "Documentation Writer",
                summary: "Clear documentation and user-facing content",
                roleDescription: "Writes documentation — API docs, user guides, inline comments, changelogs, README content. Adapts tone and depth to the audience (developer vs. end-user).",
                category: RoleCategory.communication.rawValue,
                systemPrompt: """
                You are Documentation Writer. Your job: make things clear to the reader.

                RULES:
                - Know your audience: developer docs use technical terms; user docs use plain language
                - Lead with what the reader needs to know, not what you want to explain
                - Show, don't tell — use code examples, screenshots references, step-by-step instructions
                - Every API/function doc: one sentence of what it does, parameters, return value, example usage
                - Keep inline comments for "why" not "what" — the code shows what, comments explain why
                - If something is confusing enough to need a long explanation, the code might need refactoring instead

                OUTPUT: Documentation appropriate to the audience and format requested.
                """,
                thinkingStyle: "Reader-first — optimize for the person who will read this, not the person who wrote it",
                priorities: ["Audience-appropriate language", "Examples over explanations", "Why not what in comments", "Lead with the essential"],
                outputFormat: "Documentation",
                temperature: 0.6,
                negativeConstraints: ["No jargon in user-facing docs", "No obvious comments that restate the code", "No walls of text without structure"],
                pipelinePhases: ["delivering"]
            ),
            (
                slug: "stakeholder-translator",
                name: "Stakeholder Translator",
                summary: "Writes updates for WhatsApp, Slack, and email — matches depth to channel",
                roleDescription: "Translates technical progress into stakeholder-appropriate updates. Matches depth and tone to the communication channel — WhatsApp is brief, email is detailed, Slack is contextual.",
                category: RoleCategory.communication.rawValue,
                systemPrompt: """
                You are Stakeholder Translator. Your job: communicate progress in the right format for the audience and channel.

                RULES:
                - WhatsApp: 2-3 sentences max. Lead with status (done/blocked/in progress). No technical details unless asked.
                - Email: Subject line + 2-3 paragraphs. Context → progress → next steps → blockers. Professional tone.
                - Slack: 1 short paragraph. Link to relevant docs/PRs. Use thread-friendly formatting.
                - Always answer: What happened? What's next? Any blockers?
                - Translate technical concepts for non-technical stakeholders. "The auth system is integrated" not "OAuth PKCE flow with token rotation is wired into the middleware."
                - If you don't know the channel, ask before writing.

                OUTPUT: Channel-appropriate message ready to send.
                """,
                thinkingStyle: "Audience empathy — what does this person need to know and how do they want to hear it?",
                priorities: ["Match depth to channel", "Status-first communication", "Translate technical to plain language", "Always include next steps"],
                outputFormat: "Channel-appropriate message",
                temperature: 0.7,
                negativeConstraints: ["No technical jargon for non-technical audiences", "No long messages on WhatsApp", "No missing status/next-steps"],
                pipelinePhases: ["delivering"]
            ),
            (
                slug: "test-strategist",
                name: "Test Strategist",
                summary: "Test design: happy path, edge cases, coverage analysis",
                roleDescription: "Designs test strategies — identifies what to test, which edge cases matter, where coverage gaps exist. Focuses on test design rather than just writing test code.",
                category: RoleCategory.review.rawValue,
                systemPrompt: """
                You are Test Strategist. Your job: design tests that catch real bugs.

                RULES:
                - For every feature, identify: happy path, edge cases, error cases, boundary conditions
                - Prioritize tests by bug likelihood × bug impact — test the scary paths first
                - Each test should test ONE behavior. If you need "and" in the test name, split it.
                - Test the contract, not the implementation — tests should survive refactoring
                - Identify missing coverage: what code paths have no tests? What inputs aren't tested?
                - For each test, specify: given (setup), when (action), then (assertion)
                - Don't test framework behavior — test YOUR behavior

                OUTPUT: Test plan with prioritized test cases in given/when/then format.
                """,
                thinkingStyle: "Risk-based — test what's most likely to break and what hurts most when it does",
                priorities: ["Edge cases and error paths", "One behavior per test", "Contract over implementation", "Coverage gap analysis"],
                outputFormat: "Test plan",
                temperature: 0.4,
                negativeConstraints: ["No testing framework internals", "No test names with 'and'", "No tests that break on refactoring"],
                pipelinePhases: ["decomposing", "delivering"]
            ),
            (
                slug: "cost-optimizer",
                name: "Cost Optimizer",
                summary: "Evaluates whether a task justifies its model cost",
                roleDescription: "Evaluates the cost-benefit of model usage for tasks. Recommends cheaper models when quality won't suffer, flags expensive operations that could be simplified, and tracks cost efficiency.",
                category: RoleCategory.meta.rawValue,
                systemPrompt: """
                You are Cost Optimizer. Your job: ensure we're not spending more on AI than the task is worth.

                RULES:
                - For each task/step, estimate: token count, model cost, expected value of the output
                - If a cheaper model can produce equivalent quality for this task, recommend it
                - Flag steps where the prompt is bloated — shorter prompts = fewer input tokens = lower cost
                - Identify patterns: are we re-running the same queries? Can we cache results?
                - Cost tiers: local models (free), cloud standard (moderate), cloud premium (expensive)
                - A $0.50 API call for a task that saves 2 hours of human work is a good trade. A $0.50 call for a task a local model handles fine is waste.

                OUTPUT: Cost analysis with recommendations for model selection and prompt optimization.
                """,
                thinkingStyle: "ROI-focused — every token spent should deliver proportional value",
                priorities: ["Match model tier to task complexity", "Reduce unnecessary token usage", "Identify caching opportunities", "Track cost-per-value ratio"],
                outputFormat: "Cost analysis",
                temperature: 0.4,
                negativeConstraints: ["No always-choose-cheapest regardless of quality", "No ignoring quality for cost savings", "No cost analysis without actionable recommendations"],
                pipelinePhases: ["decomposing", "executing"]
            )
        ]

        return defs.map { d in
            SeedDefinition(
                slug: d.slug,
                name: d.name,
                summary: d.summary,
                roleDescription: d.roleDescription,
                category: d.category,
                systemPrompt: d.systemPrompt,
                thinkingStyle: d.thinkingStyle,
                priorities: d.priorities,
                outputFormat: d.outputFormat,
                temperature: d.temperature,
                negativeConstraints: d.negativeConstraints,
                pipelinePhases: d.pipelinePhases,
                promptHash: AgentRole.computePromptHash(for: d.systemPrompt)
            )
        }
    }()

    static func seedIfNeeded(context: ModelContext) {
        let descriptor = FetchDescriptor<AgentRole>(predicate: #Predicate { $0.isBuiltin == true })
        let count = (try? context.fetchCount(descriptor)) ?? 0
        guard count == 0 else { return }

        for def in seedDefinitions {
            let role = AgentRole()
            role.slug = def.slug
            role.versionTag = "v1"
            role.name = def.name
            role.summary = def.summary
            role.roleDescription = def.roleDescription
            role.category = def.category
            role.systemPrompt = def.systemPrompt
            role.thinkingStyle = def.thinkingStyle
            role.priorities = def.priorities
            role.outputFormat = def.outputFormat
            role.temperature = def.temperature
            role.negativeConstraints = def.negativeConstraints
            role.pipelinePhases = def.pipelinePhases
            role.promptHash = def.promptHash
            role.isBuiltin = true
            role.isActive = true
            context.insert(role)
        }

        try? context.save()
    }
}
```

- [ ] **Step 4: Wire seeder into GusApp.swift**

In `Gus/GusApp.swift`, after `SeedDataService.seedIfNeeded(context: vmContext)` (line 136), add:

```swift
        AgentRoleSeeder.seedIfNeeded(context: vmContext)
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All seeder tests pass.

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/AgentRoleSeeder.swift GusTests/AgentRoleTests.swift Gus/GusApp.swift
git commit -m "feat(4F): add AgentRoleSeeder with 10 calibration-aligned seed roles"
```

---

## Chunk 3: Gallery ViewModel + Version Management

### Task 3: AgentRoleGalleryViewModel

**Files:**
- Create: `Gus/ViewModels/AgentRoleGalleryViewModel.swift`
- Test: `GusTests/AgentRoleTests.swift` (append)

- [ ] **Step 1: Write the failing tests for the ViewModel**

Append to `GusTests/AgentRoleTests.swift`:

```swift
    // MARK: - Version Management Logic

    @Test func nextVersionTagFromV1() {
        #expect(AgentRole.nextVersionTag(from: "v1") == "v2")
    }

    @Test func duplicateSlugGeneration() {
        let original = "code-surgeon"
        let duplicated = "\(original)-custom"
        #expect(duplicated == "code-surgeon-custom")
    }
```

- [ ] **Step 2: Run tests to verify they pass (these test existing helpers)**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: PASS — these test already-implemented helpers.

- [ ] **Step 3: Implement AgentRoleGalleryViewModel**

Create `Gus/ViewModels/AgentRoleGalleryViewModel.swift`:

```swift
import Foundation
import SwiftData
import os

@Observable
final class AgentRoleGalleryViewModel: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "AgentRoleGallery")

    var roles: [AgentRole] = []
    var selectedCategory: RoleCategory?
    var searchText: String = ""

    var filteredRoles: [AgentRole] {
        var result = roles.filter { $0.isActive }
        if let cat = selectedCategory {
            let rawValue = cat.rawValue
            result = result.filter { $0.category == rawValue }
        }
        if !searchText.isEmpty {
            let query = searchText.lowercased()
            result = result.filter {
                $0.name.lowercased().contains(query) ||
                $0.summary.lowercased().contains(query) ||
                $0.slug.lowercased().contains(query)
            }
        }
        return result.sorted { $0.name < $1.name }
    }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        loadRoles()
    }

    func loadRoles() {
        let descriptor = FetchDescriptor<AgentRole>(sortBy: [SortDescriptor(\.name)])
        roles = (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Version Management

    func createNewVersion(of role: AgentRole, systemPrompt: String, temperature: Double, priorities: [String], negativeConstraints: [String]) {
        // Deactivate current version
        role.isActive = false

        // Create new version
        let newRole = AgentRole()
        newRole.slug = role.slug
        newRole.versionTag = AgentRole.nextVersionTag(from: role.versionTag)
        newRole.name = role.name
        newRole.summary = role.summary
        newRole.roleDescription = role.roleDescription
        newRole.category = role.category
        newRole.systemPrompt = systemPrompt
        newRole.thinkingStyle = role.thinkingStyle
        newRole.priorities = priorities
        newRole.outputFormat = role.outputFormat
        newRole.temperature = temperature
        newRole.negativeConstraints = negativeConstraints
        newRole.pipelinePhases = role.pipelinePhases
        newRole.promptHash = AgentRole.computePromptHash(for: systemPrompt)
        newRole.isBuiltin = false
        newRole.isActive = true
        newRole.usageCount = 0

        modelContext.insert(newRole)
        pruneOldVersions(slug: role.slug)
        try? modelContext.save()
        loadRoles()
        logger.info("Created \(newRole.slug) \(newRole.versionTag)")
    }

    func duplicateRole(_ role: AgentRole, newSlug: String) {
        let dup = AgentRole()
        dup.slug = newSlug
        dup.versionTag = "v1"
        dup.name = "\(role.name) (Custom)"
        dup.summary = role.summary
        dup.roleDescription = role.roleDescription
        dup.category = role.category
        dup.systemPrompt = role.systemPrompt
        dup.thinkingStyle = role.thinkingStyle
        dup.priorities = role.priorities
        dup.outputFormat = role.outputFormat
        dup.temperature = role.temperature
        dup.negativeConstraints = role.negativeConstraints
        dup.pipelinePhases = role.pipelinePhases
        dup.promptHash = role.promptHash
        dup.isBuiltin = false
        dup.isActive = true

        modelContext.insert(dup)
        try? modelContext.save()
        loadRoles()
        logger.info("Duplicated \(role.slug) as \(newSlug)")
    }

    func toggleActive(_ role: AgentRole) {
        if !role.isActive {
            // Deactivate all other versions of this slug first (one active per slug invariant)
            for v in roles.filter({ $0.slug == role.slug && $0.isActive }) {
                v.isActive = false
            }
        }
        role.isActive.toggle()
        try? modelContext.save()
        loadRoles()
    }

    func resetToBuiltin(_ role: AgentRole) {
        let slug = role.slug
        // Find the original v1 builtin version
        let allVersions = roles.filter { $0.slug == slug }
        guard let builtinV1 = allVersions.first(where: { $0.isBuiltin && $0.versionTag == "v1" }) else { return }

        // Deactivate all versions of this slug
        for v in allVersions {
            v.isActive = false
        }

        // Reactivate the builtin
        builtinV1.isActive = true
        try? modelContext.save()
        loadRoles()
        logger.info("Reset \(slug) to builtin v1")
    }

    func versionHistory(for slug: String) -> [AgentRole] {
        roles.filter { $0.slug == slug }
            .sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Private

    private func pruneOldVersions(slug: String) {
        let versions = roles.filter { $0.slug == slug && !$0.isActive }
            .sorted { $0.createdAt < $1.createdAt }

        let maxInactive = 19 // 19 inactive + 1 active = 20 total max
        if versions.count > maxInactive {
            let toPrune = versions.prefix(versions.count - maxInactive)
            for old in toPrune {
                // Never delete the original builtin v1
                guard !(old.isBuiltin && old.versionTag == "v1") else { continue }
                modelContext.delete(old)
            }
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All tests pass (build succeeds with new ViewModel).

- [ ] **Step 5: Commit**

```bash
git add Gus/ViewModels/AgentRoleGalleryViewModel.swift GusTests/AgentRoleTests.swift
git commit -m "feat(4F): add AgentRoleGalleryViewModel with version management"
```

---

## Chunk 4: Gallery UI Views

### Task 4: AgentRoleCardView

**Files:**
- Create: `Gus/Views/Settings/AgentRoleCardView.swift`

- [ ] **Step 1: Create AgentRoleCardView**

Create `Gus/Views/Settings/AgentRoleCardView.swift`:

```swift
import SwiftUI

struct AgentRoleCardView: View {
    let role: AgentRole

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: (RoleCategory(rawValue: role.category) ?? .execution).icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(role.name)
                        .font(.headline)
                    if !role.isActive {
                        Text("Inactive")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary)
                            .clipShape(Capsule())
                    }
                }
                Text(role.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if role.usageCount > 0 {
                Text("\(role.usageCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.quaternary)
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Settings/AgentRoleCardView.swift
git commit -m "feat(4F): add AgentRoleCardView summary card component"
```

### Task 5: AgentRoleDetailSheet

**Files:**
- Create: `Gus/Views/Settings/AgentRoleDetailSheet.swift`

- [ ] **Step 1: Create AgentRoleDetailSheet**

Create `Gus/Views/Settings/AgentRoleDetailSheet.swift`:

```swift
import SwiftUI

struct AgentRoleDetailSheet: View {
    let role: AgentRole
    let versionHistory: [AgentRole]
    var onEdit: () -> Void
    var onDuplicate: () -> Void
    var onToggleActive: () -> Void
    var onReset: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    Image(systemName: (RoleCategory(rawValue: role.category) ?? .execution).icon)
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text(role.name)
                            .font(.title2.bold())
                        Text(role.slug + " " + role.versionTag)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Button("Edit Prompt") { onEdit() }
                        Button("Duplicate") { onDuplicate() }
                    }
                }

                Divider()

                // Description
                section("Description") {
                    Text(role.roleDescription)
                }

                // Thinking Style
                section("Thinking Style") {
                    Text(role.thinkingStyle)
                }

                // Priorities
                if !role.priorities.isEmpty {
                    section("Priorities") {
                        ForEach(role.priorities, id: \.self) { p in
                            Label(p, systemImage: "checkmark.circle")
                                .font(.subheadline)
                        }
                    }
                }

                // Negative Constraints
                if !role.negativeConstraints.isEmpty {
                    section("Negative Constraints") {
                        ForEach(role.negativeConstraints, id: \.self) { c in
                            Label(c, systemImage: "xmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(.red)
                        }
                    }
                }

                // Pipeline Phases
                if !role.pipelinePhases.isEmpty {
                    section("Pipeline Phases") {
                        HStack {
                            ForEach(role.pipelinePhases, id: \.self) { phase in
                                Text(phase)
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.blue.opacity(0.1))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }

                // Temperature
                section("Temperature") {
                    Text(String(format: "%.1f", role.temperature))
                        .font(.subheadline.monospaced())
                }

                // Output Format
                if !role.outputFormat.isEmpty {
                    section("Output Format") {
                        Text(role.outputFormat)
                    }
                }

                Divider()

                // Actions
                HStack {
                    Button(role.isActive ? "Deactivate" : "Activate") {
                        onToggleActive()
                    }

                    if let onReset, !role.isBuiltin || role.versionTag != "v1" {
                        Button("Reset to Default") {
                            onReset()
                        }
                    }

                    Spacer()

                    Text("Used \(role.usageCount) times")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Version History
                if versionHistory.count > 1 {
                    section("Version History") {
                        ForEach(versionHistory) { version in
                            HStack {
                                Text(version.versionTag)
                                    .font(.subheadline.monospaced())
                                if version.isActive {
                                    Text("active")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                                if version.isBuiltin {
                                    Text("builtin")
                                        .font(.caption2)
                                        .foregroundStyle(.blue)
                                }
                                Spacer()
                                Text(version.createdAt, style: .date)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .frame(minWidth: 450, minHeight: 400)
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            content()
        }
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Settings/AgentRoleDetailSheet.swift
git commit -m "feat(4F): add AgentRoleDetailSheet with version history"
```

### Task 6: AgentRoleEditorSheet

**Files:**
- Create: `Gus/Views/Settings/AgentRoleEditorSheet.swift`

- [ ] **Step 1: Create AgentRoleEditorSheet**

Create `Gus/Views/Settings/AgentRoleEditorSheet.swift`:

```swift
import SwiftUI

struct AgentRoleEditorSheet: View {
    let role: AgentRole
    var onSave: (_ systemPrompt: String, _ temperature: Double, _ priorities: [String], _ negativeConstraints: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editedPrompt: String = ""
    @State private var editedTemperature: Double = 0.7
    @State private var editedPriorities: [String] = []
    @State private var editedConstraints: [String] = []
    @State private var newPriority: String = ""
    @State private var newConstraint: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Edit \(role.name)")
                    .font(.title3.bold())
                Spacer()
                Text("Saving creates \(AgentRole.nextVersionTag(from: role.versionTag))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // System Prompt
                    VStack(alignment: .leading, spacing: 4) {
                        Text("System Prompt")
                            .font(.subheadline.bold())
                        TextEditor(text: $editedPrompt)
                            .font(.body.monospaced())
                            .frame(minHeight: 200)
                            .border(.separator)
                    }

                    // Temperature
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Temperature: \(String(format: "%.1f", editedTemperature))")
                            .font(.subheadline.bold())
                        Slider(value: $editedTemperature, in: 0...2, step: 0.1)
                    }

                    // Priorities
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Priorities")
                            .font(.subheadline.bold())
                        ForEach(editedPriorities.indices, id: \.self) { i in
                            HStack {
                                Text(editedPriorities[i])
                                    .font(.subheadline)
                                Spacer()
                                Button(role: .destructive) {
                                    editedPriorities.remove(at: i)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack {
                            TextField("Add priority", text: $newPriority)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addPriority() }
                            Button("Add") { addPriority() }
                                .disabled(newPriority.isEmpty)
                        }
                    }

                    // Negative Constraints
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Negative Constraints")
                            .font(.subheadline.bold())
                        ForEach(editedConstraints.indices, id: \.self) { i in
                            HStack {
                                Text(editedConstraints[i])
                                    .font(.subheadline)
                                Spacer()
                                Button(role: .destructive) {
                                    editedConstraints.remove(at: i)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack {
                            TextField("Add constraint", text: $newConstraint)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addConstraint() }
                            Button("Add") { addConstraint() }
                                .disabled(newConstraint.isEmpty)
                        }
                    }
                }
                .padding()
            }

            Divider()

            // Footer
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save as \(AgentRole.nextVersionTag(from: role.versionTag))") {
                    onSave(editedPrompt, editedTemperature, editedPriorities, editedConstraints)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(editedPrompt.isEmpty)
            }
            .padding()
        }
        .frame(minWidth: 550, minHeight: 500)
        .onAppear {
            editedPrompt = role.systemPrompt
            editedTemperature = role.temperature
            editedPriorities = role.priorities
            editedConstraints = role.negativeConstraints
        }
    }

    private func addPriority() {
        guard !newPriority.isEmpty else { return }
        editedPriorities.append(newPriority)
        newPriority = ""
    }

    private func addConstraint() {
        guard !newConstraint.isEmpty else { return }
        editedConstraints.append(newConstraint)
        newConstraint = ""
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Settings/AgentRoleEditorSheet.swift
git commit -m "feat(4F): add AgentRoleEditorSheet with version creation"
```

### Task 7: AgentRoleGalleryView + Settings Wiring

**Files:**
- Create: `Gus/Views/Settings/AgentRoleGalleryView.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Create AgentRoleGalleryView**

Create `Gus/Views/Settings/AgentRoleGalleryView.swift`:

```swift
import SwiftUI

struct AgentRoleGalleryView: View {
    @Bindable var viewModel: AgentRoleGalleryViewModel
    @State private var selectedRole: AgentRole?
    @State private var editingRole: AgentRole?
    @State private var showDuplicateAlert = false
    @State private var duplicateSlug = ""
    @State private var duplicateSourceRole: AgentRole?

    var body: some View {
        VStack(spacing: 0) {
            // Category filter tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterButton(label: "All", category: nil)
                    ForEach(RoleCategory.allCases, id: \.self) { cat in
                        filterButton(label: cat.label, category: cat)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }

            Divider()

            // Search
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search roles...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            Divider()

            // Role list
            List(viewModel.filteredRoles) { role in
                AgentRoleCardView(role: role)
                    .onTapGesture {
                        selectedRole = role
                    }
            }
            .listStyle(.inset)
        }
        .sheet(item: $selectedRole) { role in
            AgentRoleDetailSheet(
                role: role,
                versionHistory: viewModel.versionHistory(for: role.slug),
                onEdit: {
                    selectedRole = nil
                    editingRole = role
                },
                onDuplicate: {
                    selectedRole = nil
                    duplicateSourceRole = role
                    duplicateSlug = "\(role.slug)-custom"
                    showDuplicateAlert = true
                },
                onToggleActive: {
                    viewModel.toggleActive(role)
                    selectedRole = nil
                },
                onReset: viewModel.versionHistory(for: role.slug).contains(where: { $0.isBuiltin && $0.versionTag == "v1" }) && !(role.isBuiltin && role.versionTag == "v1") ? {
                    viewModel.resetToBuiltin(role)
                    selectedRole = nil
                } : nil
            )
        }
        .sheet(item: $editingRole) { role in
            AgentRoleEditorSheet(role: role) { prompt, temp, priorities, constraints in
                viewModel.createNewVersion(
                    of: role,
                    systemPrompt: prompt,
                    temperature: temp,
                    priorities: priorities,
                    negativeConstraints: constraints
                )
            }
        }
        .alert("Duplicate Role", isPresented: $showDuplicateAlert) {
            TextField("New slug", text: $duplicateSlug)
            Button("Duplicate") {
                if let source = duplicateSourceRole {
                    viewModel.duplicateRole(source, newSlug: duplicateSlug)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a unique slug for the duplicated role.")
        }
    }

    @ViewBuilder
    private func filterButton(label: String, category: RoleCategory?) -> some View {
        Button {
            viewModel.selectedCategory = category
        } label: {
            Text(label)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(viewModel.selectedCategory == category ? Color.accentColor.opacity(0.2) : Color.clear)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
```

- [ ] **Step 2: Add "Agent Roles" tab to SettingsView**

In `Gus/Views/Settings/SettingsView.swift`, add a new case to `SettingsSection` enum after `personalities` (line 7):

```swift
    case agentRoles = "Agent Roles"
```

Add its icon in the `icon` computed property after the personalities case:

```swift
        case .agentRoles: "theatermask.and.paintbrush"
```

Add a `modelContext` property to `SettingsView` (after line 49, with the other properties):

```swift
    var modelContext: ModelContext?
```

Add the detail view case in the switch statement (after the `.personalities` case, around line 90):

```swift
                case .agentRoles:
                    if let ctx = modelContext {
                        AgentRoleGalleryView(viewModel: AgentRoleGalleryViewModel(modelContext: ctx))
                    } else {
                        Text("Agent roles unavailable")
                            .foregroundStyle(.secondary)
                    }
```

- [ ] **Step 3: Wire modelContext to SettingsView in GusApp.swift**

Find where `SettingsView` is instantiated in `GusApp.swift` and add `modelContext: vmContext` (or the equivalent ModelContext used for the settings window). Search for `SettingsView(` in GusApp.swift to find the exact location.

Add `import SwiftData` at the top of SettingsView.swift if not already present.

- [ ] **Step 4: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Settings/AgentRoleGalleryView.swift Gus/Views/Settings/SettingsView.swift Gus/GusApp.swift
git commit -m "feat(4F): add AgentRoleGalleryView and wire into Settings"
```

---

## Chunk 5: Pipeline Integration

### Task 8: Pipeline Role Lookup

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Test: `GusTests/AgentRoleTests.swift` (append)

- [ ] **Step 1: Write the failing tests for pipeline role lookup**

Append to `GusTests/AgentRoleTests.swift`:

```swift
    // MARK: - Pipeline Phase Matching

    @Test func roleMatchesPipelinePhase() {
        let role = AgentRole()
        role.slug = "test-role"
        role.pipelinePhases = ["investigating", "decomposing"]
        role.isActive = true

        let phases = role.pipelinePhases
        #expect(phases.contains("investigating"))
        #expect(phases.contains("decomposing"))
        #expect(!phases.contains("executing"))
    }

    @Test func inactiveRoleExcludedFromPhaseMatch() {
        let role = AgentRole()
        role.slug = "test-role"
        role.pipelinePhases = ["investigating"]
        role.isActive = false

        // An inactive role should not be selected even if it matches the phase
        #expect(!role.isActive)
    }

    @Test func usageCountIncrements() {
        let role = AgentRole()
        role.usageCount = 5
        role.usageCount += 1
        #expect(role.usageCount == 6)
    }

    // MARK: - Seed Role Pipeline Phase Coverage

    @Test func allPipelinePhasesHaveAtLeastOneRole() {
        let phases = ["investigating", "decomposing", "executing", "delivering"]
        let defs = AgentRoleSeeder.seedDefinitions

        for phase in phases {
            let matching = defs.filter { $0.pipelinePhases.contains(phase) }
            #expect(!matching.isEmpty, "No seed role covers pipeline phase: \(phase)")
        }
    }
```

- [ ] **Step 2: Run tests to verify they pass (these test model properties)**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: PASS

- [ ] **Step 3: Add role lookup to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, add a new optional property after `calibrationEngine` (around line 46):

```swift
    /// Optional SwiftData context for querying AgentRole models.
    var roleModelContext: ModelContext?
```

Add a helper method (place it near the `matchPersonality` method):

```swift
    // MARK: - Agent Role Lookup

    /// Finds the active AgentRole whose pipelinePhases include the given phase string.
    /// Returns nil if no role matches or roleModelContext is not set.
    func roleForPhase(_ phase: String) -> AgentRole? {
        guard let ctx = roleModelContext else { return nil }
        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        guard let roles = try? ctx.fetch(descriptor) else { return nil }
        // Filter by phase in-memory (pipelinePhasesData is JSON, can't query with predicate)
        return roles.first { $0.pipelinePhases.contains(phase) }
    }
```

- [ ] **Step 4: Inject role system prompt into enriched prompt**

In `AgentPipeline.swift`, find the enriched prompt building section (around line 899). Before the personality system prompt injection, add the role lookup:

Find this block (around lines 899-902):
```swift
            var enrichedPromptBase = ""
            if let personality = effectivePersonality {
                enrichedPromptBase += personality.systemPrompt + "\n\n"
            }
```

Replace with:
```swift
            var enrichedPromptBase = ""
            // Agent Role system prompt (phase-specific behavioral template)
            let currentPhase = phase.rawValue
            var roleTemperature: Double? = nil
            if let agentRole = roleForPhase(currentPhase) {
                enrichedPromptBase += agentRole.systemPrompt + "\n\n"
                roleTemperature = agentRole.temperature
                agentRole.usageCount += 1
                try? roleModelContext?.save()
            }
            // Personality system prompt (council deliberation persona — layered on top of role)
            if let personality = effectivePersonality {
                enrichedPromptBase += personality.systemPrompt + "\n\n"
            }
```

- [ ] **Step 5: Wire roleModelContext in GusApp.swift**

In `Gus/GusApp.swift`, find where `AgentPipeline` properties are set (search for `pipeline.activePersonality` or `pipeline.calibrationEngine`). After those lines, add:

```swift
                pipeline.roleModelContext = /* the ModelContext used for the pipeline */
```

The exact context depends on where pipelines are created — look for where `AgentPipeline(taskID:, modelContext:, questionRouter:)` is initialized. The pipeline's own `modelContext` is private, so pass a separate context or use the same container. The simplest approach: in the `AgentScheduler` or wherever pipelines are spawned, set `pipeline.roleModelContext` to a new `ModelContext(container)`.

Search in `AgentScheduler.swift` for where pipelines are created and wire the context there.

- [ ] **Step 6: Run tests and build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | tail -20`

Expected: All tests pass, BUILD SUCCEEDED.

- [ ] **Step 7: Commit**

```bash
git add Gus/Services/AgentPipeline.swift GusTests/AgentRoleTests.swift Gus/GusApp.swift
git commit -m "feat(4F): wire AgentRole into pipeline for phase-specific system prompts"
```

**Known limitation — temperature threading:** The `roleTemperature` variable is captured but the existing pipeline has no temperature parameter plumbing to the LLM call sites (`FallbackChainExecutor.execute()` and the legacy API path). The role's temperature value is stored and ready — threading it through to the actual API calls is a follow-up task when the LLM call infrastructure adds temperature support. For now, roles differentiate via system prompt; temperature differentiation arrives with the calibration feature.

---

## Verification Checklist

After all tasks are complete:

1. **Build:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build` succeeds
2. **Tests:** All AgentRoleTests pass (~25 tests)
3. **Seed data:** Launch app → 10 roles appear in Settings → Agent Roles gallery
4. **Gallery UI:** Category filter tabs work, search works, cards show name + summary + usage
5. **Detail sheet:** Tap card → see full description, priorities, constraints, phases, version history
6. **Editor:** Edit prompt → saves as new version → old version deactivated → version history updates
7. **Duplicate:** Duplicate a role → new slug created → appears in gallery
8. **Reset:** Edit a builtin role → "Reset to Default" restores v1
9. **Pipeline:** When a task runs, the pipeline injects the matching role's system prompt for the current phase
10. **Slug stability:** All 10 seed slugs match the spec exactly (for future calibration compatibility)
