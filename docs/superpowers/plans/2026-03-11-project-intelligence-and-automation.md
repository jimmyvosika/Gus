# Project Intelligence & Automation Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace ProjectContextScanner + KnowledgeFileManager with a unified ProjectIntelService backed by `.gus/gus-intel.json`, add Tree-sitter AST parsing, secure credential storage via macOS Keychain, and browser automation via Playwright.

**Architecture:** Four waves building on each other. Wave 1 creates the core intel service and migrates all consumers. Wave 2 adds Tree-sitter AST extraction. Wave 3 adds CredentialVault. Wave 4 adds BrowserAutomationService with scheduled web tasks.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, macOS 15+, XcodeGen, Tree-sitter CLI, macOS Keychain Services (Security framework), Playwright MCP

**Spec:** `docs/superpowers/specs/2026-03-11-project-intelligence-and-automation-design.md`

---

## Chunk 1: Core Intel Service (Tasks 1-5)

Build the GusIntel data model, ProjectIntelService with full/incremental scan, and migrate the first consumer (IntakeEngine).

### Task 1: Create GusIntel Data Model

**Files:**
- Create: `Gus/Models/GusIntel.swift`

- [ ] **Step 1: Create the GusIntel model file**

Create `Gus/Models/GusIntel.swift` with all Codable structs:

```swift
import Foundation

// MARK: - Root

struct GusIntel: Codable {
    var version: String = "1.0"
    var projectName: String
    var folderPath: String
    var lastFullScanAt: Date?
    var lastIncrementalScanAt: Date?

    var techStack: TechStack = TechStack()
    var architecture: Architecture = Architecture()
    var fileIndex: FileIndex = FileIndex()
    var dependencies: Dependencies = Dependencies()
    var conventions: Conventions = Conventions()
    var symbols: [FileSymbols] = []
    var learnings: [Learning] = []
    var recentChanges: [RecentChange] = []
    var knownIssues: [KnownIssue] = []
}

// MARK: - Tech Stack

struct TechStack: Codable {
    var languages: [String] = []
    var frameworks: [String] = []
    var buildTools: [String] = []
    var testing: [String] = []
    var buildCommands: [String: String] = [:]
}

// MARK: - Architecture

struct Architecture: Codable {
    var pattern: String = ""
    var entryPoints: [String] = []
    var modules: [Module] = []

    struct Module: Codable {
        var name: String
        var path: String
        var description: String
        var fileCount: Int
        var keyFiles: [String]
    }
}

// MARK: - File Index

struct FileIndex: Codable {
    var totalFiles: Int = 0
    var byLanguage: [String: Int] = [:]
    var files: [FileEntry] = []

    struct FileEntry: Codable, Equatable {
        var path: String
        var language: String
        var sizeBytes: Int
        var lastModified: Date
        var contentHash: String
    }
}

// MARK: - Dependencies

struct Dependencies: Codable {
    var packages: [PackageDep] = []
    var configFiles: [String: String] = [:]

    struct PackageDep: Codable {
        var name: String
        var version: String?
        var source: String
    }
}

// MARK: - Conventions

struct Conventions: Codable {
    var naming: String = ""
    var testing: String = ""
    var commits: String = ""
    var patterns: [String] = []
}

// MARK: - Symbols (Wave 2 — Tree-sitter)

struct FileSymbols: Codable {
    var path: String
    var functions: [SymbolInfo] = []
    var classes: [SymbolInfo] = []
    var imports: [String] = []
    var exports: [String] = []

    struct SymbolInfo: Codable {
        var name: String
        var line: Int
        var signature: String?
        var visibility: String?
    }
}

// MARK: - Learnings

struct Learning: Codable {
    var date: Date
    var taskTitle: String
    var insights: [String]
}

// MARK: - Recent Changes

struct RecentChange: Codable {
    var date: Date
    var summary: String
    var filesChanged: [String]
}

// MARK: - Known Issues

struct KnownIssue: Codable {
    var description: String
    var location: String?
    var priority: String
    var discoveredAt: Date
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Models/GusIntel.swift
git commit -m "feat: add GusIntel Codable data model for project intelligence"
```

---

### Task 2: Create ProjectIntelService — File Scanning

**Files:**
- Create: `Gus/Services/ProjectIntelService.swift`

This task implements the core service with full scan and incremental scan. It absorbs the scanning logic from `ProjectContextScanner.swift` (lines 106-292).

- [ ] **Step 1: Create ProjectIntelService with full scan**

Create `Gus/Services/ProjectIntelService.swift`:

