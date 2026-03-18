import Foundation
import SwiftData
import os

actor SkillPackageService {
    // NOTE: ModelContext access from this actor follows the same pattern as RoleCalibrationEngine
    // and other services in this codebase. All SwiftData calls originate from a MainActor-constructed
    // context. This is a pragmatic workaround for Swift 6 actor isolation constraints.
    nonisolated(unsafe) private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "SkillPackageService")

    @MainActor
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Storage

    static var skillsDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Gus/Skills", isDirectory: true)
    }

    // MARK: - Export

    func exportSkillPackage(
        roleSlugs: [String],
        name: String,
        description: String,
        includeTestPrompts: Bool = true
    ) async throws -> URL {
        let descriptor = FetchDescriptor<AgentRole>()
        let allRoles = (try? modelContext.fetch(descriptor)) ?? []
        let activeRoles = allRoles.filter { roleSlugs.contains($0.slug) && $0.isActive }

        guard !activeRoles.isEmpty else {
            throw SkillPackageError.noRolesFound(roleSlugs)
        }

        let packageDir = Self.skillsDirectory.appendingPathComponent(name, isDirectory: true)
        let rolesDir = packageDir.appendingPathComponent("roles", isDirectory: true)
        let promptsDir = packageDir.appendingPathComponent("test-prompts", isDirectory: true)

        try FileManager.default.createDirectory(at: rolesDir, withIntermediateDirectories: true)
        if includeTestPrompts {
            try FileManager.default.createDirectory(at: promptsDir, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        for role in activeRoles {
            let codable = AgentRoleCodable(from: role)
            let data = try encoder.encode(codable)
            let fileURL = rolesDir.appendingPathComponent("\(role.slug).json")
            try data.write(to: fileURL)
        }

        if includeTestPrompts {
            let promptDescriptor = FetchDescriptor<CalibrationTestPrompt>()
            let allPrompts = (try? modelContext.fetch(promptDescriptor)) ?? []
            let relevantPrompts = allPrompts.filter { prompt in
                let targets = prompt.targetRoleSlugs
                return !targets.isEmpty && targets.contains(where: { roleSlugs.contains($0) })
            }
            for (idx, prompt) in relevantPrompts.enumerated() {
                let codable = TestPromptCodable(from: prompt)
                let data = try encoder.encode(codable)
                let fileURL = promptsDir.appendingPathComponent("prompt-\(idx + 1).json")
                try data.write(to: fileURL)
            }
        }

        let markdown = generateSkillMd(name: name, description: description, roles: activeRoles)
        try markdown.write(to: packageDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let manifest = SkillPackageManifest(
            name: name,
            version: "1.0.0",
            description: description,
            author: ProcessInfo.processInfo.fullUserName,
            projectScope: activeRoles.first?.projectScope,
            domain: activeRoles.first?.domain,
            roles: activeRoles.map(\.slug),
            createdAt: Date(),
            gusMinVersion: "1.0.0"
        )
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: packageDir.appendingPathComponent("skill.json"))

        logger.info("Exported skill package '\(name)' with \(activeRoles.count) roles")
        return packageDir
    }

    // MARK: - SKILL.md

    private func generateSkillMd(name: String, description: String, roles: [AgentRole]) -> String {
        var md = "# \(name)\n\n\(description)\n\n## Roles Included\n\n"
        md += "| Role | Category | Domain | Summary |\n"
        md += "|------|----------|--------|---------|\n"
        for role in roles.sorted(by: { $0.name < $1.name }) {
            let domain = role.domain ?? "—"
            let summary = String(role.summary.prefix(60))
            md += "| \(role.name) | \(role.category) | \(domain) | \(summary)... |\n"
        }
        md += "\n## Installation\n\nImport this skill pack via GUS Settings → Skills → Import.\n"
        return md
    }

    // MARK: - Import

    func importSkillPackage(
        from url: URL,
        collisionStrategy: CollisionStrategy = .skip
    ) async throws -> ImportResult {
        var result = ImportResult()

        let packageDir: URL
        if url.pathExtension == "zip" {
            packageDir = try await unzip(url)
        } else {
            packageDir = url
        }

        let manifestURL = packageDir.appendingPathComponent("skill.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw SkillPackageError.missingManifest(packageDir)
        }
        let manifestData = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        _ = try decoder.decode(SkillPackageManifest.self, from: manifestData)

        let existingDescriptor = FetchDescriptor<AgentRole>()
        let existingRoles = (try? modelContext.fetch(existingDescriptor)) ?? []
        let activeSlugs = Set(existingRoles.filter(\.isActive).map(\.slug))

        let rolesDir = packageDir.appendingPathComponent("roles")
        if FileManager.default.fileExists(atPath: rolesDir.path) {
            let roleFiles = (try? FileManager.default.contentsOfDirectory(at: rolesDir, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "json" } ?? []
            for file in roleFiles {
                let data = try Data(contentsOf: file)
                let codable = try decoder.decode(AgentRoleCodable.self, from: data)
                let slug = codable.slug

                if activeSlugs.contains(slug) {
                    switch collisionStrategy {
                    case .skip:
                        result.rolesSkipped += 1
                        result.warnings.append("Skipped '\(slug)' — already exists")
                    case .replace:
                        for existing in existingRoles.filter({ $0.slug == slug && $0.isActive }) {
                            existing.isActive = false
                        }
                        modelContext.insert(codable.toAgentRole())
                        result.rolesReplaced += 1
                    case .rename:
                        let role = codable.toAgentRole()
                        role.slug = "\(slug)-imported"
                        role.name = "\(codable.name) (Imported)"
                        modelContext.insert(role)
                        result.rolesImported += 1
                    }
                } else {
                    modelContext.insert(codable.toAgentRole())
                    result.rolesImported += 1
                }
            }
        }

        let promptsDir = packageDir.appendingPathComponent("test-prompts")
        if FileManager.default.fileExists(atPath: promptsDir.path) {
            let promptFiles = (try? FileManager.default.contentsOfDirectory(at: promptsDir, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "json" } ?? []
            for file in promptFiles {
                let data = try Data(contentsOf: file)
                let codable = try decoder.decode(TestPromptCodable.self, from: data)
                modelContext.insert(codable.toPrompt())
                result.testPromptsImported += 1
            }
        }

        try? modelContext.save()
        logger.info("Imported: \(result.rolesImported) roles, \(result.rolesSkipped) skipped, \(result.rolesReplaced) replaced, \(result.testPromptsImported) prompts")
        return result
    }

    // MARK: - List Installed

    func installedPackages() -> [SkillPackageManifest] {
        let dir = Self.skillsDirectory
        guard let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return contents.compactMap { packageDir in
            let manifestURL = packageDir.appendingPathComponent("skill.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(SkillPackageManifest.self, from: data) else { return nil }
            return manifest
        }
    }

    func deletePackage(named name: String) throws {
        let dir = Self.skillsDirectory.appendingPathComponent(name)
        try FileManager.default.removeItem(at: dir)
        logger.info("Deleted skill package '\(name)'")
    }

    // MARK: - Private

    private func unzip(_ zipURL: URL) async throws -> URL {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-xk", zipURL.path, dest.path]

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: SkillPackageError.unzipFailed(zipURL))
                }
            }
            do {
                try p.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }

        let contents = (try? FileManager.default.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil)) ?? []
        return contents.first ?? dest
    }
}

// MARK: - Errors

enum SkillPackageError: Error, LocalizedError {
    case noRolesFound([String])
    case missingManifest(URL)
    case unzipFailed(URL)

    var errorDescription: String? {
        switch self {
        case .noRolesFound(let slugs): "No active roles found for slugs: \(slugs.joined(separator: ", "))"
        case .missingManifest(let url): "skill.json not found in \(url.lastPathComponent)"
        case .unzipFailed(let url): "Failed to unzip \(url.lastPathComponent)"
        }
    }
}
