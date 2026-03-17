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

    // MARK: - Init

    /// Initialize with a GusIntel provider closure.
    init(intelProvider: @escaping (String) -> GusIntel?) {
        self.intelProvider = intelProvider
    }

    /// Convenience: initialize from a ProjectIntelService.
    convenience init(intelService: ProjectIntelService) {
        self.init(intelProvider: { path in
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