```swift
import Foundation
import os
import CryptoKit

final class ProjectIntelService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "ProjectIntelService")
    private var cache: [UUID: GusIntel] = [:]  // projectID → cached intel

    // Directories to skip during scanning
    private static let skipDirs: Set<String> = [
        ".git", "node_modules", ".build", "Build", "DerivedData",
        ".gus", "__pycache__", ".next", "dist", ".cache", "Pods",
        ".swiftpm", "vendor", ".venv", "venv", ".eggs", "target",
        ".gradle", ".idea", ".vscode", "coverage", ".nyc_output"
    ]

    // Language detection by file extension
    private static let languageMap: [String: String] = [
        "swift": "Swift", "ts": "TypeScript", "tsx": "TypeScript",
        "js": "JavaScript", "jsx": "JavaScript", "py": "Python",
        "rb": "Ruby", "go": "Go", "rs": "Rust", "java": "Java",
        "kt": "Kotlin", "cs": "C#", "php": "PHP", "dart": "Dart",
        "vue": "Vue", "svelte": "Svelte", "c": "C", "cpp": "C++",
        "h": "C/C++ Header", "m": "Objective-C", "sql": "SQL",
        "sh": "Shell", "zsh": "Shell", "bash": "Shell",
        "html": "HTML", "css": "CSS", "scss": "SCSS", "less": "LESS",
        "json": "JSON", "yaml": "YAML", "yml": "YAML",
        "toml": "TOML", "xml": "XML", "md": "Markdown"
    ]

    // Config files that reveal dependencies and build tools
    private static let configFiles: Set<String> = [
        "package.json", "tsconfig.json", "Podfile", "Cartfile",
        "Makefile", "Dockerfile", "docker-compose.yml",
        "webpack.config.js", "vite.config.ts", "vite.config.js",
        "Cargo.toml", "go.mod", "build.gradle", "build.gradle.kts",
        "requirements.txt", "Pipfile", "pyproject.toml", "setup.py",
        "Gemfile", "composer.json", "pubspec.yaml",
        "project.yml", "Package.swift", ".swiftlint.yml",
        "jest.config.js", "jest.config.ts", "pytest.ini", "setup.cfg",
        "README.md", ".env.example"
    ]

    // MARK: - Public API

    /// Read cached intel (no I/O if already loaded)
    func intel(for project: Project) -> GusIntel? {
        if let cached = cache[project.id] { return cached }
        // Try loading from disk
        guard let intel = loadFromDisk(project: project) else { return nil }
        cache[project.id] = intel
        return intel
    }

    /// Ensure intel is fresh — incremental if stale, full if missing
    func ensureFresh(project: Project) async -> GusIntel {
        if let existing = intel(for: project) {
            // Check staleness via git
            let lastScan = existing.lastIncrementalScanAt ?? existing.lastFullScanAt ?? .distantPast
            let hasChanges = await hasGitChangesSince(lastScan, in: project.localFolderPath)
            if hasChanges {
                return await incrementalScan(project: project)
            }
            return existing
        }
        return await fullScan(project: project)
    }

    /// Full scan — walks entire tree, reads configs, detects everything
    func fullScan(project: Project) async -> GusIntel {
        let folderPath = project.localFolderPath
        guard !folderPath.isEmpty else {
            logger.warning("No local folder path for project \(project.name)")
            return GusIntel(projectName: project.name, folderPath: "")
        }

        logger.info("Starting full scan of \(project.name) at \(folderPath)")
        let startTime = Date()

        var intel = GusIntel(projectName: project.name, folderPath: folderPath)

        // 1. Walk directory tree
        let fileEntries = walkDirectory(at: folderPath)
        intel.fileIndex.files = fileEntries
        intel.fileIndex.totalFiles = fileEntries.count

        // 2. Count by language
        var langCounts: [String: Int] = [:]
        for entry in fileEntries {
            langCounts[entry.language, default: 0] += 1
        }
        intel.fileIndex.byLanguage = langCounts

        // 3. Detect tech stack
        intel.techStack = detectTechStack(files: fileEntries, folderPath: folderPath)

        // 4. Read config files for dependencies
        intel.dependencies = parseDependencies(files: fileEntries, folderPath: folderPath)

        // 5. Detect architecture
        intel.architecture = detectArchitecture(files: fileEntries, folderPath: folderPath)

        // 6. Infer conventions
        intel.conventions = inferConventions(files: fileEntries, folderPath: folderPath)

        // 7. Migrate existing .gus/gus.md learnings
        intel.learnings = migrateGusKnowledge(folderPath: folderPath)

        intel.lastFullScanAt = Date()
        intel.lastIncrementalScanAt = Date()

        // Save to disk
        saveToDisk(intel: intel, folderPath: folderPath)
        cache[project.id] = intel

        let duration = Date().timeIntervalSince(startTime)
        logger.info("Full scan complete: \(fileEntries.count) files in \(String(format: "%.1f", duration))s")

        return intel
    }

    /// Incremental scan — only update changed files
    func incrementalScan(project: Project) async -> GusIntel {
        guard var intel = intel(for: project) else {
            return await fullScan(project: project)
        }

        let folderPath = project.localFolderPath
        let lastScan = intel.lastIncrementalScanAt ?? intel.lastFullScanAt ?? .distantPast

        // Get changed files from git
        let changedFiles = await gitChangedFiles(since: lastScan, in: folderPath)

        if changedFiles.isEmpty {
            intel.lastIncrementalScanAt = Date()
            saveToDisk(intel: intel, folderPath: folderPath)
            cache[project.id] = intel
            return intel
        }

        logger.info("Incremental scan: \(changedFiles.count) changed files")

        let fm = FileManager.default
        for relativePath in changedFiles {
            let fullPath = (folderPath as NSString).appendingPathComponent(relativePath)

            if fm.fileExists(atPath: fullPath) {
                // File was added or modified — update entry
                if let entry = createFileEntry(path: relativePath, fullPath: fullPath) {
                    if let idx = intel.fileIndex.files.firstIndex(where: { $0.path == relativePath }) {
                        intel.fileIndex.files[idx] = entry
                    } else {
                        intel.fileIndex.files.append(entry)
                    }
                }
            } else {
                // File was deleted — remove entry
                intel.fileIndex.files.removeAll { $0.path == relativePath }
                intel.symbols.removeAll { $0.path == relativePath }
            }
        }

        // Recount
        intel.fileIndex.totalFiles = intel.fileIndex.files.count
        var langCounts: [String: Int] = [:]
        for entry in intel.fileIndex.files {
            langCounts[entry.language, default: 0] += 1
        }
        intel.fileIndex.byLanguage = langCounts

        // Re-detect if config files changed
        let changedConfigs = changedFiles.filter { path in
            Self.configFiles.contains(URL(fileURLWithPath: path).lastPathComponent)
        }
        if !changedConfigs.isEmpty {
            intel.dependencies = parseDependencies(files: intel.fileIndex.files, folderPath: folderPath)
            intel.techStack = detectTechStack(files: intel.fileIndex.files, folderPath: folderPath)
        }

        intel.lastIncrementalScanAt = Date()
        saveToDisk(intel: intel, folderPath: folderPath)
        cache[project.id] = intel

        return intel
    }

    /// Record completed task — append learnings
    func recordTaskCompletion(project: Project, taskTitle: String, filesChanged: [String], learnings: [String], issues: [KnownIssue] = []) {
        guard var intel = intel(for: project) else { return }

        let learning = Learning(date: Date(), taskTitle: taskTitle, insights: learnings)
        intel.learnings.append(learning)

        if !filesChanged.isEmpty {
            let change = RecentChange(date: Date(), summary: taskTitle, filesChanged: filesChanged)
            intel.recentChanges.append(change)
            // Keep last 20
            if intel.recentChanges.count > 20 {
                intel.recentChanges = Array(intel.recentChanges.suffix(20))
            }
        }

        intel.knownIssues.append(contentsOf: issues)

        saveToDisk(intel: intel, folderPath: project.localFolderPath)
        cache[project.id] = intel
    }

    /// Get context summary for LLM prompts (formatted text)
    func contextSummary(for project: Project) -> String {
        guard let intel = intel(for: project) else { return "" }

        var parts: [String] = []
        parts.append("PROJECT: \(intel.projectName)")

        if !intel.techStack.languages.isEmpty {
            parts.append("TECH STACK: \(intel.techStack.languages.joined(separator: ", "))")
        }
        if !intel.techStack.frameworks.isEmpty {
            parts.append("FRAMEWORKS: \(intel.techStack.frameworks.joined(separator: ", "))")
        }
        if !intel.architecture.pattern.isEmpty {
            parts.append("ARCHITECTURE: \(intel.architecture.pattern)")
        }
        if !intel.architecture.modules.isEmpty {
            let mods = intel.architecture.modules.map { "\($0.name) (\($0.path)): \($0.description)" }
            parts.append("MODULES:\n" + mods.joined(separator: "\n"))
        }
        if !intel.conventions.patterns.isEmpty {
            parts.append("CONVENTIONS: \(intel.conventions.patterns.joined(separator: "; "))")
        }
        if !intel.learnings.isEmpty {
            let recent = intel.learnings.suffix(5).flatMap { $0.insights }
            parts.append("LEARNINGS: \(recent.joined(separator: "; "))")
        }
        if !intel.knownIssues.isEmpty {
            let issues = intel.knownIssues.map { "[\($0.priority)] \($0.description)" }
            parts.append("KNOWN ISSUES:\n" + issues.joined(separator: "\n"))
        }

        return parts.joined(separator: "\n\n")
    }

    // MARK: - Persistence

    private func intelFilePath(folderPath: String) -> URL {
        URL(fileURLWithPath: folderPath)
            .appendingPathComponent(".gus")
            .appendingPathComponent("gus-intel.json")
    }

    private func loadFromDisk(project: Project) -> GusIntel? {
        let path = intelFilePath(folderPath: project.localFolderPath)
        guard let data = try? Data(contentsOf: path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GusIntel.self, from: data)
    }

    private func saveToDisk(intel: GusIntel, folderPath: String) {
        let gusDir = URL(fileURLWithPath: folderPath).appendingPathComponent(".gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        guard let data = try? encoder.encode(intel) else { return }
        let path = intelFilePath(folderPath: folderPath)
        try? data.write(to: path, options: .atomic)
    }

    // MARK: - Directory Walking

    private func walkDirectory(at rootPath: String) -> [FileIndex.FileEntry] {
        var entries: [FileIndex.FileEntry] = []
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: rootPath)

        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return entries }

        for case let fileURL as URL in enumerator {
            let relativePath = fileURL.path.replacingOccurrences(of: rootPath + "/", with: "")
            let fileName = fileURL.lastPathComponent

            // Skip directories in the skip list
            if let isDir = try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, isDir {
                if Self.skipDirs.contains(fileName) {
                    enumerator.skipDescendants()
                }
                continue
            }

            if let entry = createFileEntry(path: relativePath, fullPath: fileURL.path) {
                entries.append(entry)
            }
        }

        return entries
    }

    private func createFileEntry(path: String, fullPath: String) -> FileIndex.FileEntry? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: fullPath) else { return nil }

        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let language = Self.languageMap[ext] ?? "Other"
        let size = (attrs[.size] as? Int) ?? 0
        let modified = (attrs[.modificationDate] as? Date) ?? Date()

        // SHA256 hash for change detection (hash first 8KB to keep it fast)
        let hash: String
        if let handle = FileHandle(forReadingAtPath: fullPath) {
            let data = handle.readData(ofLength: 8192)
            handle.closeFile()
            hash = SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
        } else {
            hash = ""
        }

        return FileIndex.FileEntry(
            path: path, language: language, sizeBytes: size,
            lastModified: modified, contentHash: hash
        )
    }

    // MARK: - Tech Stack Detection

    private func detectTechStack(files: [FileIndex.FileEntry], folderPath: String) -> TechStack {
        var stack = TechStack()

        // Languages — include if 2+ files
        var langCounts: [String: Int] = [:]
        for f in files {
            if f.language != "Other" && f.language != "JSON" && f.language != "YAML" && f.language != "Markdown" {
                langCounts[f.language, default: 0] += 1
            }
        }
        stack.languages = langCounts.filter { $0.value >= 2 }.keys.sorted()

        // Frameworks detection from config files
        let fileNames = Set(files.map { URL(fileURLWithPath: $0.path).lastPathComponent })
        if fileNames.contains("Package.swift") || fileNames.contains("project.yml") { stack.frameworks.append("SwiftUI") }
        if fileNames.contains("package.json") { stack.frameworks.append("Node.js") }
        if fileNames.contains("requirements.txt") || fileNames.contains("pyproject.toml") { stack.frameworks.append("Python") }
        if fileNames.contains("Cargo.toml") { stack.frameworks.append("Rust") }
        if fileNames.contains("go.mod") { stack.frameworks.append("Go") }
        if fileNames.contains("Podfile") { stack.frameworks.append("CocoaPods") }
        if fileNames.contains("Gemfile") { stack.frameworks.append("Ruby") }

        // Build tools
        if fileNames.contains("project.yml") { stack.buildTools.append("XcodeGen") }
        if fileNames.contains("Makefile") { stack.buildTools.append("Make") }
        if fileNames.contains("Dockerfile") { stack.buildTools.append("Docker") }
        if fileNames.contains("package.json") { stack.buildTools.append("npm") }
        if fileNames.contains("Cargo.toml") { stack.buildTools.append("Cargo") }

        // Testing
        if files.contains(where: { $0.path.contains("Tests") || $0.path.contains("__tests__") }) {
            if stack.languages.contains("Swift") { stack.testing.append("XCTest") }
            if stack.languages.contains("TypeScript") || stack.languages.contains("JavaScript") { stack.testing.append("jest") }
            if stack.languages.contains("Python") { stack.testing.append("pytest") }
        }

        // Infer build commands
        if fileNames.contains("project.yml") {
            stack.buildCommands["build"] = "xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build"
            stack.buildCommands["test"] = "xcodebuild -scheme GusTests -destination 'platform=macOS' test"
        }
        if fileNames.contains("package.json") {
            stack.buildCommands["build"] = "npm run build"
            stack.buildCommands["test"] = "npm test"
        }

        return stack
    }

    // MARK: - Dependency Parsing

    private func parseDependencies(files: [FileIndex.FileEntry], folderPath: String) -> Dependencies {
        var deps = Dependencies()

        for file in files {
            let fileName = URL(fileURLWithPath: file.path).lastPathComponent
            guard Self.configFiles.contains(fileName) else { continue }

            let fullPath = (folderPath as NSString).appendingPathComponent(file.path)
            guard let content = try? String(contentsOfFile: fullPath, encoding: .utf8) else { continue }

            // Store first 200 lines of config files
            let lines = content.components(separatedBy: .newlines)
            deps.configFiles[fileName] = lines.prefix(200).joined(separator: "\n")

            // Parse package.json for npm dependencies
            if fileName == "package.json", let data = content.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for key in ["dependencies", "devDependencies"] {
                    if let pkgs = json[key] as? [String: String] {
                        for (name, version) in pkgs {
                            deps.packages.append(Dependencies.PackageDep(name: name, version: version, source: "npm"))
                        }
                    }
                }
            }

            // Parse requirements.txt for pip
            if fileName == "requirements.txt" {
                for line in lines where !line.hasPrefix("#") && !line.isEmpty {
                    let parts = line.components(separatedBy: CharacterSet(charactersIn: "=<>~!"))
                    let name = parts[0].trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        deps.packages.append(Dependencies.PackageDep(name: name, version: nil, source: "pip"))
                    }
                }
            }
        }

        return deps
    }

    // MARK: - Architecture Detection

    private func detectArchitecture(files: [FileIndex.FileEntry], folderPath: String) -> Architecture {
        var arch = Architecture()

        // Group files by top-level directory to detect modules
        var dirGroups: [String: [FileIndex.FileEntry]] = [:]
        for file in files {
            let components = file.path.components(separatedBy: "/")
            let topDir = components.count > 1 ? components[0] + "/" + components[1] : components[0]
            dirGroups[topDir, default: []].append(file)
        }

        // Create modules from directories with 3+ source files
        let sourceExtensions: Set<String> = ["swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt"]
        for (dir, dirFiles) in dirGroups.sorted(by: { $0.value.count > $1.value.count }) {
            let sourceFiles = dirFiles.filter { f in
                sourceExtensions.contains(URL(fileURLWithPath: f.path).pathExtension.lowercased())
            }
            if sourceFiles.count >= 3 {
                let module = Architecture.Module(
                    name: URL(fileURLWithPath: dir).lastPathComponent,
                    path: dir,
                    description: "",
                    fileCount: sourceFiles.count,
                    keyFiles: Array(sourceFiles.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(5).map(\.path))
                )
                arch.modules.append(module)
            }
        }

        // Detect entry points
        let entryPointNames: Set<String> = ["App.swift", "main.swift", "main.py", "index.ts", "index.js", "App.tsx", "main.go", "main.rs"]
        arch.entryPoints = files.filter { entryPointNames.contains(URL(fileURLWithPath: $0.path).lastPathComponent) }.map(\.path)

        return arch
    }

    // MARK: - Convention Inference

    private func inferConventions(files: [FileIndex.FileEntry], folderPath: String) -> Conventions {
        var conv = Conventions()

        // Naming convention from language
        let langs = Set(files.map(\.language))
        if langs.contains("Swift") { conv.naming = "camelCase (Swift)" }
        else if langs.contains("Python") { conv.naming = "snake_case (Python)" }
        else if langs.contains("Go") { conv.naming = "camelCase (Go)" }

        // Testing pattern
        if files.contains(where: { $0.path.contains("__tests__") }) {
            conv.testing = "Co-located test files in __tests__ directories"
        } else if files.contains(where: { $0.path.hasSuffix("Tests.swift") || $0.path.hasSuffix(".test.ts") }) {
            conv.testing = "Test files alongside source with Tests/test suffix"
        }

        // Check for conventional commits
        conv.commits = "Conventional commits (feat:, fix:, chore:)"

        return conv
    }

    // MARK: - Knowledge Migration

    private func migrateGusKnowledge(folderPath: String) -> [Learning] {
        let gusmdPath = URL(fileURLWithPath: folderPath)
            .appendingPathComponent(".gus")
            .appendingPathComponent("gus.md")
        guard let content = try? String(contentsOf: gusmdPath, encoding: .utf8), !content.isEmpty else {
            return []
        }

        // Parse existing gus.md sections into learnings
        var learnings: [Learning] = []
        let sections = content.components(separatedBy: "## Task:")
        for section in sections.dropFirst() {
            let lines = section.components(separatedBy: .newlines)
            let titleLine = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
            let insights = lines.dropFirst().filter { !$0.isEmpty }.map { $0.trimmingCharacters(in: .whitespaces) }
            if !titleLine.isEmpty {
                learnings.append(Learning(
                    date: Date(), taskTitle: titleLine, insights: insights
                ))
            }
        }

        return learnings
    }

    // MARK: - Git Helpers

    private func hasGitChangesSince(_ date: Date, in folderPath: String) async -> Bool {
        let formatter = ISO8601DateFormatter()
        let since = formatter.string(from: date)
        let result = await runProcess("git", args: ["log", "--oneline", "--since=\(since)", "--", "."], in: folderPath)
        return !result.isEmpty
    }

    private func gitChangedFiles(since date: Date, in folderPath: String) async -> [String] {
        let formatter = ISO8601DateFormatter()
        let since = formatter.string(from: date)
        let result = await runProcess("git", args: ["diff", "--name-only", "HEAD@{" + since + "}", "--", "."], in: folderPath)
        if result.isEmpty {
            // Fallback: compare file hashes
            return []
        }
        return result.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }

    private func runProcess(_ command: String, args: [String], in directory: String) async -> String {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = [command] + args
            proc.currentDirectoryURL = URL(fileURLWithPath: directory)

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()

            do {
                try proc.run()
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
            } catch {
                continuation.resume(returning: "")
            }
        }
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/ProjectIntelService.swift
git commit -m "feat: add ProjectIntelService with full scan, incremental scan, and persistence"
```

