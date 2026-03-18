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
    var selectedScope: String? = nil  // nil = "All Roles"

    /// All distinct project scopes that have at least one active role.
    var availableScopes: [String] {
        let scopes = Set(roles.compactMap(\.projectScope))
        return scopes.sorted()
    }

    var filteredRoles: [AgentRole] {
        var result = roles.filter { $0.isActive }

        // Scope filter
        if let scope = selectedScope {
            if scope == "__general__" {
                result = result.filter { $0.projectScope == nil }
            } else {
                result = result.filter { $0.projectScope == scope }
            }
        }

        if let cat = selectedCategory {
            let rawValue = cat.rawValue
            result = result.filter { $0.category == rawValue }
        }
        if !searchText.isEmpty {
            let query = searchText.lowercased()
            result = result.filter {
                $0.name.lowercased().contains(query) ||
                $0.summary.lowercased().contains(query) ||
                $0.slug.lowercased().contains(query) ||
                ($0.domain ?? "").lowercased().contains(query)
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
        newRole.projectScope = role.projectScope
        newRole.domain = role.domain
        newRole.parentSlug = role.parentSlug
        newRole.promptHash = AgentRole.computePromptHash(for: systemPrompt)
        newRole.isBuiltin = false
        newRole.isActive = true
        newRole.usageCount = 0

        modelContext.insert(newRole)
        try? modelContext.save()
        loadRoles()
        pruneOldVersions(slug: role.slug)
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
        dup.projectScope = role.projectScope
        dup.domain = role.domain
        dup.parentSlug = role.parentSlug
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

    // MARK: - Revert

    func revertToVersion(_ target: AgentRole, auditLedger: AuditLedgerService?) {
        let slug = target.slug
        let currentActive = roles.first(where: { $0.slug == slug && $0.isActive })
        let fromTag = currentActive?.versionTag ?? "unknown"

        for v in roles.filter({ $0.slug == slug }) {
            v.isActive = false
        }
        target.isActive = true
        try? modelContext.save()
        loadRoles()

        auditLedger?.record(
            .agentRoleReverted(slug: slug, fromVersion: fromTag, toVersion: target.versionTag),
            taskID: nil, personalityID: nil, modelID: nil
        )
        logger.info("Reverted \(slug) from \(fromTag) to \(target.versionTag)")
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

// MARK: - Testing

extension AgentRoleGalleryViewModel {
    static func __testMake() -> AgentRoleGalleryViewModel {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: AgentRole.self, configurations: config)
        return AgentRoleGalleryViewModel(modelContext: ModelContext(container))
    }
}
