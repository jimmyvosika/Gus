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
}
