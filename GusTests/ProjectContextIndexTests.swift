import Foundation
import Testing
@testable import Gus

struct ProjectContextIndexTests {
    // MARK: - Data type construction

    @Test func codeSnippetStoresModuleName() {
        let snippet = CodeSnippet(
            path: "Gus/Services/PolicyEngine.swift",
            language: "Swift",
            content: "final class PolicyEngine { ... }",
            moduleName: "Services",
            symbolCount: 12
        )
        #expect(snippet.moduleName == "Services")
        #expect(snippet.symbolCount == 12)
    }

    @Test func architectureSnapshotCapturesPattern() {
        let snapshot = ArchitectureSnapshot(
            pattern: "MVVM",
            modules: [ArchitectureSnapshot.ModuleInfo(name: "Services", path: "Gus/Services", description: "Core services", fileCount: 20)],
            techStack: ["Swift", "SwiftUI"],
            conventions: ["camelCase"],
            entryPoints: ["GusApp.swift"]
        )
        #expect(snapshot.pattern == "MVVM")
        #expect(snapshot.modules.count == 1)
    }

    @Test func scoredResultNormalizesScore() {
        let result = ScoredResult(path: "file.swift", matchContext: "func test()", score: 0.85, language: "Swift")
        #expect(result.score >= 0.0)
        #expect(result.score <= 1.0)
    }

    @Test func patternSummaryHasDate() {
        let summary = PatternSummary(description: "Added auth", filesChanged: ["Auth.swift"], date: Date())
        #expect(!summary.filesChanged.isEmpty)
    }

    // MARK: - Helper: build test GusIntel

    private static func makeTestIntel() -> GusIntel {
        var intel = GusIntel(projectName: "TestProject", folderPath: "/tmp/test-project")
        intel.architecture.pattern = "MVVM"
        intel.architecture.entryPoints = ["App.swift"]
        intel.architecture.modules = [
            Architecture.Module(name: "Services", path: "Src/Services", description: "Core services", fileCount: 10, keyFiles: ["AuthService.swift", "APIClient.swift"]),
            Architecture.Module(name: "Models", path: "Src/Models", description: "Data models", fileCount: 5, keyFiles: ["User.swift"]),
        ]
        intel.techStack.languages = ["Swift", "TypeScript"]
        intel.techStack.frameworks = ["SwiftUI", "Combine"]
        intel.conventions.naming = "camelCase"
        intel.conventions.testing = "XCTest"
        intel.learnings = [
            Learning(date: Date(), taskTitle: "Auth refactor", insights: ["Use async/await for network calls"]),
        ]
        intel.recentChanges = [
            RecentChange(date: Date(), summary: "Added OAuth flow", filesChanged: ["AuthService.swift", "TokenStore.swift"]),
            RecentChange(date: Date().addingTimeInterval(-86400 * 10), summary: "Old change", filesChanged: ["Legacy.swift"]),
        ]
        intel.fileIndex.files = [
            FileIndex.FileEntry(path: "Src/Services/AuthService.swift", language: "Swift", sizeBytes: 3000, lastModified: Date(), contentHash: "abc"),
            FileIndex.FileEntry(path: "Src/Services/APIClient.swift", language: "Swift", sizeBytes: 2000, lastModified: Date(), contentHash: "def"),
            FileIndex.FileEntry(path: "Src/Models/User.swift", language: "Swift", sizeBytes: 500, lastModified: Date(), contentHash: "ghi"),
            FileIndex.FileEntry(path: "web/index.ts", language: "TypeScript", sizeBytes: 1500, lastModified: Date(), contentHash: "jkl"),
            FileIndex.FileEntry(path: "README.md", language: "Markdown", sizeBytes: 200, lastModified: Date(), contentHash: "mno"),
        ]
        intel.fileIndex.totalFiles = 5
        intel.symbols = [
            FileSymbols(path: "Src/Services/AuthService.swift", functions: [
                FileSymbols.SymbolInfo(name: "login", line: 10, signature: "func login(email:password:)", visibility: "public"),
                FileSymbols.SymbolInfo(name: "logout", line: 30, signature: "func logout()", visibility: "public"),
                FileSymbols.SymbolInfo(name: "refreshToken", line: 50, signature: "func refreshToken()", visibility: "private"),
            ], classes: [
                FileSymbols.SymbolInfo(name: "AuthService", line: 1, signature: "class AuthService", visibility: "public"),
            ], imports: ["Foundation", "CryptoKit"]),
            FileSymbols(path: "Src/Services/APIClient.swift", functions: [
                FileSymbols.SymbolInfo(name: "get", line: 5, signature: "func get(url:)", visibility: "public"),
                FileSymbols.SymbolInfo(name: "post", line: 20, signature: "func post(url:body:)", visibility: "public"),
            ], classes: [
                FileSymbols.SymbolInfo(name: "APIClient", line: 1, signature: "class APIClient", visibility: "public"),
            ]),
            FileSymbols(path: "Src/Models/User.swift", functions: [], classes: [
                FileSymbols.SymbolInfo(name: "User", line: 1, signature: "struct User", visibility: "public"),
            ]),
        ]
        return intel
    }

