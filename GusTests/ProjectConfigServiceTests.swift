import Testing
import Foundation
import SwiftData
@testable import Gus

struct ProjectConfigServiceTests {

    @Test @MainActor func exportCreatesProjectJson() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
        let ctx = ModelContext(container)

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
            projectPath: ""
        )

        let projectJSON = url.appendingPathComponent("project.json")
        #expect(FileManager.default.fileExists(atPath: projectJSON.path))

        let data = try Data(contentsOf: projectJSON)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(ProjectConfigManifest.self, from: data)
        #expect(manifest.slug == "testproject")
        #expect(!manifest.skillPackages.isEmpty)

        try? FileManager.default.removeItem(at: url)
    }

    @Test @MainActor func exportWithNoRolesCreatesManifestWithEmptyPackages() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, CalibrationTestPrompt.self, configurations: config)
        let ctx = ModelContext(container)

        let skillService = SkillPackageService(modelContext: ctx)
        let projectService = ProjectConfigService(skillPackageService: skillService, modelContext: ctx)

        let url = try await projectService.exportProjectConfig(
            projectSlug: "emptyproject",
            projectName: "Empty Project",
            projectPath: ""
        )

        let projectJSON = url.appendingPathComponent("project.json")
        #expect(FileManager.default.fileExists(atPath: projectJSON.path))

        let data = try Data(contentsOf: projectJSON)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(ProjectConfigManifest.self, from: data)
        #expect(manifest.slug == "emptyproject")
        #expect(manifest.skillPackages.isEmpty)

        try? FileManager.default.removeItem(at: url)
    }
}