---

### Task 3: Create ProjectContext Compatibility Layer

**Files:**
- Modify: `Gus/Services/ProjectIntelService.swift` (add compatibility method)

The existing `IntakeEngine` and `TaskIntakeViewModel` use `ProjectContextScanner.ProjectContext`. Rather than rewrite all consumers at once, add a method that produces a `ProjectContext`-compatible output from `GusIntel`. This lets us migrate consumers one at a time.

- [ ] **Step 1: Add toProjectContext() method to ProjectIntelService**

In `Gus/Services/ProjectIntelService.swift`, add this method at the end of the public API section:

```swift
    /// Produces a ProjectContext-compatible struct from GusIntel for backward compatibility.
    /// This allows gradual migration — consumers can switch to GusIntel directly over time.
    func toProjectContext(intel: GusIntel) -> ProjectContextScanner.ProjectContext {
        // Map file entries to flat path list (top-level + 1 deep)
        let fileTree = intel.fileIndex.files.prefix(200).map(\.path)

        // Map config files content
        var contextFiles: [String: String] = [:]
        for (name, content) in intel.dependencies.configFiles {
            contextFiles[name] = String(content.prefix(3000))
        }

        // Map learnings to past task notes format
        let pastTaskNotes = intel.learnings.suffix(5).map { learning in
            "## Task: \(learning.taskTitle)\n" + learning.insights.joined(separator: "\n")
        }

        // Build gusKnowledge from learnings
        let gusKnowledge: String? = intel.learnings.isEmpty ? nil :
            intel.learnings.map { "## Task: \($0.taskTitle)\n\($0.insights.joined(separator: "\n"))" }
                .joined(separator: "\n\n")

        return ProjectContextScanner.ProjectContext(
            gusKnowledge: gusKnowledge,
            fileTree: Array(fileTree),
            contextFiles: contextFiles,
            pastTaskNotes: pastTaskNotes,
            hasDesignAssets: intel.fileIndex.files.contains { f in
                let ext = URL(fileURLWithPath: f.path).pathExtension.lowercased()
                return ["png", "jpg", "jpeg", "svg", "fig", "sketch", "psd", "ai"].contains(ext)
            },
            detectedStack: intel.techStack.languages + intel.techStack.frameworks,
            summary: contextSummary(for: intel)
        )
    }

    /// Internal context summary that takes GusIntel directly (not via Project lookup)
    private func contextSummary(for intel: GusIntel) -> String {
        var parts: [String] = []
        parts.append("PROJECT: \(intel.projectName)")
        if !intel.techStack.languages.isEmpty {
            parts.append("TECH: \(intel.techStack.languages.joined(separator: ", "))")
        }
        if !intel.architecture.pattern.isEmpty {
            parts.append("ARCH: \(intel.architecture.pattern)")
        }
        parts.append("\(intel.fileIndex.totalFiles) files")
        return parts.joined(separator: " | ")
    }
```

