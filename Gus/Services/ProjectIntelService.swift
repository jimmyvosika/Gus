import Foundation
import CryptoKit
import os

/// Lightweight project context snapshot used by IntakeEngine and Q&A prompts.
///
/// Originally nested inside the now-removed `ProjectContextScanner`. Kept as a
/// standalone type for backward compatibility with IntakeEngine's prompt builder.
struct ProjectContext: Sendable {
    /// Contents of `.gus/gus.md` if it exists
    var gusKnowledge: String?

    /// Shallow file listing (top-level + 1 level deep), capped at 200
    var fileTree: [String]

    /// Known context files found: filename → first 100 lines of content
    var contextFiles: [String: String]

    /// Recent `.gus/tasks/*.md` file contents (most recent 5)
    var pastTaskNotes: [String]

    /// Whether the project has image/asset directories
    var hasDesignAssets: Bool

    /// Detected tech stack from file extensions and configs
    var detectedStack: [String]

    /// Brief human-readable summary of what was found
    var summary: String {
        var parts: [String] = []
        parts.append("\(fileTree.count) files found")
        if gusKnowledge != nil { parts.append("gus.md detected") }
        if !detectedStack.isEmpty { parts.append(detectedStack.joined(separator: ", ") + " project") }
        if hasDesignAssets { parts.append("design assets found") }
        if !pastTaskNotes.isEmpty { parts.append("\(pastTaskNotes.count) past task notes") }
        return parts.joined(separator: " · ")
    }

    static let empty = ProjectContext(
        gusKnowledge: nil,
        fileTree: [],
        contextFiles: [:],
        pastTaskNotes: [],
        hasDesignAssets: false,
        detectedStack: []
    )
}

/// Core intelligence service that owns all project understanding via GusIntel.
///
/// Replaces ProjectContextScanner and KnowledgeFileManager with a unified model
/// that supports full scans, incremental scans, persistence, and LLM context generation.
final class ProjectIntelService: @unchecked Sendable {

    private let logger = Logger(subsystem: "com.gus", category: "ProjectIntelService")
    private let fm = FileManager.default
    private let treeSitterParser = TreeSitterParser()

    /// In-memory cache keyed by folder path
    private var cache: [String: GusIntel] = [:]

    // MARK: - Skip Directories

    private static let skipDirs: Set<String> = [
        ".git", "node_modules", ".build", "DerivedData", "__pycache__",
        ".next", "dist", "Pods", ".swiftpm", "vendor", ".gus",
    ]

    // MARK: - Language Map

    private static let languageMap: [String: String] = [
        "swift": "Swift", "ts": "TypeScript", "tsx": "TypeScript",
        "js": "JavaScript", "jsx": "JavaScript", "py": "Python",
        "rb": "Ruby", "go": "Go", "rs": "Rust", "java": "Java",
        "kt": "Kotlin", "c": "C", "h": "C", "cpp": "C++", "hpp": "C++",
        "cs": "C#", "php": "PHP", "json": "JSON", "yaml": "YAML",
        "yml": "YAML", "md": "Markdown", "html": "HTML", "css": "CSS",
        "scss": "SCSS", "sql": "SQL", "sh": "Shell", "toml": "TOML",
        "xml": "XML",
    ]

    // MARK: - Config Stack Detection

    private static let configStackMap: [String: String] = [
        "Package.swift": "Swift Package Manager",
        "project.yml": "XcodeGen",
        "package.json": "Node.js",
        "tsconfig.json": "TypeScript",
        "requirements.txt": "Python (pip)",
        "Podfile": "CocoaPods",
        "Gemfile": "Ruby (Bundler)",
        "Cargo.toml": "Rust (Cargo)",
        "go.mod": "Go Modules",
        "Makefile": "Make",
        "Dockerfile": "Docker",
        "docker-compose.yml": "Docker Compose",
        "Procfile": "Procfile",
    ]

    /// Config files whose contents we parse for dependency info.
    private static let configFilesToRead: Set<String> = [
        "Package.swift", "project.yml", "package.json", "tsconfig.json",
        "requirements.txt", "Podfile", "Gemfile", "Cargo.toml", "go.mod",
        "Makefile", "Dockerfile", "docker-compose.yml", ".env.example", "Procfile",
    ]

