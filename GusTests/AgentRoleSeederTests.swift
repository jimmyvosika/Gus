import Testing
@testable import Gus

@Test func allSeedRolesHaveUniqueSlugs() {
    let defs = AgentRoleSeeder.allDefinitions
    let slugs = defs.map(\.slug)
    let uniqueSlugs = Set(slugs)
    #expect(slugs.count == uniqueSlugs.count, "Duplicate slugs found: \(slugs.filter { s in slugs.filter { $0 == s }.count > 1 })")
}

@Test func seedRoleCount() {
    let defs = AgentRoleSeeder.allDefinitions
    #expect(defs.count == 74, "Expected 74 seed roles, got \(defs.count)")
}

@Test func allSeedRolesHavePromptHash() {
    for def in AgentRoleSeeder.allDefinitions {
        #expect(!def.promptHash.isEmpty, "\(def.slug) missing promptHash")
    }
}

@Test func allSeedRolesHaveDomain() {
    for def in AgentRoleSeeder.allDefinitions {
        #expect(def.domain != nil, "\(def.slug) missing domain")
    }
}

@Test func generalRolesHaveNilScope() {
    for def in AgentRoleSeeder.generalDefinitions {
        #expect(def.projectScope == nil, "\(def.slug) should have nil projectScope")
    }
}

@Test func projectRolesHaveScope() {
    let scopedDefs = AgentRoleSeeder.allDefinitions.filter { $0.projectScope != nil }
    #expect(scopedDefs.count == 44, "Expected 44 scoped roles, got \(scopedDefs.count)")
    let scopes = Set(scopedDefs.compactMap(\.projectScope))
    #expect(scopes.contains("truefood"))
    #expect(scopes.contains("shopjimmy"))
    #expect(scopes.contains("brightpink"))
    #expect(scopes.contains("agentry"))
    #expect(scopes.contains("gus"))
    #expect(scopes.contains("particles"))
}

@Test func allPipelinePhasesUsed() {
    let phases = Set(["intelligence", "plan", "implement", "verify", "handoff"])
    let defs = AgentRoleSeeder.allDefinitions
    let coveredPhases = Set(defs.flatMap(\.pipelinePhases))
    for phase in phases {
        #expect(coveredPhases.contains(phase), "No role covers phase: \(phase)")
    }
}

@Test func promptHashMatchesContent() {
    for def in AgentRoleSeeder.allDefinitions {
        let computed = AgentRole.computePromptHash(for: def.systemPrompt)
        #expect(def.promptHash == computed, "\(def.slug) promptHash mismatch")
    }
}

@Test func phaseMigrationDoesNotUseOldNames() {
    let oldPhases = ["investigating", "decomposing", "executing", "delivering"]
    for def in AgentRoleSeeder.allDefinitions {
        for oldPhase in oldPhases {
            #expect(!def.pipelinePhases.contains(oldPhase), "\(def.slug) still uses old phase name: \(oldPhase)")
        }
    }
}
