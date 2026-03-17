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