    // MARK: - Build Command Inference

    private static let buildCommandMap: [String: (key: String, value: String)] = [
        "Package.swift": ("swift", "swift build"),
        "project.yml": ("xcodegen", "xcodegen generate && xcodebuild build"),
        "package.json": ("npm", "npm run build"),
        "Cargo.toml": ("cargo", "cargo build"),
        "go.mod": ("go", "go build ./..."),
        "Makefile": ("make", "make"),
        "Gemfile": ("bundle", "bundle exec rake"),
        "requirements.txt": ("python", "python -m pytest"),
    ]

    // MARK: - Public API

    /// Read cached intel (fast, no I/O if already loaded).
    func intel(for project: Project) -> GusIntel? {
        let path = project.localFolderPath
        if let cached = cache[path] { return cached }
        // Try loading from disk
        if let loaded = loadFromDisk(folderPath: path) {
            cache[path] = loaded
            return loaded
        }
        return nil
    }

    /// Path-based cache lookup — used by ProjectContextIndex.
    func intelByPath(_ path: String) -> GusIntel? {
        if let cached = cache[path] { return cached }
        if let loaded = loadFromDisk(folderPath: path) {
            cache[path] = loaded
            return loaded
        }
        return nil
    }

    /// Full scan — walks entire tree, reads configs, detects everything.
    func fullScan(project: Project) async -> GusIntel {
        let folderPath = project.localFolderPath
        let folderURL = URL(fileURLWithPath: folderPath)
        logger.info("Starting full scan: \(folderPath)")

        var intel = GusIntel(projectName: project.name, folderPath: folderPath)

        // 1. Walk directory tree and build file index
        let entries = walkDirectory(at: folderURL, root: folderURL)
        intel.fileIndex.files = entries
        intel.fileIndex.totalFiles = entries.count

        // Compute language counts
        var langCounts: [String: Int] = [:]
        for entry in entries {
            langCounts[entry.language, default: 0] += 1
        }
        intel.fileIndex.byLanguage = langCounts

        // 2. Detect tech stack
        let topLanguages = langCounts
            .filter { $0.key != "Unknown" }
            .sorted { $0.value > $1.value }
            .prefix(10)
            .map { $0.key }
        intel.techStack.languages = Array(topLanguages)

        // Detect frameworks / build tools from config files
        var frameworks: Set<String> = []
        var buildTools: Set<String> = []
        let topLevelFiles = Set(entries.map { ($0.path as NSString).lastPathComponent })

        for (configFile, tech) in Self.configStackMap {
            if fm.fileExists(atPath: folderURL.appendingPathComponent(configFile).path) {
                if ["Swift Package Manager", "XcodeGen", "CocoaPods", "Ruby (Bundler)",
                    "Rust (Cargo)", "Go Modules", "Make", "Docker", "Docker Compose"].contains(tech) {
                    buildTools.insert(tech)
                } else {
                    frameworks.insert(tech)
                }
            }
        }
        intel.techStack.frameworks = frameworks.sorted()
        intel.techStack.buildTools = buildTools.sorted()

        // Infer build commands
        var buildCommands: [String: String] = [:]
        for (configFile, cmd) in Self.buildCommandMap {
            if fm.fileExists(atPath: folderURL.appendingPathComponent(configFile).path) {
                buildCommands[cmd.key] = cmd.value
            }
        }
        intel.techStack.buildCommands = buildCommands

        // Detect testing frameworks
        var testing: Set<String> = []
        for entry in entries {
            let name = (entry.path as NSString).lastPathComponent.lowercased()
            if name.contains("test") || name.contains("spec") {
                if entry.language == "Swift" { testing.insert("XCTest") }
                if entry.language == "TypeScript" || entry.language == "JavaScript" {
                    testing.insert("Jest")
                }
                if entry.language == "Python" { testing.insert("pytest") }
                if entry.language == "Rust" { testing.insert("cargo test") }
            }
        }
        intel.techStack.testing = testing.sorted()

        // 3. Parse config files for dependencies
        intel.dependencies = parseDependencies(at: folderURL)

        // 4. Read existing .gus/gus.md and migrate to learnings
        if let gusMd = readGusMd(at: folderURL), !gusMd.isEmpty {
            let learning = Learning(
                date: Date(),
                taskTitle: "Migrated from gus.md",
                insights: gusMd.components(separatedBy: .newlines).filter { !$0.isEmpty }
            )
            intel.learnings.append(learning)
        }

        // 5. Detect architecture
        intel.architecture = detectArchitecture(entries: entries, folderURL: folderURL)

        // 6. Extract symbols via Tree-sitter (if available)
        let sourceExts: Set<String> = ["swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt"]
        let sourceEntries = entries
            .filter { sourceExts.contains(URL(fileURLWithPath: $0.path).pathExtension.lowercased()) }
            .map { (path: $0.path, fullPath: (folderPath as NSString).appendingPathComponent($0.path), language: $0.language) }
        intel.symbols = await treeSitterParser.parseFiles(entries: sourceEntries)

        // 7. Set scan timestamp
        intel.lastFullScanAt = Date()

        // 8. Persist
        saveToDisk(intel: intel, folderPath: folderPath)
        cache[folderPath] = intel

        logger.info("Full scan complete: \(entries.count) files, \(intel.techStack.languages.joined(separator: ", "))")
        return intel
    }