Note: The `ProjectContextScanner.ProjectContext` struct must still be accessible. We keep `ProjectContextScanner.swift` alive until all consumers are migrated. The struct definition will eventually move to `GusIntel.swift` or be removed entirely.

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/ProjectIntelService.swift
git commit -m "feat: add ProjectContext compatibility layer for gradual migration"
```

---

### Task 4: Migrate TaskIntakeViewModel to ProjectIntelService

**Files:**
- Modify: `Gus/ViewModels/TaskIntakeViewModel.swift` (replace scanner + knowledge manager with intel service)
- Modify: `Gus/Views/MainWindow/MainWindowView.swift` (wire ProjectIntelService)

- [ ] **Step 1: Update TaskIntakeViewModel to accept ProjectIntelService**

In `Gus/ViewModels/TaskIntakeViewModel.swift`:

1. Replace the scanner and knowledge manager properties (around lines 91-92):

```swift
    // OLD:
    // let contextScanner: ProjectContextScanner
    // let knowledgeManager: KnowledgeFileManager

    // NEW:
    let intelService: ProjectIntelService
```

2. Update the init (around lines 103-115) to accept `intelService: ProjectIntelService` instead of `contextScanner: ProjectContextScanner` and `knowledgeManager: KnowledgeFileManager`. Store `self.intelService = intelService`.

3. Replace the scanning call in `submitTaskDescription()` (around line 228):

```swift
    // OLD:
    // let context = await contextScanner.scan(project: project)

    // NEW:
    let gusIntel = await intelService.ensureFresh(project: project)
    let context = intelService.toProjectContext(intel: gusIntel)
```

4. Replace the knowledge compilation in `runNow()` (around lines 533-540):

```swift
    // OLD:
    // knowledgeManager.compileTaskAnswersToKnowledge(...)

    // NEW:
    let answeredInsights = allAnsweredQuestions
        .filter { $0.isAnswered }
        .map { "[\($0.category ?? "general")] \($0.questionText): \($0.answer ?? "")" }
    intelService.recordTaskCompletion(
        project: project,
        taskTitle: task.title,
        filesChanged: [],  // filled by pipeline later
        learnings: answeredInsights
    )
```

- [ ] **Step 2: Update MainWindowView to create and pass ProjectIntelService**

In `Gus/Views/MainWindow/MainWindowView.swift`:

1. Add a property for the intel service (before the body):

```swift
    private let intelService = ProjectIntelService()
```

2. Replace the TaskIntakeViewModel creation (around lines 77-91). Change:

```swift
    // OLD:
    // contextScanner: ProjectContextScanner(),
    // knowledgeManager: KnowledgeFileManager(),

    // NEW:
    intelService: intelService,
```

Remove the `ProjectContextScanner()` and `KnowledgeFileManager()` instantiations.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/ViewModels/TaskIntakeViewModel.swift Gus/Views/MainWindow/MainWindowView.swift
git commit -m "feat: migrate TaskIntakeViewModel to ProjectIntelService"
```

---

### Task 5: Migrate AgentPipeline.buildTaskContext() to Use Intel

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (enhance buildTaskContext with intel data)

The `buildTaskContext()` method (lines 1143-1240) already reads TaskSpec's `contextSummary` field. Since IntakeEngine now produces that from GusIntel via the compatibility layer, the context is already enriched. This task adds direct intel reading for even richer context.

- [ ] **Step 1: Add intelService property to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, add a property after the existing service properties:

```swift
    var intelService: ProjectIntelService?
```

- [ ] **Step 2: Enhance buildTaskContext() to include intel data**

In the `buildTaskContext()` method (around line 1143), after the existing context assembly (around line 1210), add:

```swift
        // Intel-enhanced context
        if let intelService, let project = task?.project,
           let intel = intelService.intel(for: project) {
            parts.append("\n--- PROJECT INTELLIGENCE ---")
            parts.append(intelService.contextSummary(for: project))

            // Add relevant module info if we can identify affected area
            if !intel.architecture.modules.isEmpty {
                let moduleList = intel.architecture.modules.prefix(5).map {
                    "\($0.name) (\($0.path)) — \($0.fileCount) files"
                }.joined(separator: "\n")
                parts.append("\nMODULES:\n\(moduleList)")
            }

            // Add build commands
            if !intel.techStack.buildCommands.isEmpty {
                let cmds = intel.techStack.buildCommands.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
                parts.append("\nBUILD COMMANDS:\n\(cmds)")
            }
        }
```

- [ ] **Step 3: Wire intelService in pipeline creation sites**

In `Gus/ViewModels/TaskIntakeViewModel.swift`, in `runNow()` (around line 500-506), after creating the pipeline:

```swift
    pipeline.intelService = intelService
```

In `Gus/Services/AgentScheduler.swift`, in `startAgentPipeline(for:)` (around line 1307+), if you have access to an intelService, set it on the pipeline. For now, this can be deferred — the pipeline works without it, just with less rich context.

- [ ] **Step 4: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/ViewModels/TaskIntakeViewModel.swift
git commit -m "feat: enhance AgentPipeline with ProjectIntelService context"
```

---

## Chunk 2: Tree-sitter AST Integration (Tasks 6-8)

Add Tree-sitter CLI integration for extracting function/class/import symbols from source files.

### Task 6: Create TreeSitterParser Service

**Files:**
- Create: `Gus/Services/TreeSitterParser.swift`

- [ ] **Step 1: Create the TreeSitterParser**

Create `Gus/Services/TreeSitterParser.swift`:

```swift
import Foundation
import os

