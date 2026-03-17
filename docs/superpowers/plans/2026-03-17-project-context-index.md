# Project Context Index Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a structured retrieval service over existing GusIntel data that exposes `getRepresentativeCode()`, `getArchitectureDescription()`, `search()`, and `getRecentPatterns()` — the APIs the calibration system needs to auto-generate project-specific test prompts.

**Architecture:** New `ProjectContextIndex` service wraps `ProjectIntelService` as a consumer (not producer) of GusIntel. Uses BM25 text search over the symbol table. Accepts an optional `rankingEnhancer` closure so future embeddings can re-rank results without changing callers. Zero extra memory overhead beyond a cached inverted index.

**Tech Stack:** Swift 6, SwiftData, XcodeGen, macOS 15+

---

## Files to Create

| File | Purpose |
|------|---------|
| `Gus/Models/ContextIndexTypes.swift` | CodeSnippet, ArchitectureSnapshot, ScoredResult, PatternSummary |
| `Gus/Services/ProjectContextIndex.swift` | Core retrieval service + BM25 helper |
| `GusTests/ProjectContextIndexTests.swift` | Tests for retrieval + BM25 + scoring |

## Files to Modify

| File | Change |
|------|--------|
| `Gus/Services/AgentPipeline.swift` | Add `contextIndex` property, use in `buildTaskContext()` |
| `Gus/Views/MainWindow/MainWindowView.swift` | Create and wire `ProjectContextIndex` |

---

### Task 1: Data Types

**Files:**
- Create: `Gus/Models/ContextIndexTypes.swift`
- Create: `GusTests/ProjectContextIndexTests.swift` (initial test file)

- [ ] **Step 1: Write tests for data types**

Create `GusTests/ProjectContextIndexTests.swift`:

```swift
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
}
```

- [ ] **Step 2: Create ContextIndexTypes.swift**

Create `Gus/Models/ContextIndexTypes.swift`:

```swift
import Foundation

/// A representative code snippet from a project, including its module context.
struct CodeSnippet: Sendable {
    let path: String           // relative path within project
    let language: String
    let content: String        // first ~100 lines
    let moduleName: String?    // architecture module name, nil if unassigned
    let symbolCount: Int       // functions + classes in this file
}

/// Structured snapshot of a project's architecture from GusIntel.
struct ArchitectureSnapshot: Sendable {
    let pattern: String        // "MVVM", "MVC", "feature-based", etc.
    let modules: [ModuleInfo]
    let techStack: [String]    // ["Swift", "SwiftUI", "SwiftData"]
    let conventions: [String]  // ["camelCase naming", "XCTest"]
    let entryPoints: [String]  // ["GusApp.swift"]

    struct ModuleInfo: Sendable {
        let name: String
        let path: String
        let description: String
        let fileCount: Int
    }
}

/// A search result scored by relevance.
struct ScoredResult: Sendable {
    let path: String
    let matchContext: String   // surrounding text that matched
    let score: Double          // 0.0–1.0 normalized
    let language: String
}

/// Summary of a recent project change or learning.
struct PatternSummary: Sendable {
    let description: String
    let filesChanged: [String]
    let date: Date
}
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(ProjectContextIndex|TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/ContextIndexTypes.swift GusTests/ProjectContextIndexTests.swift
git commit -m "feat(5A): add ContextIndexTypes and initial test file"
```

---

### Task 2: ProjectContextIndex Core — Architecture + Patterns

**Files:**
- Create: `Gus/Services/ProjectContextIndex.swift`
- Append to: `GusTests/ProjectContextIndexTests.swift`

This task implements the service shell, `getArchitectureDescription()`, and `getRecentPatterns()` — the two methods that are pure accessors over GusIntel data (no scoring needed).

- [ ] **Step 1: Write failing tests**

Append inside the `ProjectContextIndexTests` struct in `GusTests/ProjectContextIndexTests.swift` (before the closing `}`):

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(error:|ProjectContextIndex)"`
Expected: Compilation errors — `ProjectContextIndex` not found.

- [ ] **Step 3: Implement ProjectContextIndex shell + architecture + patterns**

Create `Gus/Services/ProjectContextIndex.swift`:

```swift
import Foundation

/// Structured retrieval service over GusIntel data.
///
/// Exposes retrieval methods for representative code, architecture snapshots,
/// BM25 search, and recent patterns. Consumes GusIntel (produced by
/// ProjectIntelService) without duplicating data.
final class ProjectContextIndex: @unchecked Sendable {
    /// Closure that provides GusIntel for a project path.
    /// Decouples from ProjectIntelService for testability.
    private let intelProvider: (String) -> GusIntel?

    /// Optional ranking enhancer — embeddings slot in here later.
    /// Takes (query, initial BM25-ranked results) → re-ranked results.
    var rankingEnhancer: ((String, [ScoredResult]) -> [ScoredResult])?

    /// Cached inverted index keyed by project path.
    /// Invalidated when GusIntel's lastIncrementalScanAt changes.
    private var invertedIndexCache: [String: CachedIndex] = [:]

    private struct CachedIndex {
        let index: InvertedIndex
        let scanTimestamp: Date?
    }

    // MARK: - Init

    /// Initialize with a GusIntel provider closure.
    init(intelProvider: @escaping (String) -> GusIntel?) {
        self.intelProvider = intelProvider
    }

    /// Convenience: initialize from a ProjectIntelService.
    convenience init(intelService: ProjectIntelService) {
        self.init(intelProvider: { path in
            // Access cache directly via the service's path-based lookup
            intelService.intelByPath(path)
        })
    }

    // MARK: - getArchitectureDescription

    /// Returns a structured snapshot of the project's architecture.
    /// Pure accessor over existing GusIntel data — no scanning.
    func getArchitectureDescription(projectPath: String) -> ArchitectureSnapshot {
        guard let intel = intelProvider(projectPath) else {
            return ArchitectureSnapshot(pattern: "", modules: [], techStack: [], conventions: [], entryPoints: [])
        }

        let modules = intel.architecture.modules.map { mod in
            ArchitectureSnapshot.ModuleInfo(
                name: mod.name,
                path: mod.path,
                description: mod.description,
                fileCount: mod.fileCount
            )
        }

        var conventions: [String] = []
        if !intel.conventions.naming.isEmpty { conventions.append(intel.conventions.naming) }
        if !intel.conventions.testing.isEmpty { conventions.append(intel.conventions.testing) }
        if !intel.conventions.commits.isEmpty { conventions.append(intel.conventions.commits) }
        conventions.append(contentsOf: intel.conventions.patterns)

        return ArchitectureSnapshot(
            pattern: intel.architecture.pattern,
            modules: modules,
            techStack: intel.techStack.languages + intel.techStack.frameworks,
            conventions: conventions,
            entryPoints: intel.architecture.entryPoints
        )
    }

    // MARK: - getRecentPatterns

    /// Surfaces recent learnings and changes, optionally filtered by date.
    func getRecentPatterns(projectPath: String, since: Date?) -> [PatternSummary] {
        guard let intel = intelProvider(projectPath) else { return [] }

        var patterns: [PatternSummary] = []

        for learning in intel.learnings {
            if let since, learning.date < since { continue }
            patterns.append(PatternSummary(
                description: "\(learning.taskTitle): " + learning.insights.joined(separator: "; "),
                filesChanged: [],
                date: learning.date
            ))
        }

        for change in intel.recentChanges {
            if let since, change.date < since { continue }
            patterns.append(PatternSummary(
                description: change.summary,
                filesChanged: change.filesChanged,
                date: change.date
            ))
        }

        return patterns.sorted { $0.date > $1.date }
    }
}
```

- [ ] **Step 4: Check if ProjectIntelService has intelByPath**

`ProjectIntelService` currently exposes `intel(for project: Project)` which requires a `Project` model. The new service needs a path-based lookup. Check if `intelByPath` exists. If not, add it to `ProjectIntelService.swift`:

In `Gus/Services/ProjectIntelService.swift`, after the `intel(for:)` method (~line 132), add:

```swift
    /// Path-based cache lookup — used by ProjectContextIndex.
    func intelByPath(_ path: String) -> GusIntel? {
        if let cached = cache[path] { return cached }
        if let loaded = loadFromDisk(folderPath: path) {
            cache[path] = loaded
            return loaded
        }
        return nil
    }
```