    /// Incremental scan — git diff since last scan, update changed files only.
    func incrementalScan(project: Project) async -> GusIntel {
        let folderPath = project.localFolderPath
        let folderURL = URL(fileURLWithPath: folderPath)

        guard var intel = intel(for: project) else {
            return await fullScan(project: project)
        }

        logger.info("Starting incremental scan: \(folderPath)")

        // Get changed files via git
        let changedOutput = await runProcess("git", args: ["diff", "--name-only", "HEAD"], in: folderPath)
        let untrackedOutput = await runProcess("git", args: ["ls-files", "--others", "--exclude-standard"], in: folderPath)

        let changedFiles = (changedOutput + "\n" + untrackedOutput)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // Get deleted files
        let deletedOutput = await runProcess("git", args: ["diff", "--name-only", "--diff-filter=D", "HEAD"], in: folderPath)
        let deletedFiles = Set(
            deletedOutput
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )

        // Remove deleted files from index
        intel.fileIndex.files.removeAll { deletedFiles.contains($0.path) }

        // Update / add changed files
        var configChanged = false
        for relativePath in changedFiles where !deletedFiles.contains(relativePath) {
            let fullURL = folderURL.appendingPathComponent(relativePath)
            guard fm.fileExists(atPath: fullURL.path) else { continue }

            // Check if this is in a skipped directory
            let components = relativePath.components(separatedBy: "/")
            if components.contains(where: { Self.skipDirs.contains($0) }) { continue }

            let entry = makeFileEntry(url: fullURL, relativePath: relativePath)

            if let idx = intel.fileIndex.files.firstIndex(where: { $0.path == relativePath }) {
                intel.fileIndex.files[idx] = entry
            } else {
                intel.fileIndex.files.append(entry)
            }

            // Check if a config file changed
            let filename = (relativePath as NSString).lastPathComponent
            if Self.configFilesToRead.contains(filename) {
                configChanged = true
            }
        }

        // Re-parse dependencies if config changed
        if configChanged {
            intel.dependencies = parseDependencies(at: folderURL)
        }

        // Update counts
        intel.fileIndex.totalFiles = intel.fileIndex.files.count
        var langCounts: [String: Int] = [:]
        for entry in intel.fileIndex.files {
            langCounts[entry.language, default: 0] += 1
        }
        intel.fileIndex.byLanguage = langCounts

        // Re-parse symbols for changed source files
        let sourceExts: Set<String> = ["swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt"]
        let changedSourceFiles = changedFiles.filter { path in
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            return sourceExts.contains(ext) && FileManager.default.fileExists(atPath: (folderPath as NSString).appendingPathComponent(path))
        }

        for path in changedSourceFiles {
            let fullPath = (folderPath as NSString).appendingPathComponent(path)
            let language = Self.languageMap[URL(fileURLWithPath: path).pathExtension.lowercased()] ?? "Other"
            if let symbols = await treeSitterParser.parseFile(at: fullPath, language: language) {
                var s = symbols
                s.path = path
                if let idx = intel.symbols.firstIndex(where: { $0.path == path }) {
                    intel.symbols[idx] = s
                } else {
                    intel.symbols.append(s)
                }
            }
        }

        intel.lastIncrementalScanAt = Date()

        saveToDisk(intel: intel, folderPath: folderPath)
        cache[folderPath] = intel

        logger.info("Incremental scan complete: \(changedFiles.count) changed, \(deletedFiles.count) deleted")
        return intel
    }