    // MARK: - getArchitectureDescription tests

    @Test func architectureDescriptionExtractsPattern() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snapshot = index.getArchitectureDescription(projectPath: "/tmp/test-project")
        #expect(snapshot.pattern == "MVVM")
        #expect(snapshot.entryPoints == ["App.swift"])
    }

    @Test func architectureDescriptionExtractsModules() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snapshot = index.getArchitectureDescription(projectPath: "/tmp/test-project")
        #expect(snapshot.modules.count == 2)
        #expect(snapshot.modules[0].name == "Services")
        #expect(snapshot.modules[0].fileCount == 10)
    }

    @Test func architectureDescriptionExtractsTechStack() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snapshot = index.getArchitectureDescription(projectPath: "/tmp/test-project")
        #expect(snapshot.techStack.contains("Swift"))
        #expect(snapshot.techStack.contains("SwiftUI"))
    }

    @Test func architectureDescriptionReturnsEmptyForUnknownProject() {
        let index = ProjectContextIndex(intelProvider: { _ in nil })
        let snapshot = index.getArchitectureDescription(projectPath: "/nonexistent")
        #expect(snapshot.pattern.isEmpty)
        #expect(snapshot.modules.isEmpty)
    }

    // MARK: - getRecentPatterns tests

    @Test func recentPatternsReturnsLearningsAndChanges() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let patterns = index.getRecentPatterns(projectPath: "/tmp/test-project", since: nil)
        #expect(patterns.count == 3) // 1 learning + 2 changes
    }

    @Test func recentPatternsFiltersBySinceDate() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let fiveDaysAgo = Date().addingTimeInterval(-86400 * 5)
        let patterns = index.getRecentPatterns(projectPath: "/tmp/test-project", since: fiveDaysAgo)
        // Should exclude the 10-day-old change
        #expect(patterns.count == 2)
    }

    @Test func recentPatternsReturnsEmptyForUnknownProject() {
        let index = ProjectContextIndex(intelProvider: { _ in nil })
        let patterns = index.getRecentPatterns(projectPath: "/nonexistent", since: nil)
        #expect(patterns.isEmpty)
    }

    // MARK: - search tests

    @Test func searchFindsMatchingSymbols() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let results = index.search(query: "login authentication", projectPath: "/tmp/test-project", maxResults: 5)
        #expect(!results.isEmpty)
        // AuthService has "login" function — should rank high
        #expect(results[0].path.contains("AuthService"))
    }

    @Test func searchReturnsEmptyForNoMatch() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let results = index.search(query: "zzzznonexistenttermzzzz", projectPath: "/tmp/test-project", maxResults: 5)
        #expect(results.isEmpty)
    }

    @Test func searchRespectsMaxResults() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let results = index.search(query: "swift service", projectPath: "/tmp/test-project", maxResults: 1)
        #expect(results.count <= 1)
    }

    @Test func searchScoresAreNormalized() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let results = index.search(query: "login", projectPath: "/tmp/test-project", maxResults: 10)
        for result in results {
            #expect(result.score >= 0.0)
            #expect(result.score <= 1.0)
        }
    }

    @Test func searchUsesRankingEnhancerWhenSet() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        // Set enhancer that reverses results
        index.rankingEnhancer = { _, results in
            results.reversed()
        }
        let normalResults = {
            let idx = ProjectContextIndex(intelProvider: { _ in intel })
            return idx.search(query: "login", projectPath: "/tmp/test-project", maxResults: 10)
        }()
        let enhancedResults = index.search(query: "login", projectPath: "/tmp/test-project", maxResults: 10)
        if normalResults.count > 1 {
            #expect(enhancedResults.first?.path == normalResults.last?.path)
        }
    }

    @Test func searchReturnsEmptyForUnknownProject() {
        let index = ProjectContextIndex(intelProvider: { _ in nil })
        let results = index.search(query: "anything", projectPath: "/nonexistent", maxResults: 5)
        #expect(results.isEmpty)
    }

    // MARK: - getRepresentativeCode tests

    /// Creates temp files on disk matching the test intel fixture.
    private static func createTempProjectFiles() -> String {
        let projectPath = NSTemporaryDirectory() + "gus-test-project-\(UUID().uuidString)"
        let fm = FileManager.default
        let files: [(String, String)] = [
            ("Src/Services/AuthService.swift", "class AuthService {\n    func login() {}\n    func logout() {}\n    func refreshToken() {}\n}\n"),
            ("Src/Services/APIClient.swift", "class APIClient {\n    func get(url: String) {}\n    func post(url: String, body: Data) {}\n}\n"),
            ("Src/Models/User.swift", "struct User {\n    let id: UUID\n    let name: String\n}\n"),
            ("web/index.ts", "export function main() {\n    console.log('hello');\n}\n"),
            ("README.md", "# Test Project\n"),
        ]
        for (path, content) in files {
            let fullPath = (projectPath as NSString).appendingPathComponent(path)
            let dir = (fullPath as NSString).deletingLastPathComponent
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? content.write(toFile: fullPath, atomically: true, encoding: .utf8)
        }
        return projectPath
    }

    private static func cleanupTempProject(_ path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }

    @Test func representativeCodeScoresBySymbolDensity() {
        let projectPath = Self.createTempProjectFiles()
        defer { Self.cleanupTempProject(projectPath) }
        var intel = Self.makeTestIntel()
        intel.folderPath = projectPath
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: projectPath, language: "Swift", maxSnippets: 3)
        // AuthService has 4 symbols (3 funcs + 1 class), should rank first
        #expect(!snippets.isEmpty)
        #expect(snippets[0].path.contains("AuthService"))
        #expect(snippets[0].symbolCount == 4)
    }

    @Test func representativeCodeFiltersByLanguage() {
        let projectPath = Self.createTempProjectFiles()
        defer { Self.cleanupTempProject(projectPath) }
        var intel = Self.makeTestIntel()
        intel.folderPath = projectPath
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let tsSnippets = index.getRepresentativeCode(projectPath: projectPath, language: "TypeScript", maxSnippets: 10)
        for snippet in tsSnippets {
            #expect(snippet.language == "TypeScript")
        }
    }

    @Test func representativeCodeIncludesModuleName() {
        let projectPath = Self.createTempProjectFiles()
        defer { Self.cleanupTempProject(projectPath) }
        var intel = Self.makeTestIntel()
        intel.folderPath = projectPath
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: projectPath, language: "Swift", maxSnippets: 3)
        // AuthService.swift is a keyFile in the Services module
        if let authSnippet = snippets.first(where: { $0.path.contains("AuthService") }) {
            #expect(authSnippet.moduleName == "Services")
        }
    }

    @Test func representativeCodeRespectsMaxSnippets() {
        let projectPath = Self.createTempProjectFiles()
        defer { Self.cleanupTempProject(projectPath) }
        var intel = Self.makeTestIntel()
        intel.folderPath = projectPath
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: projectPath, language: nil, maxSnippets: 2)
        #expect(snippets.count <= 2)
    }

    @Test func representativeCodeReturnsAllLanguagesWhenNil() {
        let projectPath = Self.createTempProjectFiles()
        defer { Self.cleanupTempProject(projectPath) }
        var intel = Self.makeTestIntel()
        intel.folderPath = projectPath
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: projectPath, language: nil, maxSnippets: 10)
        let languages = Set(snippets.map(\.language))
        // Should include both Swift and TypeScript (Markdown excluded — no symbols)
        #expect(languages.count >= 2)
    }

    @Test func representativeCodeReturnsEmptyForUnknownProject() {
        let index = ProjectContextIndex(intelProvider: { _ in nil })
        let snippets = index.getRepresentativeCode(projectPath: "/nonexistent", language: nil, maxSnippets: 5)
        #expect(snippets.isEmpty)
    }
}