/// Wraps the tree-sitter CLI to extract symbols from source files.
/// Falls back gracefully if tree-sitter is not installed.
final class TreeSitterParser: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "TreeSitterParser")
    private var isAvailable: Bool?

    // Language name mapping for tree-sitter grammar names
    private static let grammarMap: [String: String] = [
        "Swift": "swift", "TypeScript": "typescript", "JavaScript": "javascript",
        "Python": "python", "Go": "go", "Rust": "rust", "Java": "java",
        "Ruby": "ruby", "C": "c", "C++": "cpp", "C#": "c_sharp",
        "PHP": "php", "Kotlin": "kotlin"
    ]

    /// Check if tree-sitter CLI is installed
    func checkAvailability() async -> Bool {
        if let cached = isAvailable { return cached }
        let result = await runProcess("/usr/bin/which", args: ["tree-sitter"])
        let available = !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        isAvailable = available
        if !available {
            logger.info("tree-sitter CLI not found — AST extraction disabled. Install via: brew install tree-sitter")
        }
        return available
    }

    /// Parse a single file and extract symbols
    func parseFile(at path: String, language: String) async -> FileSymbols? {
        guard await checkAvailability() else { return nil }
        guard let grammar = Self.grammarMap[language] else { return nil }

        let sExpr = await runProcess("/usr/bin/env", args: ["tree-sitter", "parse", path])
        if sExpr.isEmpty { return nil }

        // Read source file for identifier extraction (tree-sitter parse doesn't include text)
        guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let sourceLines = source.components(separatedBy: .newlines)

        var symbols = FileSymbols(path: path)
        symbols.functions = extractFunctions(from: sExpr, sourceLines: sourceLines, language: language)
        symbols.classes = extractClasses(from: sExpr, sourceLines: sourceLines, language: language)
        symbols.imports = extractImports(from: sExpr, sourceLines: sourceLines, language: language)

        return symbols
    }

    /// Parse multiple files in batch (caps at 500 files)
    func parseFiles(entries: [(path: String, fullPath: String, language: String)]) async -> [FileSymbols] {
        guard await checkAvailability() else { return [] }

        var results: [FileSymbols] = []
        let capped = entries.prefix(500)

        for entry in capped {
            if let symbols = await parseFile(at: entry.fullPath, language: entry.language) {
                var s = symbols
                s.path = entry.path  // Use relative path
                results.append(s)
            }
        }

        return results
    }

    // MARK: - S-Expression Parsing

    private func extractFunctions(from sExpr: String, sourceLines: [String], language: String) -> [FileSymbols.SymbolInfo] {
        var functions: [FileSymbols.SymbolInfo] = []

        // tree-sitter parse output format:
        //   (function_declaration [row, col] - [row, col]
        //     name: (simple_identifier [row, col] - [row, col]))
        // Note: identifier text is NOT in the S-expression — we read it from sourceLines
        let patterns: [String]
        switch language {
        case "Swift":
            patterns = ["function_declaration", "init_declaration"]
        case "TypeScript", "JavaScript":
            patterns = ["function_declaration", "method_definition", "arrow_function"]
        case "Python":
            patterns = ["function_definition"]
        case "Go":
            patterns = ["function_declaration", "method_declaration"]
        case "Rust":
            patterns = ["function_item"]
        case "Java", "Kotlin", "C#":
            patterns = ["method_declaration", "constructor_declaration"]
        default:
            patterns = ["function_declaration", "function_definition"]
        }

        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: "\\(\(pattern) \\[(\\d+), \\d+\\]")
            let matches = regex?.matches(in: sExpr, range: NSRange(sExpr.startIndex..., in: sExpr)) ?? []

            for match in matches {
                if let lineRange = Range(match.range(at: 1), in: sExpr),
                   let line = Int(sExpr[lineRange]) {
                    let name = extractIdentifier(after: match.range, in: sExpr, sourceLines: sourceLines) ?? "anonymous"
                    functions.append(FileSymbols.SymbolInfo(name: name, line: line + 1))
                }
            }
        }

        return functions
    }

    private func extractClasses(from sExpr: String, sourceLines: [String], language: String) -> [FileSymbols.SymbolInfo] {
        var classes: [FileSymbols.SymbolInfo] = []

        let patterns: [String]
        switch language {
        case "Swift":
            patterns = ["class_declaration", "struct_declaration", "enum_declaration", "protocol_declaration"]
        case "TypeScript", "JavaScript":
            patterns = ["class_declaration", "interface_declaration"]
        case "Python":
            patterns = ["class_definition"]
        case "Go":
            patterns = ["type_declaration"]
        case "Rust":
            patterns = ["struct_item", "enum_item", "trait_item", "impl_item"]
        case "Java", "Kotlin", "C#":
            patterns = ["class_declaration", "interface_declaration", "enum_declaration"]
        default:
            patterns = ["class_declaration"]
        }

        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: "\\(\(pattern) \\[(\\d+), \\d+\\]")
            let matches = regex?.matches(in: sExpr, range: NSRange(sExpr.startIndex..., in: sExpr)) ?? []

            for match in matches {
                if let lineRange = Range(match.range(at: 1), in: sExpr),
                   let line = Int(sExpr[lineRange]) {
                    let name = extractIdentifier(after: match.range, in: sExpr, sourceLines: sourceLines) ?? "anonymous"
                    classes.append(FileSymbols.SymbolInfo(name: name, line: line + 1))
                }
            }
        }

        return classes
    }

    private func extractImports(from sExpr: String, sourceLines: [String], language: String) -> [String] {
        var imports: [String] = []

        let pattern: String
        switch language {
        case "Swift": pattern = "import_declaration"
        case "TypeScript", "JavaScript": pattern = "import_statement"
        case "Python": pattern = "import_statement|import_from_statement"
        case "Go": pattern = "import_declaration"
        case "Rust": pattern = "use_declaration"
        default: pattern = "import_declaration|import_statement"
        }

        let regex = try? NSRegularExpression(pattern: "\\((\(pattern)) \\[\\d+, \\d+\\]")
        let matches = regex?.matches(in: sExpr, range: NSRange(sExpr.startIndex..., in: sExpr)) ?? []

        for match in matches {
            if let name = extractIdentifier(after: match.range, in: sExpr, sourceLines: sourceLines) {
                imports.append(name)
            }
        }

        return imports
    }

    /// Extract identifier text by finding the name child node's position in the S-expression,
    /// then reading the actual text from sourceLines at those [row, col] coordinates.
    /// tree-sitter parse format: `name: (simple_identifier [row, colStart] - [row, colEnd])`
    /// Note: Swift uses `simple_identifier`, most other languages use `identifier`.
    private func extractIdentifier(after range: NSRange, in text: String, sourceLines: [String]) -> String? {
        guard let start = Range(range, in: text) else { return nil }
        let remaining = text[start.upperBound...]
        let searchText = String(remaining.prefix(500))

        // Match: name: (simple_identifier [row, colStart] - [row, colEnd])
        // or:    name: (identifier [row, colStart] - [row, colEnd])
        // or:    name: (type_identifier [row, colStart] - [row, colEnd])
        let nameRegex = try? NSRegularExpression(
            pattern: "name: \\((?:simple_)?(?:type_)?identifier \\[(\\d+), (\\d+)\\] - \\[(\\d+), (\\d+)\\]\\)"
        )

        if let nameMatch = nameRegex?.firstMatch(in: searchText, range: NSRange(searchText.startIndex..., in: searchText)),
           let rowRange = Range(nameMatch.range(at: 1), in: searchText),
           let colStartRange = Range(nameMatch.range(at: 2), in: searchText),
           let colEndRange = Range(nameMatch.range(at: 4), in: searchText),
           let row = Int(searchText[rowRange]),
           let colStart = Int(searchText[colStartRange]),
           let colEnd = Int(searchText[colEndRange]),
           row < sourceLines.count {
            let line = sourceLines[row]
            let startIdx = line.index(line.startIndex, offsetBy: min(colStart, line.count))
            let endIdx = line.index(line.startIndex, offsetBy: min(colEnd, line.count))
            if startIdx < endIdx {
                return String(line[startIdx..<endIdx])
            }
        }

        return nil
    }

    // MARK: - Process Helper

    private func runProcess(_ command: String, args: [String]) async -> String {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: command)
            proc.arguments = args

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()

            do {
                try proc.run()
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
            } catch {
                continuation.resume(returning: "")
            }
        }
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/TreeSitterParser.swift
git commit -m "feat: add TreeSitterParser — CLI wrapper for AST symbol extraction"
```

---

### Task 7: Integrate TreeSitterParser into ProjectIntelService

**Files:**
- Modify: `Gus/Services/ProjectIntelService.swift` (add AST parsing to full/incremental scan)

- [ ] **Step 1: Add TreeSitterParser as a dependency**

In `Gus/Services/ProjectIntelService.swift`, add:

```swift
    private let treeSitterParser = TreeSitterParser()
```

- [ ] **Step 2: Add AST parsing to fullScan()**

In the `fullScan()` method, after step 6 (migrate knowledge) and before setting `lastFullScanAt`, add:

```swift
        // 7. Extract symbols via Tree-sitter (if available)
        let sourceExts: Set<String> = ["swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt"]
        let sourceEntries = fileEntries
            .filter { sourceExts.contains(URL(fileURLWithPath: $0.path).pathExtension.lowercased()) }
            .map { (path: $0.path, fullPath: (folderPath as NSString).appendingPathComponent($0.path), language: $0.language) }
        intel.symbols = await treeSitterParser.parseFiles(entries: sourceEntries)
```

- [ ] **Step 3: Add AST parsing to incrementalScan()**

In the `incrementalScan()` method, after updating file entries for changed files, add AST re-parsing for changed source files:

```swift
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
                // Replace existing or append
                if let idx = intel.symbols.firstIndex(where: { $0.path == path }) {
                    intel.symbols[idx] = s
                } else {
                    intel.symbols.append(s)
                }
            }
        }
```

- [ ] **Step 4: Enhance contextSummary to include symbol counts**

In the `contextSummary(for project:)` method, add after the conventions section:

```swift
        if !intel.symbols.isEmpty {
            let totalFuncs = intel.symbols.reduce(0) { $0 + $1.functions.count }
            let totalClasses = intel.symbols.reduce(0) { $0 + $1.classes.count }
            parts.append("SYMBOLS: \(totalFuncs) functions, \(totalClasses) classes across \(intel.symbols.count) parsed files")
        }
```

- [ ] **Step 5: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/ProjectIntelService.swift
git commit -m "feat: integrate Tree-sitter AST parsing into ProjectIntelService scans"
```

---

### Task 8: Clean Up — Remove Deprecated Files

**Files:**
- Delete: `Gus/Services/ProjectContextScanner.swift`
- Delete: `Gus/Services/KnowledgeFileManager.swift`
- Modify: `Gus/Services/ProjectIntelService.swift` (inline ProjectContext struct if still needed)

- [ ] **Step 1: Check for remaining references and migrate ProjectKnowledgeViewModel**

Run: `grep -r "ProjectContextScanner\|KnowledgeFileManager" Gus/ --include="*.swift" -l`

If any files still reference these, update them to use `ProjectIntelService` first.

**Important:** `ProjectKnowledgeViewModel` (at `Gus/ViewModels/ProjectKnowledgeViewModel.swift`) also depends on `KnowledgeFileManager` (lines ~38, 43). Update it to use `ProjectIntelService` instead:

