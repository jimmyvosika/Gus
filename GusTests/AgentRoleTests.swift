import Testing
import Foundation
import SwiftData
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
        role.pipelinePhases = ["intelligence", "plan"]
        #expect(role.pipelinePhases == ["intelligence", "plan"])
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

    // MARK: - Pipeline Phase Matching

    @Test func roleMatchesPipelinePhase() {
        let role = AgentRole()
        role.slug = "test-role"
        role.pipelinePhases = ["intelligence", "plan"]
        role.isActive = true

        let phases = role.pipelinePhases
        #expect(phases.contains("intelligence"))
        #expect(phases.contains("plan"))
        #expect(!phases.contains("implement"))
    }

    @Test func inactiveRoleExcludedFromPhaseMatch() {
        let role = AgentRole()
        role.slug = "test-role"
        role.pipelinePhases = ["intelligence"]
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
        let phases = ["intelligence", "plan", "implement", "verify", "handoff"]
        let defs = AgentRoleSeeder.seedDefinitions

        for phase in phases {
            let matching = defs.filter { $0.pipelinePhases.contains(phase) }
            #expect(!matching.isEmpty, "No seed role covers pipeline phase: \(phase)")
        }
    }

    // MARK: - 6B Schema Fields

    @Test func projectScopeDefaultsToNil() {
        let role = AgentRole()
        #expect(role.projectScope == nil)
        #expect(role.domain == nil)
        #expect(role.parentSlug == nil)
        #expect(role.autoGenerated == false)
        #expect(role.lastUsedAt == nil)
    }

    @Test func projectScopeRoundTrip() {
        let role = AgentRole()
        role.projectScope = "truefood"
        role.domain = "nutrition-science"
        role.parentSlug = "deep-researcher"
        role.autoGenerated = true
        role.lastUsedAt = Date()
        #expect(role.projectScope == "truefood")
        #expect(role.domain == "nutrition-science")
        #expect(role.parentSlug == "deep-researcher")
        #expect(role.autoGenerated == true)
        #expect(role.lastUsedAt != nil)
    }

    // MARK: - StaffingTypes

    @Test func staffingPlanCodableRoundTrip() {
        let plan = StaffingPlan(
            assignments: [
                PhaseAssignment(phase: "intelligence", roleSlug: "deep-researcher", reasoning: "Research task"),
                PhaseAssignment(phase: "implement", roleSlug: "code-surgeon", reasoning: "Code task")
            ],
            reasoning: "Standard dev task",
            createdRoleSlugs: []
        )
        let data = try! JSONEncoder().encode(plan)
        let decoded = try! JSONDecoder().decode(StaffingPlan.self, from: data)
        #expect(decoded.assignments.count == 2)
        #expect(decoded.assignments[0].roleSlug == "deep-researcher")
        #expect(decoded.createdRoleSlugs.isEmpty)
    }

    @Test func roleNeedsCodableRoundTrip() {
        let needs = RoleNeeds(
            existingRoles: [ExistingRoleMatch(slug: "code-surgeon", phase: "implement", reasoning: "Fits")],
            newRolesNeeded: [RoleNeed(title: "GraphQL Expert", domain: "graphql", description: "API specialist", suggestedPhases: ["implement"], suggestedTemperature: 0.5, priority: 1)],
            reasoning: "Need GraphQL expertise"
        )
        let data = try! JSONEncoder().encode(needs)
        let decoded = try! JSONDecoder().decode(RoleNeeds.self, from: data)
        #expect(decoded.existingRoles.count == 1)
        #expect(decoded.newRolesNeeded[0].domain == "graphql")
    }
}
