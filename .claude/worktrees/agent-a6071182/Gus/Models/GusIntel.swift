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
    var learnings: [Learning] = []
    var recentChanges: [RecentChange] = []
    var knownIssues: [KnownIssue] = []
    var symbols: [FileSymbols] = []
}

// MARK: - Tech Stack

struct TechStack: Codable {
    var languages: [String] = []
    var frameworks: [String] = []
    var buildTools: [String] = []
    var testing: [String] = []
    var buildCommands: [String: String] = [:]

    init() {}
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

    init() {}
}

// MARK: - File Index

struct FileIndex: Codable {
    var totalFiles: Int = 0
    var byLanguage: [String: Int] = [:]
    var files: [FileEntry] = []

    struct FileEntry: Codable {
        var path: String
        var language: String
        var sizeBytes: Int
        var lastModified: Date
        var contentHash: String
    }

    init() {}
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

    init() {}
}

// MARK: - Conventions

struct Conventions: Codable {
    var naming: String = ""
    var testing: String = ""
    var commits: String = ""
    var patterns: [String] = []

    init() {}
}

// MARK: - Learning

struct Learning: Codable {
    var date: Date
    var taskTitle: String
    var insights: [String]
}

// MARK: - Recent Change

struct RecentChange: Codable {
    var date: Date
    var summary: String
    var filesChanged: [String]
}

// MARK: - Known Issue

struct KnownIssue: Codable {
    var description: String
    var location: String?
    var priority: String
    var discoveredAt: Date
}

// MARK: - File Symbols (for Tree-sitter integration)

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