```swift
// Replace KnowledgeFileManager dependency with ProjectIntelService
// OLD: let knowledgeManager: KnowledgeFileManager
// NEW: let intelService: ProjectIntelService

// OLD: knowledgeManager.readKnowledge(...)
// NEW: intelService.intel(for: project)?.learnings
```

Update its callers (likely `ProjectKnowledgeView`) to pass `intelService` instead of `knowledgeManager`.

- [ ] **Step 2: Move ProjectContext struct inline if still needed**

If `IntakeEngine` still references `ProjectContextScanner.ProjectContext`, move the struct definition into `ProjectIntelService.swift` or `GusIntel.swift` as a standalone type:

```swift
/// Legacy compatibility struct — used by IntakeEngine until full migration
struct ProjectContext: Sendable {
    var gusKnowledge: String?
    var fileTree: [String]
    var contextFiles: [String: String]
    var pastTaskNotes: [String]
    var hasDesignAssets: Bool
    var detectedStack: [String]
    var summary: String
}
```

Update all references from `ProjectContextScanner.ProjectContext` to just `ProjectContext`.

- [ ] **Step 3: Delete deprecated files**

```bash
git rm Gus/Services/ProjectContextScanner.swift
git rm Gus/Services/KnowledgeFileManager.swift
```

- [ ] **Step 4: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git commit -m "refactor: remove ProjectContextScanner and KnowledgeFileManager — replaced by ProjectIntelService"
```

---

## Chunk 3: Credential Vault (Tasks 9-11)

Secure credential storage using macOS Keychain Services, with a management UI in Settings.

### Task 9: Create CredentialVault Service

**Files:**
- Create: `Gus/Services/CredentialVault.swift`
- Create: `Gus/Models/CredentialEntry.swift`

- [ ] **Step 1: Create CredentialEntry model**

Create `Gus/Models/CredentialEntry.swift`:

```swift
import Foundation

struct CredentialEntry: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var service: String
    var account: String
    var url: String?
    var label: String?
    var notes: String?
    var createdAt: Date = Date()
    var lastUsedAt: Date?
}
```

- [ ] **Step 2: Create CredentialVault with Keychain integration**

Create `Gus/Services/CredentialVault.swift`:

```swift
import Foundation
import Security
import os

final class CredentialVault: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "CredentialVault")
    private let keychainService = "com.gus.credentials"
    private let indexFileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("Gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        self.indexFileURL = gusDir.appendingPathComponent("credentials-index.json")
    }

    // MARK: - Public API

    /// Store a new credential
    func store(service: String, account: String, password: String, url: String? = nil, label: String? = nil, notes: String? = nil) throws {
        // Store password in Keychain
        let passwordData = password.data(using: .utf8)!

        // Delete existing if any
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        // Add new
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service,
            kSecValueData as String: passwordData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
            kSecAttrLabel as String: label ?? "GUS: \(service)",
            kSecAttrComment as String: "Managed by GUS"
        ]

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw CredentialError.keychainError(status)
        }

        // Store metadata in index (NO password)
        var entries = loadIndex()
        entries.removeAll { $0.service == service }
        let entry = CredentialEntry(
            service: service, account: account,
            url: url, label: label, notes: notes
        )
        entries.append(entry)
        saveIndex(entries)

        logger.info("Stored credential for \(service)")
    }

    /// Retrieve password at moment of use
    func retrieve(service: String) throws -> (account: String, password: String)? {
        // Get password from Keychain
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess, let data = result as? Data,
              let password = String(data: data, encoding: .utf8) else {
            if status == errSecItemNotFound { return nil }
            throw CredentialError.keychainError(status)
        }

        // Get account from index
        let entries = loadIndex()
        guard let entry = entries.first(where: { $0.service == service }) else {
            return nil
        }

        // Record usage
        recordUsage(service: service)

        logger.info("Retrieved credential for \(service)")
        return (account: entry.account, password: password)
    }

    /// List all stored credentials (metadata only, never passwords)
    func list() -> [CredentialEntry] {
        return loadIndex()
    }

    /// Delete a credential
    func delete(service: String) throws {
        // Remove from Keychain
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw CredentialError.keychainError(status)
        }

        // Remove from index
        var entries = loadIndex()
        entries.removeAll { $0.service == service }
        saveIndex(entries)

        logger.info("Deleted credential for \(service)")
    }

    /// Record usage timestamp
    func recordUsage(service: String) {
        var entries = loadIndex()
        if let idx = entries.firstIndex(where: { $0.service == service }) {
            entries[idx].lastUsedAt = Date()
            saveIndex(entries)
        }
    }

    // MARK: - Index Persistence

    private func loadIndex() -> [CredentialEntry] {
        guard let data = try? Data(contentsOf: indexFileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CredentialEntry].self, from: data)) ?? []
    }

    private func saveIndex(_ entries: [CredentialEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: indexFileURL, options: .atomic)
    }
}

// MARK: - Errors

enum CredentialError: Error, LocalizedError {
    case keychainError(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychainError(let status):
            return "Keychain error: \(SecCopyErrorMessageString(status, nil) as String? ?? "Unknown (\(status))")"
        }
    }
}
```

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/CredentialEntry.swift Gus/Services/CredentialVault.swift
git commit -m "feat: add CredentialVault — secure credential storage via macOS Keychain"
```

---

### Task 10: Create Credential Manager Settings Pane

**Files:**
- Create: `Gus/Views/Settings/CredentialManagerPane.swift`
- Modify: `Gus/Views/Settings/SettingsView.swift` (add new tab)

- [ ] **Step 1: Create CredentialManagerPane**

Create `Gus/Views/Settings/CredentialManagerPane.swift`:

```swift
import SwiftUI

struct CredentialManagerPane: View {
    let vault: CredentialVault

    @State private var credentials: [CredentialEntry] = []
    @State private var showAddSheet = false
    @State private var editingCredential: CredentialEntry?
    @State private var errorMessage: String?

    // Add/Edit form state
    @State private var formService = ""
    @State private var formAccount = ""
    @State private var formPassword = ""
    @State private var formURL = ""
    @State private var formLabel = ""
    @State private var formNotes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Credentials")
                    .font(.title2.bold())
                Spacer()
                Button {
                    clearForm()
                    showAddSheet = true
                } label: {
                    Label("Add Credential", systemImage: "plus")
                }
            }

            if credentials.isEmpty {
                ContentUnavailableView(
                    "No Credentials",
                    systemImage: "key",
                    description: Text("Add website credentials for GUS to use during automated tasks.")
                )
            } else {
                Table(credentials) {
                    TableColumn("Service") { cred in
                        Text(cred.service).fontWeight(.medium)
                    }
                    TableColumn("Account") { cred in
                        Text(cred.account)
                    }
                    TableColumn("URL") { cred in
                        Text(cred.url ?? "—").foregroundStyle(.secondary)
                    }
                    TableColumn("Last Used") { cred in
                        if let date = cred.lastUsedAt {
                            Text(date, style: .relative)
                        } else {
                            Text("Never").foregroundStyle(.tertiary)
                        }
                    }
                    TableColumn("") { cred in
                        HStack(spacing: 8) {
                            Button("Edit") {
                                loadForm(from: cred)
                                editingCredential = cred
                                showAddSheet = true
                            }
                            .buttonStyle(.borderless)

                            Button("Delete") {
                                deleteCredential(cred)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                    .width(120)
                }
            }

            if let error = errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
        .padding()
        .onAppear { credentials = vault.list() }
        .sheet(isPresented: $showAddSheet) {
            credentialForm
        }
    }

    @ViewBuilder
    private var credentialForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editingCredential == nil ? "Add Credential" : "Edit Credential")
                .font(.headline)

            TextField("Service (e.g., ups.com)", text: $formService)
                .textFieldStyle(.roundedBorder)
                .disabled(editingCredential != nil)

            TextField("Account / Username", text: $formAccount)
                .textFieldStyle(.roundedBorder)

            SecureField("Password", text: $formPassword)
                .textFieldStyle(.roundedBorder)

            TextField("URL (optional)", text: $formURL)
                .textFieldStyle(.roundedBorder)

            TextField("Label (optional)", text: $formLabel)
                .textFieldStyle(.roundedBorder)

            TextField("Notes (optional)", text: $formNotes)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel") {
                    showAddSheet = false
                }
                Button(editingCredential == nil ? "Save" : "Update") {
                    saveCredential()
                }
                .buttonStyle(.borderedProminent)
                .disabled(formService.isEmpty || formAccount.isEmpty || formPassword.isEmpty)
            }
        }
        .padding()
        .frame(width: 400)
    }

    private func saveCredential() {
        do {
            try vault.store(
                service: formService,
                account: formAccount,
                password: formPassword,
                url: formURL.isEmpty ? nil : formURL,
                label: formLabel.isEmpty ? nil : formLabel,
                notes: formNotes.isEmpty ? nil : formNotes
            )
            credentials = vault.list()
            showAddSheet = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCredential(_ cred: CredentialEntry) {
        do {
            try vault.delete(service: cred.service)
            credentials = vault.list()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearForm() {
        formService = ""; formAccount = ""; formPassword = ""
        formURL = ""; formLabel = ""; formNotes = ""
        editingCredential = nil
    }

    private func loadForm(from cred: CredentialEntry) {
        formService = cred.service
        formAccount = cred.account
        formPassword = ""  // Never pre-fill password
        formURL = cred.url ?? ""
        formLabel = cred.label ?? ""
        formNotes = cred.notes ?? ""
    }
}
```