- [ ] **Step 5: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/ProjectContextIndex.swift Gus/Services/ProjectIntelService.swift GusTests/ProjectContextIndexTests.swift
git commit -m "feat(5A): add ProjectContextIndex with architecture + patterns retrieval"
```

---

### Task 3: BM25 Search + getRepresentativeCode

**Files:**
- Modify: `Gus/Services/ProjectContextIndex.swift`
- Append to: `GusTests/ProjectContextIndexTests.swift`

This task adds the BM25 inverted index, the `search()` method, and `getRepresentativeCode()` with its scoring heuristic.

- [ ] **Step 1: Write failing tests for search**

Append inside the `ProjectContextIndexTests` struct in `GusTests/ProjectContextIndexTests.swift` (before the closing `}`):

```swift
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

    @Test func representativeCodeScoresBySymbolDensity() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: "/tmp/test-project", language: "Swift", maxSnippets: 3)
        // AuthService has 4 symbols (3 funcs + 1 class), should rank first
        #expect(!snippets.isEmpty)
        #expect(snippets[0].path.contains("AuthService"))
        #expect(snippets[0].symbolCount == 4)
    }

    @Test func representativeCodeFiltersbyLanguage() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let tsSnippets = index.getRepresentativeCode(projectPath: "/tmp/test-project", language: "TypeScript", maxSnippets: 10)
        for snippet in tsSnippets {
            #expect(snippet.language == "TypeScript")
        }
    }

    @Test func representativeCodeIncludesModuleName() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: "/tmp/test-project", language: "Swift", maxSnippets: 3)
        // AuthService.swift is a keyFile in the Services module
        if let authSnippet = snippets.first(where: { $0.path.contains("AuthService") }) {
            #expect(authSnippet.moduleName == "Services")
        }
    }

    @Test func representativeCodeRespectsMaxSnippets() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: "/tmp/test-project", language: nil, maxSnippets: 2)
        #expect(snippets.count <= 2)
    }

    @Test func representativeCodeReturnsAllLanguagesWhenNil() {
        let intel = Self.makeTestIntel()
        let index = ProjectContextIndex(intelProvider: { _ in intel })
        let snippets = index.getRepresentativeCode(projectPath: "/tmp/test-project", language: nil, maxSnippets: 10)
        let languages = Set(snippets.map(\.language))
        // Should include both Swift and TypeScript (Markdown excluded — no symbols)
        #expect(languages.count >= 2)
    }

    @Test func representativeCodeReturnsEmptyForUnknownProject() {
        let index = ProjectContextIndex(intelProvider: { _ in nil })
        let snippets = index.getRepresentativeCode(projectPath: "/nonexistent", language: nil, maxSnippets: 5)
        #expect(snippets.isEmpty)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: Compilation errors — `search` and `getRepresentativeCode` not found.

- [ ] **Step 3: Implement BM25 InvertedIndex**

Add to `Gus/Services/ProjectContextIndex.swift`, inside the class, before the closing `}`:

```swift
    // MARK: - BM25 Inverted Index

    /// Lightweight inverted index for BM25-style text search.
    struct InvertedIndex {
        /// term → [(fileIndex, termFrequency)]
        var postings: [String: [(fileIdx: Int, tf: Int)]] = [:]
        /// All document paths in order
        var documents: [DocumentEntry] = []
        /// Average document length (in terms)
        var avgDocLength: Double = 0

        struct DocumentEntry {
            let path: String
            let language: String
            let termCount: Int
            /// Concatenated searchable text (symbols + path)
            let searchableText: String
        }
    }

    /// Build inverted index from GusIntel symbols + file paths.
    private func buildInvertedIndex(from intel: GusIntel) -> InvertedIndex {
        var index = InvertedIndex()
        var totalTerms = 0

        // Build a document per file that has symbols
        let symbolsByPath = Dictionary(grouping: intel.symbols) { $0.path }

        for file in intel.fileIndex.files {
            var terms: [String] = []

            // Add path components as terms
            let pathParts = file.path.components(separatedBy: "/")
            for part in pathParts {
                // Split camelCase/snake_case into words
                terms.append(contentsOf: tokenize(part))
            }

            // Add symbol names
            if let symbols = symbolsByPath[file.path] {
                for sym in symbols {
                    for fn in sym.functions {
                        terms.append(contentsOf: tokenize(fn.name))
                        if let sig = fn.signature { terms.append(contentsOf: tokenize(sig)) }
                    }
                    for cls in sym.classes {
                        terms.append(contentsOf: tokenize(cls.name))
                    }
                    for imp in sym.imports {
                        terms.append(contentsOf: tokenize(imp))
                    }
                }
            }

            // Add language as a term
            terms.append(file.language.lowercased())

            let docIdx = index.documents.count
            index.documents.append(InvertedIndex.DocumentEntry(
                path: file.path,
                language: file.language,
                termCount: terms.count,
                searchableText: terms.joined(separator: " ")
            ))

            // Build postings
            var termCounts: [String: Int] = [:]
            for term in terms { termCounts[term, default: 0] += 1 }

            for (term, count) in termCounts {
                index.postings[term, default: []].append((fileIdx: docIdx, tf: count))
            }

            totalTerms += terms.count
        }

        index.avgDocLength = index.documents.isEmpty ? 0 : Double(totalTerms) / Double(index.documents.count)
        return index
    }

    /// Tokenize a string by splitting on camelCase, snake_case, dots, slashes, hyphens.
    private func tokenize(_ text: String) -> [String] {
        // Split camelCase: insert space before uppercase preceded by lowercase
        var spaced = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            if i > 0 && ch.isUppercase && chars[i-1].isLowercase {
                spaced.append(" ")
            }
            spaced.append(ch)
        }

        return spaced
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.lowercased() }
            .filter { $0.count >= 2 } // skip single-char tokens
    }

    /// Get or build the inverted index for a project, with caching.
    private func getIndex(for projectPath: String, intel: GusIntel) -> InvertedIndex {
        if let cached = invertedIndexCache[projectPath],
           cached.scanTimestamp == intel.lastIncrementalScanAt ?? intel.lastFullScanAt {
            return cached.index
        }

        let index = buildInvertedIndex(from: intel)
        invertedIndexCache[projectPath] = CachedIndex(
            index: index,
            scanTimestamp: intel.lastIncrementalScanAt ?? intel.lastFullScanAt
        )
        return index
    }

    // MARK: - search

    /// BM25 text search over the symbol table + file paths.
    /// If rankingEnhancer is set, results are re-ranked after BM25 scoring.
    func search(query: String, projectPath: String, maxResults: Int) -> [ScoredResult] {
        guard let intel = intelProvider(projectPath) else { return [] }

        let index = getIndex(for: projectPath, intel: intel)
        guard !index.documents.isEmpty else { return [] }

        let queryTerms = tokenize(query)
        guard !queryTerms.isEmpty else { return [] }

        // BM25 parameters
        let k1 = 1.2
        let b = 0.75
        let n = Double(index.documents.count)

        // Score each document
        var scores: [(docIdx: Int, score: Double)] = []

        for (docIdx, doc) in index.documents.enumerated() {
            var docScore = 0.0

            for term in queryTerms {
                guard let postings = index.postings[term] else { continue }
                let df = Double(postings.count) // document frequency
                let idf = log((n - df + 0.5) / (df + 0.5) + 1.0)

                if let posting = postings.first(where: { $0.fileIdx == docIdx }) {
                    let tf = Double(posting.tf)
                    let docLen = Double(doc.termCount)
                    let numerator = tf * (k1 + 1)
                    let denominator = tf + k1 * (1 - b + b * docLen / max(index.avgDocLength, 1))
                    docScore += idf * numerator / denominator
                }
            }

            if docScore > 0 {
                scores.append((docIdx: docIdx, score: docScore))
            }
        }

        guard !scores.isEmpty else { return [] }

        // Normalize scores to 0.0–1.0
        let maxScore = scores.map(\.score).max() ?? 1.0

        var results = scores
            .sorted { $0.score > $1.score }
            .prefix(maxResults)
            .map { entry -> ScoredResult in
                let doc = index.documents[entry.docIdx]
                // Build match context from searchable text (first 200 chars)
                let context = String(doc.searchableText.prefix(200))
                return ScoredResult(
                    path: doc.path,
                    matchContext: context,
                    score: entry.score / maxScore,
                    language: doc.language
                )
            }

        // Apply ranking enhancer if set
        if let enhancer = rankingEnhancer {
            results = Array(enhancer(query, results).prefix(maxResults))
        }

        return results
    }
```

- [ ] **Step 4: Implement getRepresentativeCode**

Add to `Gus/Services/ProjectContextIndex.swift`, inside the class, after the search method:

```swift
    // MARK: - getRepresentativeCode

    /// Selects representative code files by scoring module importance, symbol density, and recency.
    /// Reads first ~100 lines from disk for each selected file.
    func getRepresentativeCode(projectPath: String, language: String?, maxSnippets: Int) -> [CodeSnippet] {
        guard let intel = intelProvider(projectPath) else { return [] }

        let symbolsByPath = Dictionary(grouping: intel.symbols) { $0.path }
        let recentFiles = Set(intel.recentChanges.flatMap(\.filesChanged))

        // Build module lookup: filePath → moduleName (for keyFiles)
        var moduleForFile: [String: String] = [:]
        var moduleKeyFiles: Set<String> = []
        for mod in intel.architecture.modules {
            for keyFile in mod.keyFiles {
                moduleForFile[keyFile] = mod.name
                moduleKeyFiles.insert(keyFile)
            }
            // Also map files by path prefix
            for file in intel.fileIndex.files where file.path.hasPrefix(mod.path) {
                if moduleForFile[file.path] == nil {
                    moduleForFile[file.path] = mod.name
                }
                // Also try just the filename
                let fileName = URL(fileURLWithPath: file.path).lastPathComponent
                if moduleForFile[fileName] == nil {
                    moduleForFile[fileName] = mod.name
                }
            }
        }

        // Filter by language
        var candidates = intel.fileIndex.files
        if let language {
            candidates = candidates.filter { $0.language == language }
        }

        // Exclude non-code files (Markdown, JSON, YAML, etc.)
        let codeLanguages: Set<String> = ["Swift", "TypeScript", "JavaScript", "Python", "Ruby", "Go", "Rust", "Java", "Kotlin", "C", "C++", "C#", "PHP", "Shell"]
        candidates = candidates.filter { codeLanguages.contains($0.language) }

        // Score each file
        struct ScoredFile {
            let file: FileIndex.FileEntry
            let symbolCount: Int
            let moduleName: String?
            let score: Double
        }

        let scored: [ScoredFile] = candidates.map { file in
            let fileName = URL(fileURLWithPath: file.path).lastPathComponent
            let symbols = symbolsByPath[file.path]?.first
            let symbolCount = (symbols?.functions.count ?? 0) + (symbols?.classes.count ?? 0)

            var score = 0.0

            // Symbol density (0–5 points, capped)
            score += min(Double(symbolCount), 5.0)

            // Module importance: keyFile gets 3 points, module member gets 1
            if moduleKeyFiles.contains(fileName) || moduleKeyFiles.contains(file.path) {
                score += 3.0
            } else if moduleForFile[file.path] != nil {
                score += 1.0
            }

            // Recency boost
            if recentFiles.contains(file.path) || recentFiles.contains(fileName) {
                score += 1.5
            }

            // Slight size preference (avoid tiny files, prefer medium)
            if file.sizeBytes > 500 && file.sizeBytes < 10000 {
                score += 0.5
            }

            let moduleName = moduleForFile[file.path] ?? moduleForFile[fileName]

            return ScoredFile(file: file, symbolCount: symbolCount, moduleName: moduleName, score: score)
        }

        let topFiles = scored.sorted { $0.score > $1.score }.prefix(maxSnippets)

        // Read first ~100 lines from disk
        return topFiles.compactMap { entry -> CodeSnippet? in
            let fullPath = (projectPath as NSString).appendingPathComponent(entry.file.path)
            guard let content = try? String(contentsOfFile: fullPath, encoding: .utf8) else {
                // File may not exist (stale index) — return snippet with empty content
                return CodeSnippet(
                    path: entry.file.path,
                    language: entry.file.language,
                    content: "(file not readable)",
                    moduleName: entry.moduleName,
                    symbolCount: entry.symbolCount
                )
            }
            let lines = content.components(separatedBy: "\n").prefix(100)
            return CodeSnippet(
                path: entry.file.path,
                language: entry.file.language,
                content: lines.joined(separator: "\n"),
                moduleName: entry.moduleName,
                symbolCount: entry.symbolCount
            )
        }
    }
```

- [ ] **Step 5: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/ProjectContextIndex.swift GusTests/ProjectContextIndexTests.swift
git commit -m "feat(5A): add BM25 search and getRepresentativeCode to ProjectContextIndex"
```

---

### Task 4: Pipeline Integration

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Modify: `Gus/Views/MainWindow/MainWindowView.swift`

- [ ] **Step 1: Add contextIndex property to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, after the `calibrationEngine` property (line 46), add:

```swift
    /// Project context index — provides targeted code retrieval for step context enrichment.
    var contextIndex: ProjectContextIndex?
```

- [ ] **Step 2: Enhance buildTaskContext with contextIndex**

In `Gus/Services/AgentPipeline.swift`, find the intel-enhanced context section in `buildTaskContext()` (around lines 1847-1864). After the existing intel block (after the closing brace of `if let intelService, let project = task.project`), add a new block that uses contextIndex for more targeted retrieval:

```swift
        // Context index — targeted code retrieval
        if let contextIndex, let project = task.project, !project.localFolderPath.isEmpty {
            let arch = contextIndex.getArchitectureDescription(projectPath: project.localFolderPath)
            if !arch.pattern.isEmpty {
                parts.append("\nARCHITECTURE: \(arch.pattern)")
                if !arch.conventions.isEmpty {
                    parts.append("CONVENTIONS: " + arch.conventions.joined(separator: ", "))
                }
            }

            // Pull recent patterns for temporal context
            let recentPatterns = contextIndex.getRecentPatterns(projectPath: project.localFolderPath, since: Date().addingTimeInterval(-86400 * 7))
            if !recentPatterns.isEmpty {
                let patternLines = recentPatterns.prefix(3).map { "  - \($0.description)" }
                parts.append("\nRECENT ACTIVITY:\n" + patternLines.joined(separator: "\n"))
            }
        }
```

- [ ] **Step 3: Wire ProjectContextIndex in MainWindowView**

In `Gus/Views/MainWindow/MainWindowView.swift`, find where `ProjectIntelService()` is created (line 106). The line currently looks like:

```swift
                        intelService: ProjectIntelService()
```

Before that line (in the same scope where `intelService` is used), create a `ProjectContextIndex` and pass it. The exact wiring depends on how the view model is constructed. Find where the pipeline is created and add:

```swift
pipeline.contextIndex = ProjectContextIndex(intelService: intelService)
```

This is in `TaskIntakeViewModel.swift` around line 580, where the pipeline's `intelService` is set. After `pipeline.intelService = intelService`, add:

```swift
                pipeline.contextIndex = ProjectContextIndex(intelService: intelService)
```

- [ ] **Step 4: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/Views/MainWindow/MainWindowView.swift Gus/ViewModels/TaskIntakeViewModel.swift
git commit -m "feat(5A): wire ProjectContextIndex into pipeline and task intake"
```

---

## Verification

1. **Build:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus build` succeeds
2. **Tests:** All new + existing tests pass (0 failures)
3. **getRepresentativeCode:** Returns files scored by symbol density + module importance + recency, includes module name
4. **getArchitectureDescription:** Returns structured snapshot from GusIntel — pattern, modules, tech stack, conventions, entry points
5. **search:** BM25 text search over symbols + file paths, normalized scores, respects maxResults
6. **rankingEnhancer:** When set, re-ranks BM25 results. When nil, BM25 ordering used as-is.
7. **getRecentPatterns:** Returns learnings + changes, filtered by since date
8. **Pipeline integration:** buildTaskContext() uses contextIndex for architecture and recent patterns
9. **Caching:** Inverted index cached per project, invalidated when scan timestamp changes
