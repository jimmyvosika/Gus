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

    @Test @MainActor func exportCreatesDirectoryWithManifest() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
        let ctx = ModelContext(container)

        let role = AgentRole()
        role.slug = "export-analyst"; role.name = "Export Analyst"; role.versionTag = "v1"
        role.systemPrompt = "You are an export analyst."
        role.promptHash = AgentRole.computePromptHash(for: role.systemPrompt)
        role.isActive = true; role.category = "review"
        ctx.insert(role); try ctx.save()

        let service = SkillPackageService(modelContext: ctx)
        let url = try await service.exportSkillPackage(
            roleSlugs: ["export-analyst"],
            name: "TestPackExport",
            description: "A test",
            includeTestPrompts: false
        )

        let manifestURL = url.appendingPathComponent("skill.json")
        #expect(FileManager.default.fileExists(atPath: manifestURL.path))

        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(SkillPackageManifest.self, from: data)
        #expect(manifest.roles.contains("export-analyst"))

        try? FileManager.default.removeItem(at: url)
    }

    @Test @MainActor func importRoundTrip() async throws {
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

        ctx.delete(role); try ctx.save()

        let result = try await service.importSkillPackage(from: exportURL, collisionStrategy: .skip)
        #expect(result.rolesImported == 1)
        #expect(result.rolesSkipped == 0)

        let descriptor = FetchDescriptor<AgentRole>()
        let all = (try? ctx.fetch(descriptor)) ?? []
        let imported = all.filter { $0.slug == "round-trip-role" }
        #expect(imported.count == 1)
        #expect(imported.first?.priorities == ["accuracy"])
        #expect(imported.first?.negativeConstraints == ["No guessing"])
        #expect(imported.first?.isBuiltin == false)

        try? FileManager.default.removeItem(at: exportURL)
    }

    @Test @MainActor func importCollisionSkip() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
        let ctx = ModelContext(container)

        let existing = AgentRole()
        existing.slug = "collision-role"; existing.name = "Existing"; existing.versionTag = "v1"
        existing.systemPrompt = "Existing prompt"
        existing.promptHash = AgentRole.computePromptHash(for: "Existing prompt")
        existing.isActive = true; existing.category = "review"
        ctx.insert(existing); try ctx.save()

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

    @Test @MainActor func importCollisionRename() async throws {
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

        let descriptor = FetchDescriptor<AgentRole>()
        let all = (try? ctx.fetch(descriptor)) ?? []
        let renamed = all.filter { $0.slug == "rename-role-imported" }
        #expect(renamed.count == 1)

        try? FileManager.default.removeItem(at: exportURL)
    }

    @Test @MainActor func exportIncludesTestPromptsForTargetedRoles() async throws {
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
}
