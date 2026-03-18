import Foundation
import SwiftData
import os

actor ProjectConfigService {
    private let skillPackageService: SkillPackageService
    // NOTE: ModelContext access from this actor follows the same pattern as RoleCalibrationEngine
    // and other services in this codebase. All SwiftData calls originate from a MainActor-constructed
    // context. This is a pragmatic workaround for Swift 6 actor isolation constraints.
    nonisolated(unsafe) private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "ProjectConfigService")

    @MainActor
    init(skillPackageService: SkillPackageService, modelContext: ModelContext) {
        self.skillPackageService = skillPackageService
        self.modelContext = modelContext
    }

    static var configsDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Gus/ProjectConfigs", isDirectory: true)
    }

    // MARK: - Export

    func exportProjectConfig(
        projectSlug: String,
        projectName: String,
        projectPath: String
    ) async throws -> URL {
        let outputDir = Self.configsDirectory.appendingPathComponent(projectSlug, isDirectory: true)
        let skillsSubdir = outputDir.appendingPathComponent("skills", isDirectory: true)
        try FileManager.default.createDirectory(at: skillsSubdir, withIntermediateDirectories: true)

        let descriptor = FetchDescriptor<AgentRole>()
        let allRoles = (try? modelContext.fetch(descriptor)) ?? []
        let projectRoles = allRoles.filter { $0.projectScope == projectSlug && $0.isActive }
        let roleSlugs = projectRoles.map(\.slug)

        var packageNames: [String] = []

        if !roleSlugs.isEmpty {
            let packageName = "\(projectSlug)-specialists"
            let exportedPackageURL = try await skillPackageService.exportSkillPackage(
                roleSlugs: roleSlugs,
                name: packageName,
                description: "\(projectName) role specialists",
                includeTestPrompts: true
            )
            let dest = skillsSubdir.appendingPathComponent(packageName, isDirectory: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: exportedPackageURL, to: dest)
            packageNames.append(packageName)
        }

        // Copy MCP config if present
        if !projectPath.isEmpty {
            let mcpSource = URL(fileURLWithPath: projectPath).appendingPathComponent(".gus/mcp.json")
            if FileManager.default.fileExists(atPath: mcpSource.path) {
                let mcpDest = outputDir.appendingPathComponent("mcp-config.json")
                try? FileManager.default.copyItem(at: mcpSource, to: mcpDest)
            }
        }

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
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: outputDir.appendingPathComponent("project.json"))

        logger.info("Exported project config for '\(projectSlug)'")
        return outputDir
    }

    // MARK: - Import

    func importProjectConfig(
        from url: URL,
        projectPath: String,
        collisionStrategy: CollisionStrategy = .skip
    ) async throws -> ProjectImportResult {
        let manifestURL = url.appendingPathComponent("project.json")
        let manifestData = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(ProjectConfigManifest.self, from: manifestData)

        var rolesTotal = ImportResult()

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

        var mcpRestored = false
        if !projectPath.isEmpty {
            let mcpBundle = url.appendingPathComponent("mcp-config.json")
            if FileManager.default.fileExists(atPath: mcpBundle.path) {
                let mcpDest = URL(fileURLWithPath: projectPath).appendingPathComponent(".gus/mcp.json")
                try? FileManager.default.createDirectory(at: mcpDest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: mcpBundle, to: mcpDest)
                mcpRestored = true
            }
        }

        logger.info("Imported project config '\(manifest.name)'")
        return ProjectImportResult(importResult: rolesTotal, mcpRestored: mcpRestored, projectName: manifest.name)
    }
}

struct ProjectImportResult {
    var importResult: ImportResult
    var mcpRestored: Bool
    var projectName: String
}