    /// Ensure intel is fresh — incremental if stale, full if missing.
    func ensureFresh(project: Project) async -> GusIntel {
        if let existing = intel(for: project) {
            // If we have intel, do an incremental scan
            if existing.lastFullScanAt != nil {
                return await incrementalScan(project: project)
            }
        }
        // No intel at all — full scan
        return await fullScan(project: project)
    }

    /// Record completed task — append learnings, update recentChanges.
    func recordTaskCompletion(
        project: Project,
        taskTitle: String,
        filesChanged: [String],
        learnings: [String],
        issues: [KnownIssue] = []
    ) {
        let folderPath = project.localFolderPath
        guard var intel = cache[folderPath] ?? loadFromDisk(folderPath: folderPath) else {
            logger.warning("Cannot record task — no intel for \(folderPath)")
            return
        }

        let learning = Learning(date: Date(), taskTitle: taskTitle, insights: learnings)
        intel.learnings.append(learning)

        let change = RecentChange(date: Date(), summary: taskTitle, filesChanged: filesChanged)
        intel.recentChanges.append(change)

        // Keep recent changes trimmed to last 50
        if intel.recentChanges.count > 50 {
            intel.recentChanges = Array(intel.recentChanges.suffix(50))
        }

        // Append new issues
        intel.knownIssues.append(contentsOf: issues)

        saveToDisk(intel: intel, folderPath: folderPath)
        cache[folderPath] = intel

        logger.info("Recorded task completion: \(taskTitle)")
    }

    /// Get context summary for LLM prompts.
    func contextSummary(for project: Project) -> String {
        guard let intel = intel(for: project) else {
            return "No project intelligence available. A scan has not been performed yet."
        }

        var parts: [String] = []

        parts.append("## Project: \(intel.projectName)")
        parts.append("Path: \(intel.folderPath)")

        if !intel.techStack.languages.isEmpty {
            parts.append("Languages: \(intel.techStack.languages.joined(separator: ", "))")
        }
        if !intel.techStack.frameworks.isEmpty {
            parts.append("Frameworks: \(intel.techStack.frameworks.joined(separator: ", "))")
        }
        if !intel.techStack.buildTools.isEmpty {
            parts.append("Build tools: \(intel.techStack.buildTools.joined(separator: ", "))")
        }
        if !intel.techStack.buildCommands.isEmpty {
            let cmds = intel.techStack.buildCommands.map { "\($0.key): `\($0.value)`" }
            parts.append("Build commands: \(cmds.joined(separator: ", "))")
        }

        parts.append("Files: \(intel.fileIndex.totalFiles)")
        if !intel.fileIndex.byLanguage.isEmpty {
            let top = intel.fileIndex.byLanguage.sorted { $0.value > $1.value }.prefix(5)
            let breakdown = top.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            parts.append("Breakdown: \(breakdown)")
        }

        if !intel.symbols.isEmpty {
            let totalFuncs = intel.symbols.reduce(0) { $0 + $1.functions.count }
            let totalClasses = intel.symbols.reduce(0) { $0 + $1.classes.count }
            parts.append("SYMBOLS: \(totalFuncs) functions, \(totalClasses) classes across \(intel.symbols.count) parsed files")
        }

        if !intel.architecture.pattern.isEmpty {
            parts.append("Architecture: \(intel.architecture.pattern)")
        }
        if !intel.architecture.modules.isEmpty {
            let mods = intel.architecture.modules.map { "\($0.name) (\($0.fileCount) files)" }
            parts.append("Modules: \(mods.joined(separator: ", "))")
        }
        if !intel.architecture.entryPoints.isEmpty {
            parts.append("Entry points: \(intel.architecture.entryPoints.joined(separator: ", "))")
        }

        if !intel.dependencies.packages.isEmpty {
            let deps = intel.dependencies.packages.prefix(20).map { dep in
                dep.version.map { "\(dep.name)@\($0)" } ?? dep.name
            }
            parts.append("Dependencies (\(intel.dependencies.packages.count)): \(deps.joined(separator: ", "))")
        }

        if !intel.conventions.patterns.isEmpty {
            parts.append("Conventions: \(intel.conventions.patterns.joined(separator: "; "))")
        }

        if !intel.learnings.isEmpty {
            let recent = intel.learnings.suffix(5)
            let summaries = recent.map { "- \($0.taskTitle): \($0.insights.joined(separator: "; "))" }
            parts.append("Recent learnings:\n\(summaries.joined(separator: "\n"))")
        }

        if !intel.knownIssues.isEmpty {
            let issues = intel.knownIssues.prefix(5).map { "- [\($0.priority)] \($0.description)" }
            parts.append("Known issues:\n\(issues.joined(separator: "\n"))")
        }

        if let lastScan = intel.lastFullScanAt {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .abbreviated
            parts.append("Last full scan: \(formatter.localizedString(for: lastScan, relativeTo: Date()))")
        }

        return parts.joined(separator: "\n")
    }

