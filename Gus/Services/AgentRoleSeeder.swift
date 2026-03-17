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
        // 6B additions
        let projectScope: String?
        let domain: String?
    }

    // MARK: - All Definitions (assembled from per-scope files)

    static var allDefinitions: [SeedDefinition] {
        generalDefinitions
        + trueFoodDefinitions
        + shopJimmyDefinitions
        + brightPinkDefinitions
        + agentryDefinitions
        + gusDefinitions
        + particlesDefinitions
    }

    // MARK: - Seed Orchestrator

    static func seedIfNeeded(context: ModelContext) {
        // Phase 1: Migrate old phase names in existing roles
        migratePhaseNames(context: context)

        // Phase 2: Check-before-insert by slug
        let existingDescriptor = FetchDescriptor<AgentRole>()
        let existingRoles = (try? context.fetch(existingDescriptor)) ?? []
        let existingSlugs = Set(existingRoles.map(\.slug))

        var inserted = 0
        for def in allDefinitions {
            guard !existingSlugs.contains(def.slug) else { continue }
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
            role.projectScope = def.projectScope
            role.domain = def.domain
            context.insert(role)
            inserted += 1
        }

        if inserted > 0 {
            try? context.save()
        }
    }

    // MARK: - Phase Migration

    /// Migrates old pipeline phase names to new names in existing roles.
    /// Safe to call multiple times — idempotent.
    private static func migratePhaseNames(context: ModelContext) {
        let descriptor = FetchDescriptor<AgentRole>()
        guard let roles = try? context.fetch(descriptor) else { return }

        let mapping = [
            "investigating": "intelligence",
            "decomposing": "plan",
            "executing": "implement",
            "delivering": "verify"
        ]

        var changed = false
        for role in roles {
            let oldPhases = role.pipelinePhases
            var newPhases = oldPhases.map { mapping[$0] ?? $0 }

            // delivering → verify + handoff split: if role had "delivering", also add "handoff"
            if oldPhases.contains("delivering") && !newPhases.contains("handoff") {
                // Communication roles get handoff; review roles stay verify-only
                let commCategories = [RoleCategory.communication.rawValue]
                if commCategories.contains(role.category) {
                    // Communication role: replace verify with handoff
                    newPhases = newPhases.map { $0 == "verify" ? "handoff" : $0 }
                }
                // Review roles keep verify (already mapped)
            }

            if newPhases != oldPhases {
                role.pipelinePhases = newPhases
                changed = true
            }
        }

        if changed {
            try? context.save()
        }
    }

    // MARK: - Helper

    static func makeDef(
        slug: String, name: String, summary: String, roleDescription: String,
        category: RoleCategory, systemPrompt: String, thinkingStyle: String,
        priorities: [String], outputFormat: String, temperature: Double,
        negativeConstraints: [String], pipelinePhases: [String],
        projectScope: String? = nil, domain: String? = nil
    ) -> SeedDefinition {
        SeedDefinition(
            slug: slug, name: name, summary: summary, roleDescription: roleDescription,
            category: category.rawValue, systemPrompt: systemPrompt,
            thinkingStyle: thinkingStyle, priorities: priorities, outputFormat: outputFormat,
            temperature: temperature, negativeConstraints: negativeConstraints,
            pipelinePhases: pipelinePhases,
            promptHash: AgentRole.computePromptHash(for: systemPrompt),
            projectScope: projectScope, domain: domain
        )
    }
}