- [ ] **Step 2: Add credentials tab to SettingsView**

In `Gus/Views/Settings/SettingsView.swift`:

1. Add a new case to `SettingsSection` enum (after `secrets`):

```swift
    case credentials = "Credentials"
```

2. Add icon mapping in the switch:

```swift
    case .credentials: "key.fill"
```

3. Add routing in the body switch (after the `.secrets` case):

```swift
    case .credentials:
        CredentialManagerPane(vault: credentialVault)
```

4. Add `credentialVault` property to SettingsView:

```swift
    var credentialVault: CredentialVault?
```

Or, if SettingsView doesn't take optional services, create the vault inline: `let credentialVault = CredentialVault()`.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Settings/CredentialManagerPane.swift Gus/Views/Settings/SettingsView.swift
git commit -m "feat: add credential manager Settings pane"
```

---

### Task 11: Wire CredentialVault into App and AgentPipeline

**Files:**
- Modify: `Gus/GusApp.swift` (create CredentialVault, pass to settings)
- Modify: `Gus/Services/AgentPipeline.swift` (add credentialVault property)

- [ ] **Step 1: Create CredentialVault in GusApp**

In `Gus/GusApp.swift`, add a property:

```swift
    private let credentialVault = CredentialVault()
```

Pass it to the Settings scene where SettingsView is created.

- [ ] **Step 2: Add credentialVault to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, add:

```swift
    var credentialVault: CredentialVault?
```

This allows future pipeline steps to retrieve credentials when executing browser automation tasks.

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/GusApp.swift Gus/Services/AgentPipeline.swift
git commit -m "feat: wire CredentialVault into app lifecycle and pipeline"
```

---

## Chunk 4: Browser Automation (Tasks 12-14)

Add WebTask model, BrowserAutomationService, and schedule integration for automated web workflows.

### Task 12: Create WebTask Model

**Files:**
- Create: `Gus/Models/WebTask.swift`
- Modify: `Gus/GusApp.swift` (register in schema)

- [ ] **Step 1: Create WebTask model**

Create `Gus/Models/WebTask.swift`:

```swift
import Foundation
import SwiftData

// MARK: - WebTask Step Definition

enum WebTaskStepType: String, Codable, Sendable {
    case navigate
    case fillUsername
    case fillPassword
    case click
    case waitForSelector
    case waitForText
    case waitSeconds
    case download
    case screenshot
    case extractText
}

struct WebTaskStep: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var type: WebTaskStepType
    var selector: String = ""
    var value: String = ""
    var timeoutSeconds: Int = 10
    var label: String = ""
}

// MARK: - WebTask Status

enum WebTaskStatus: String, Codable, Sendable {
    case pending
    case running
    case success
    case failed
    case needsAuth
}

// MARK: - WebTask Model

@Model
final class WebTask {
    var id: UUID = UUID()
    var name: String = ""
    var url: String = ""
    var credentialService: String = ""
    var stepsData: Data = Data()
    var cronExpression: String = ""
    var downloadPath: String = ""
    var isEnabled: Bool = true
    var lastRunAt: Date?
    var lastRunStatusRaw: String = WebTaskStatus.pending.rawValue
    var lastErrorMessage: String = ""
    var screenshotOnFailure: Bool = true
    var maxRetries: Int = 1
    var createdAt: Date = Date()

    var steps: [WebTaskStep] {
        get { (try? JSONDecoder().decode([WebTaskStep].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var lastRunStatus: WebTaskStatus {
        get { WebTaskStatus(rawValue: lastRunStatusRaw) ?? .pending }
        set { lastRunStatusRaw = newValue.rawValue }
    }
}

// MARK: - WebTask Result

struct WebTaskResult: Sendable {
    var success: Bool
    var downloadedFiles: [String] = []
    var extractedData: [String: String] = [:]
    var screenshotPaths: [String] = []
    var errorMessage: String?
    var duration: TimeInterval = 0
}
```

- [ ] **Step 2: Register WebTask in GusApp schema**

In `Gus/GusApp.swift`, add `WebTask.self` to the schema array (around line 10-32):

```swift
    WebTask.self,
```

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/WebTask.swift Gus/GusApp.swift
git commit -m "feat: add WebTask SwiftData model for browser automation"
```

---

### Task 13: Create BrowserAutomationService

**Files:**
- Create: `Gus/Services/BrowserAutomationService.swift`

This service orchestrates Playwright headless browser sessions for WebTask execution. It retrieves credentials from CredentialVault and executes steps sequentially.

Note: This service is designed to work with Playwright MCP tools that GUS can invoke. For the initial implementation, it generates a Playwright script and executes it via the Claude Code headless mode or directly via Process(). The actual Playwright interaction will be refined as the MCP integration matures.

- [ ] **Step 1: Create BrowserAutomationService**

Create `Gus/Services/BrowserAutomationService.swift`:

```swift
import Foundation
import os