    /// Produces a ProjectContext snapshot from GusIntel for backward compatibility.
    func toProjectContext(intel: GusIntel) -> ProjectContext {
        let fileTree = intel.fileIndex.files.prefix(200).map(\.path)

        var contextFiles: [String: String] = [:]
        for (name, content) in intel.dependencies.configFiles {
            contextFiles[name] = String(content.prefix(3000))
        }

        let gusKnowledge: String? = intel.learnings.isEmpty ? nil :
            intel.learnings.map { "## Task: \($0.taskTitle)\n\($0.insights.joined(separator: "\n"))" }
                .joined(separator: "\n\n")

        return ProjectContext(
            gusKnowledge: gusKnowledge,
            fileTree: Array(fileTree),
            contextFiles: contextFiles,
            pastTaskNotes: intel.learnings.suffix(5).map { l in
                "## Task: \(l.taskTitle)\n" + l.insights.joined(separator: "\n")
            },
            hasDesignAssets: intel.fileIndex.files.contains { f in
                let ext = URL(fileURLWithPath: f.path).pathExtension.lowercased()
                return ["png", "jpg", "jpeg", "svg", "fig", "sketch", "psd", "ai"].contains(ext)
            },
            detectedStack: intel.techStack.languages + intel.techStack.frameworks
        )
    }

    // MARK: - Directory Walking

    private func walkDirectory(at url: URL, root: URL) -> [FileIndex.FileEntry] {
        var entries: [FileIndex.FileEntry] = []

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return entries }

        while let itemURL = enumerator.nextObject() as? URL {
            let resourceValues = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = resourceValues?.isDirectory ?? false

            if isDir {
                let dirName = itemURL.lastPathComponent
                if Self.skipDirs.contains(dirName) {
                    enumerator.skipDescendants()
                    continue
                }
                continue
            }

            let relativePath = itemURL.path.replacingOccurrences(of: root.path + "/", with: "")
            let entry = makeFileEntry(
                url: itemURL,
                relativePath: relativePath,
                resourceValues: resourceValues
            )
            entries.append(entry)
        }

