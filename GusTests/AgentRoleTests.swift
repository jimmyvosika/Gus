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