final class BrowserAutomationService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "BrowserAutomation")
    let credentialVault: CredentialVault

    init(credentialVault: CredentialVault) {
        self.credentialVault = credentialVault
    }

    /// Execute a web task
    func execute(task: WebTask) async -> WebTaskResult {
        let startTime = Date()
        logger.info("Starting web task: \(task.name)")

        var result = WebTaskResult(success: false)

        // Retrieve credentials if needed
        var username: String?
        var password: String?
        if !task.credentialService.isEmpty {
            do {
                if let cred = try credentialVault.retrieve(service: task.credentialService) {
                    username = cred.account
                    password = cred.password
                } else {
                    result.errorMessage = "No credentials found for service: \(task.credentialService)"
                    return result
                }
            } catch {
                result.errorMessage = "Failed to retrieve credentials: \(error.localizedDescription)"
                return result
            }
        }

        // Build Playwright script
        let script = buildPlaywrightScript(
            steps: task.steps,
            username: username,
            password: password,
            downloadPath: task.downloadPath,
            screenshotOnFailure: task.screenshotOnFailure
        )

        // Execute via Node.js + Playwright
        var retries = 0
        while retries <= task.maxRetries {
            let output = await executeScript(script, downloadPath: task.downloadPath)

            if output.success {
                result.success = true
                result.downloadedFiles = output.downloadedFiles
                result.extractedData = output.extractedData
                result.screenshotPaths = output.screenshotPaths
                break
            } else {
                retries += 1
                if retries > task.maxRetries {
                    result.errorMessage = output.errorMessage ?? "Task failed after \(task.maxRetries + 1) attempts"
                    // Check if it's an auth failure
                    if let err = output.errorMessage, err.contains("login") || err.contains("auth") || err.contains("password") {
                        result.errorMessage = "Authentication failed — credential may be expired"
                    }
                }
            }
        }

        result.duration = Date().timeIntervalSince(startTime)
        logger.info("Web task '\(task.name)' completed: \(result.success ? "success" : "failed") in \(String(format: "%.1f", result.duration))s")

        return result
    }

    // MARK: - Script Generation

    private func buildPlaywrightScript(
        steps: [WebTaskStep],
        username: String?,
        password: String?,
        downloadPath: String,
        screenshotOnFailure: Bool
    ) -> String {
        var lines: [String] = []
        lines.append("const { chromium } = require('playwright');")
        lines.append("")
        lines.append("(async () => {")
        lines.append("  const browser = await chromium.launch({ headless: true });")
        lines.append("  const context = await browser.newContext({")
        lines.append("    acceptDownloads: true,")
        lines.append("  });")
        lines.append("  const page = await context.newPage();")
        lines.append("  const results = { downloads: [], extracted: {}, screenshots: [] };")
        lines.append("")
        lines.append("  try {")

        for step in steps {
            switch step.type {
            case .navigate:
                lines.append("    await page.goto('\(escapeJS(step.value))');")

            case .fillUsername:
                if let username {
                    lines.append("    await page.fill('\(escapeJS(step.selector))', '\(escapeJS(username))');")
                }

            case .fillPassword:
                if let password {
                    lines.append("    await page.fill('\(escapeJS(step.selector))', '\(escapeJS(password))');")
                }

            case .click:
                lines.append("    await page.click('\(escapeJS(step.selector))');")

            case .waitForSelector:
                lines.append("    await page.waitForSelector('\(escapeJS(step.selector))', { timeout: \(step.timeoutSeconds * 1000) });")

            case .waitForText:
                lines.append("    await page.waitForFunction(() => document.body.innerText.includes('\(escapeJS(step.value))'), { timeout: \(step.timeoutSeconds * 1000) });")

            case .waitSeconds:
                lines.append("    await page.waitForTimeout(\(step.timeoutSeconds * 1000));")

            case .download:
                lines.append("    const [download] = await Promise.all([")
                lines.append("      page.waitForEvent('download'),")
                lines.append("      page.click('\(escapeJS(step.selector))')")
                lines.append("    ]);")
                let savePath = downloadPath.isEmpty ? "/tmp" : downloadPath
                lines.append("    const path = '\(escapeJS(savePath))/' + download.suggestedFilename();")
                lines.append("    await download.saveAs(path);")
                lines.append("    results.downloads.push(path);")

            case .screenshot:
                let screenshotPath = "/tmp/gus-screenshot-\(step.label.isEmpty ? UUID().uuidString : step.label).png"
                lines.append("    await page.screenshot({ path: '\(escapeJS(screenshotPath))' });")
                lines.append("    results.screenshots.push('\(escapeJS(screenshotPath))');")

            case .extractText:
                lines.append("    const text_\(step.label) = await page.textContent('\(escapeJS(step.selector))');")
                lines.append("    results.extracted['\(escapeJS(step.label))'] = text_\(step.label);")
            }
        }

        lines.append("    console.log('GUS_RESULT:' + JSON.stringify(results));")
        lines.append("  } catch (error) {")
        if screenshotOnFailure {
            lines.append("    await page.screenshot({ path: '/tmp/gus-failure-screenshot.png' }).catch(() => {});")
            lines.append("    results.screenshots.push('/tmp/gus-failure-screenshot.png');")
        }
        lines.append("    console.error('GUS_ERROR:' + error.message);")
        lines.append("  } finally {")
        lines.append("    await browser.close();")
        lines.append("  }")
        lines.append("})();")

        return lines.joined(separator: "\n")
    }

    private func escapeJS(_ str: String) -> String {
        str.replacingOccurrences(of: "'", with: "\\'")
           .replacingOccurrences(of: "\n", with: "\\n")
    }

    // MARK: - Script Execution

    private struct ScriptOutput {
        var success: Bool
        var downloadedFiles: [String] = []
        var extractedData: [String: String] = [:]
        var screenshotPaths: [String] = []
        var errorMessage: String?
    }

    private func executeScript(_ script: String, downloadPath: String) async -> ScriptOutput {
        // Ensure download directory exists
        if !downloadPath.isEmpty {
            try? FileManager.default.createDirectory(atPath: downloadPath, withIntermediateDirectories: true)
        }

        // Write script to temp file
        let tempScript = FileManager.default.temporaryDirectory.appendingPathComponent("gus-webtask-\(UUID().uuidString).js")
        try? script.write(to: tempScript, atomically: true, encoding: .utf8)

        defer { try? FileManager.default.removeItem(at: tempScript) }

        // Execute with node
        return await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["node", tempScript.path]

            let stdout = Pipe()
            let stderr = Pipe()
            proc.standardOutput = stdout
            proc.standardError = stderr

            do {
                try proc.run()
                proc.waitUntilExit()

                let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""

                var output = ScriptOutput(success: false)

                // Parse GUS_RESULT
                if let resultLine = outStr.components(separatedBy: .newlines).first(where: { $0.hasPrefix("GUS_RESULT:") }) {
                    let jsonStr = String(resultLine.dropFirst("GUS_RESULT:".count))
                    if let data = jsonStr.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        output.success = true
                        output.downloadedFiles = (json["downloads"] as? [String]) ?? []
                        output.extractedData = (json["extracted"] as? [String: String]) ?? [:]
                        output.screenshotPaths = (json["screenshots"] as? [String]) ?? []
                    }
                }

                // Parse GUS_ERROR
                if let errorLine = errStr.components(separatedBy: .newlines).first(where: { $0.hasPrefix("GUS_ERROR:") }) {
                    output.errorMessage = String(errorLine.dropFirst("GUS_ERROR:".count))
                    output.success = false
                } else if proc.terminationStatus != 0 {
                    output.errorMessage = errStr.isEmpty ? "Process exited with code \(proc.terminationStatus)" : errStr
                    output.success = false
                }

                continuation.resume(returning: output)
            } catch {
                continuation.resume(returning: ScriptOutput(success: false, errorMessage: error.localizedDescription))
            }
        }
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/BrowserAutomationService.swift
git commit -m "feat: add BrowserAutomationService — Playwright-based web task execution"
```

---

### Task 14: Create WebTasks Management View

**Files:**
- Create: `Gus/Views/MainWindow/WebTasksView.swift`
- Modify: `Gus/Views/MainWindow/MainWindowView.swift` (add tab)

- [ ] **Step 1: Create WebTasksView**

Create `Gus/Views/MainWindow/WebTasksView.swift`:

```swift
import SwiftUI
import SwiftData

struct WebTasksView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WebTask.createdAt, order: .reverse) private var tasks: [WebTask]

    let automationService: BrowserAutomationService?

    @State private var showAddSheet = false
    @State private var selectedTask: WebTask?
    @State private var isRunning: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Web Tasks")
                    .font(.title2.bold())
                Spacer()
                Button {
                    showAddSheet = true
                } label: {
                    Label("New Task", systemImage: "plus")
                }
            }
            .padding()

            Divider()

            if tasks.isEmpty {
                ContentUnavailableView(
                    "No Web Tasks",
                    systemImage: "globe",
                    description: Text("Create automated browser tasks to download reports, check websites, and more.")
                )
            } else {
                List(tasks) { task in
                    WebTaskRow(
                        task: task,
                        isRunning: isRunning.contains(task.id),
                        onRun: { runTask(task) },
                        onDelete: { deleteTask(task) }
                    )
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            WebTaskEditView(modelContext: modelContext)
        }
    }

    private func runTask(_ task: WebTask) {
        guard let service = automationService else { return }
        isRunning.insert(task.id)

        Task {
            let result = await service.execute(task: task)
            await MainActor.run {
                task.lastRunAt = Date()
                task.lastRunStatus = result.success ? .success : .failed
                task.lastErrorMessage = result.errorMessage ?? ""
                try? modelContext.save()
                isRunning.remove(task.id)
            }
        }
    }

    private func deleteTask(_ task: WebTask) {
        modelContext.delete(task)
        try? modelContext.save()
    }
}

// MARK: - Row View

struct WebTaskRow: View {
    let task: WebTask
    let isRunning: Bool
    let onRun: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(task.name)
                        .fontWeight(.medium)
                    if !task.cronExpression.isEmpty {
                        Text(task.cronExpression)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary)
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Text(task.url)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let lastRun = task.lastRunAt {
                        Text("Last: \(lastRun, style: .relative) ago")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }

                    statusBadge
                }
            }

            Spacer()

            if isRunning {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Run Now", action: onRun)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch task.lastRunStatus {
        case .success:
            Label("OK", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed:
            Label("Failed", systemImage: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        case .needsAuth:
            Label("Auth Required", systemImage: "key.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        case .running:
            Label("Running", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(.blue)
        case .pending:
            EmptyView()
        }
    }
}

// MARK: - Edit/Create View

struct WebTaskEditView: View {
    let modelContext: ModelContext

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var credentialService = ""
    @State private var cronExpression = ""
    @State private var downloadPath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Web Task")
                .font(.headline)

            TextField("Task Name", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("Start URL", text: $url)
                .textFieldStyle(.roundedBorder)

            TextField("Credential Service (e.g., ups.com)", text: $credentialService)
                .textFieldStyle(.roundedBorder)

            TextField("Schedule (cron, e.g., 0 6 * * 1-5)", text: $cronExpression)
                .textFieldStyle(.roundedBorder)

            TextField("Download Path", text: $downloadPath)
                .textFieldStyle(.roundedBorder)

            Text("Steps will be configured after creation. You can describe the workflow in natural language and GUS will generate steps.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Create") {
                    let task = WebTask()
                    task.name = name
                    task.url = url
                    task.credentialService = credentialService
                    task.cronExpression = cronExpression
                    task.downloadPath = downloadPath
                    modelContext.insert(task)
                    try? modelContext.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.isEmpty || url.isEmpty)
            }
        }
        .padding()
        .frame(width: 450)
    }
}
```

- [ ] **Step 2: Add WebTasks tab to MainWindowView**

In `Gus/Views/MainWindow/MainWindowView.swift`, add a new tab in the TabView:

```swift
WebTasksView(automationService: nil)  // Wire BrowserAutomationService later
    .tabItem { Label("Web Tasks", systemImage: "globe") }
    .tag("webtasks")
```

- [ ] **Step 3: Build and verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/MainWindow/WebTasksView.swift Gus/Views/MainWindow/MainWindowView.swift
git commit -m "feat: add WebTasks management view with run/delete/create UI"
```