        return entries
    }

    private func makeFileEntry(
        url: URL,
        relativePath: String,
        resourceValues: URLResourceValues? = nil
    ) -> FileIndex.FileEntry {
        let rv = resourceValues ?? (try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]))
        let size = rv?.fileSize ?? 0
        let modified = rv?.contentModificationDate ?? Date()
        let ext = url.pathExtension.lowercased()
        let language = Self.languageMap[ext] ?? "Unknown"
        let hash = computeHash(for: url)

        return FileIndex.FileEntry(
            path: relativePath,
            language: language,
            sizeBytes: size,
            lastModified: modified,
            contentHash: hash
        )
    }

    // MARK: - Hashing

    private func computeHash(for url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 8192) // First 8KB
        let digest = SHA256.hash(data: data)
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Dependency Parsing

    private func parseDependencies(at folderURL: URL) -> Dependencies {
        var deps = Dependencies()
        var configContents: [String: String] = [:]

        for filename in Self.configFilesToRead {
            let fileURL = folderURL.appendingPathComponent(filename)
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            configContents[filename] = String(content.prefix(5000))
        }
        deps.configFiles = configContents

        // Parse package.json
        if let json = configContents["package.json"],
           let data = json.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let dependencies = obj["dependencies"] as? [String: String] {
                for (name, version) in dependencies {
                    deps.packages.append(Dependencies.PackageDep(name: name, version: version, source: "npm"))
                }
            }
            if let devDeps = obj["devDependencies"] as? [String: String] {
                for (name, version) in devDeps {
                    deps.packages.append(Dependencies.PackageDep(name: name, version: version, source: "npm-dev"))
                }
            }
        }

        // Parse requirements.txt
        if let reqs = configContents["requirements.txt"] {
            for line in reqs.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
                let parts = trimmed.components(separatedBy: "==")
                let name = parts[0].trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: ">=")[0]
                    .components(separatedBy: "<=")[0]
                    .components(separatedBy: "~=")[0]
                    .trimmingCharacters(in: .whitespaces)
                let version = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
                deps.packages.append(Dependencies.PackageDep(name: name, version: version, source: "pip"))
            }
        }

        // Parse Cargo.toml (simple extraction)
        if let cargo = configContents["Cargo.toml"] {
            var inDeps = false
            for line in cargo.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "[dependencies]" { inDeps = true; continue }
                if trimmed.hasPrefix("[") { inDeps = false; continue }
                if inDeps, trimmed.contains("=") {
                    let parts = trimmed.components(separatedBy: "=")
                    let name = parts[0].trimmingCharacters(in: .whitespaces)
                    let version = parts.count > 1
                        ? parts[1].trimmingCharacters(in: .init(charactersIn: " \""))
                        : nil
                    deps.packages.append(Dependencies.PackageDep(name: name, version: version, source: "cargo"))
                }
            }
        }

        // Parse go.mod (require block)
        if let gomod = configContents["go.mod"] {
            var inRequire = false
            for line in gomod.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("require (") || trimmed == "require (" { inRequire = true; continue }
                if trimmed == ")" { inRequire = false; continue }
                if inRequire {
                    let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
                    if parts.count >= 2 {
                        deps.packages.append(Dependencies.PackageDep(name: parts[0], version: parts[1], source: "go"))
                    }
                }
            }
        }

        // Parse Gemfile (simple gem extraction)
        if let gemfile = configContents["Gemfile"] {
            for line in gemfile.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("gem ") else { continue }
                let parts = trimmed.dropFirst(4)
                    .trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: ",")
                let name = parts[0].trimmingCharacters(in: .init(charactersIn: " '\""))
                let version = parts.count > 1
                    ? parts[1].trimmingCharacters(in: .init(charactersIn: " '\"~>"))
                    : nil
                deps.packages.append(Dependencies.PackageDep(name: name, version: version, source: "gem"))
            }
        }

        return deps
    }

    // MARK: - Architecture Detection

    private func detectArchitecture(entries: [FileIndex.FileEntry], folderURL: URL) -> Architecture {
        var arch = Architecture()

        // Group files by top-level directory to form modules
        var moduleFiles: [String: [FileIndex.FileEntry]] = [:]
        for entry in entries {
            let components = entry.path.components(separatedBy: "/")
            let moduleName = components.count > 1 ? components[0] : "(root)"
            moduleFiles[moduleName, default: []].append(entry)
        }

        // Build modules
        for (name, files) in moduleFiles.sorted(by: { $0.key < $1.key }) {
            guard files.count >= 2 else { continue }
            let keyFiles = files
                .sorted { $0.sizeBytes > $1.sizeBytes }
                .prefix(5)
                .map { $0.path }

            let mod = Architecture.Module(
                name: name,
                path: name == "(root)" ? "." : name,
                description: describeModule(name: name, files: files),
                fileCount: files.count,
                keyFiles: Array(keyFiles)
            )
            arch.modules.append(mod)
        }

        // Detect entry points
        let entryPointNames: Set<String> = [
            "main.swift", "App.swift", "AppDelegate.swift",
            "index.ts", "index.js", "main.ts", "main.js",
            "main.py", "__main__.py", "app.py",
            "main.go", "main.rs", "Program.cs",
        ]
        for entry in entries {
            let filename = (entry.path as NSString).lastPathComponent
            if entryPointNames.contains(filename) {
                arch.entryPoints.append(entry.path)
            }
            // Also detect *App.swift pattern (SwiftUI)
            if filename.hasSuffix("App.swift") {
                arch.entryPoints.append(entry.path)
            }
        }
        arch.entryPoints = Array(Set(arch.entryPoints)).sorted()

        // Infer architecture pattern
        let dirNames = Set(moduleFiles.keys.map { $0.lowercased() })
        if dirNames.contains("views") && dirNames.contains("viewmodels") && dirNames.contains("models") {
            arch.pattern = "MVVM"
        } else if dirNames.contains("views") && dirNames.contains("controllers") && dirNames.contains("models") {
            arch.pattern = "MVC"
        } else if dirNames.contains("features") || dirNames.contains("modules") {
            arch.pattern = "Feature-based"
        } else if dirNames.contains("src") && dirNames.contains("lib") {
            arch.pattern = "Library"
        } else if dirNames.contains("components") && dirNames.contains("pages") {
            arch.pattern = "Component-based (SPA)"
        } else if !moduleFiles.isEmpty {
            arch.pattern = "Standard"
        }

        return arch
    }

    private func describeModule(name: String, files: [FileIndex.FileEntry]) -> String {
        let languages = Set(files.map { $0.language }).filter { $0 != "Unknown" }
        let langStr = languages.sorted().joined(separator: ", ")
        return "\(files.count) files" + (langStr.isEmpty ? "" : " (\(langStr))")
    }

    // MARK: - gus.md Migration

    private func readGusMd(at folderURL: URL) -> String? {
        let path = folderURL.appendingPathComponent(".gus/gus.md")
        guard fm.fileExists(atPath: path.path) else { return nil }
        return try? String(contentsOf: path, encoding: .utf8)
    }

    // MARK: - Persistence

    private func gusIntelURL(folderPath: String) -> URL {
        URL(fileURLWithPath: folderPath)
            .appendingPathComponent(".gus")
            .appendingPathComponent("gus-intel.json")
    }

    private func saveToDisk(intel: GusIntel, folderPath: String) {
        let url = gusIntelURL(folderPath: folderPath)
        let dirURL = url.deletingLastPathComponent()

        do {
            if !fm.fileExists(atPath: dirURL.path) {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(intel)
            try data.write(to: url, options: .atomic)
            logger.debug("Saved intel to \(url.path)")
        } catch {
            logger.error("Failed to save intel: \(error.localizedDescription)")
        }
    }

    private func loadFromDisk(folderPath: String) -> GusIntel? {
        let url = gusIntelURL(folderPath: folderPath)
        guard fm.fileExists(atPath: url.path) else { return nil }

        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(GusIntel.self, from: data)
        } catch {
            logger.error("Failed to load intel from \(url.path): \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Process Helper

    private func runProcess(_ command: String, args: [String], in directory: String) async -> String {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + args
            process.currentDirectoryURL = URL(fileURLWithPath: directory)

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()

            do {
                try process.run()
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: output)
            } catch {
                continuation.resume(returning: "")
            }
        }
    }
}
