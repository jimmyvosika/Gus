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
    /// Thread-safe: guarded by `lock`.
    private var _rankingEnhancer: ((String, [ScoredResult]) -> [ScoredResult])?
    var rankingEnhancer: ((String, [ScoredResult]) -> [ScoredResult])? {
        get { lock.withLock { _rankingEnhancer } }
        set { lock.withLock { _rankingEnhancer = newValue } }
    }

    /// Protects mutable state (invertedIndexCache, _rankingEnhancer).
    private let lock = NSLock()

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

    // MARK: - BM25 Inverted Index

    /// Cached inverted index keyed by project path.
    private var invertedIndexCache: [String: CachedIndex] = [:]

    private struct CachedIndex {
        let index: InvertedIndex
        let scanTimestamp: Date?
    }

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

        let symbolsByPath = Dictionary(grouping: intel.symbols) { $0.path }

        for file in intel.fileIndex.files {
            var terms: [String] = []

            // Add path components as terms
            let pathParts = file.path.components(separatedBy: "/")
            for part in pathParts {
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
        var spaced = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            if i > 0 && ch.isUppercase && chars[i - 1].isLowercase {
                spaced.append(" ")
            }
            spaced.append(ch)
        }

        return spaced
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.lowercased() }
            .filter { $0.count >= 2 }
    }

    /// Get or build the inverted index for a project, with caching.
    /// Thread-safe: guarded by `lock`.
    private func getIndex(for projectPath: String, intel: GusIntel) -> InvertedIndex {
        lock.lock()
        defer { lock.unlock() }

        if let cached = invertedIndexCache[projectPath],
           cached.scanTimestamp == (intel.lastIncrementalScanAt ?? intel.lastFullScanAt) {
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

        // Scatter scores per document — canonical BM25 pattern
        var scoreMap: [Int: Double] = [:]

        for term in queryTerms {
            guard let postings = index.postings[term] else { continue }
            let df = Double(postings.count)
            let idf = log((n - df + 0.5) / (df + 0.5) + 1.0)

            for posting in postings {
                let doc = index.documents[posting.fileIdx]
                let tf = Double(posting.tf)
                let docLen = Double(doc.termCount)
                let numerator = tf * (k1 + 1)
                let denominator = tf + k1 * (1 - b + b * docLen / max(index.avgDocLength, 1))
                scoreMap[posting.fileIdx, default: 0.0] += idf * numerator / denominator
            }
        }

        let scores = scoreMap.map { (docIdx: $0.key, score: $0.value) }

        guard !scores.isEmpty else { return [] }

        let maxScore = scores.map(\.score).max() ?? 1.0

        var results = scores
            .sorted { $0.score > $1.score }
            .prefix(maxResults)
            .map { entry -> ScoredResult in
                let doc = index.documents[entry.docIdx]
                let context = String(doc.searchableText.prefix(200))
                return ScoredResult(
                    path: doc.path,
                    matchContext: context,
                    score: entry.score / maxScore,
                    language: doc.language
                )
            }

        if let enhancer = rankingEnhancer {
            results = Array(enhancer(query, results).prefix(maxResults))
        }

        return results
    }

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
            for file in intel.fileIndex.files where file.path.hasPrefix(mod.path) {
                if moduleForFile[file.path] == nil {
                    moduleForFile[file.path] = mod.name
                }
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

        // Exclude non-code files
        let codeLanguages: Set<String> = [
            "Swift", "TypeScript", "JavaScript", "Python", "Ruby",
            "Go", "Rust", "Java", "Kotlin", "C", "C++", "C#", "PHP", "Shell",
        ]
        candidates = candidates.filter { codeLanguages.contains($0.language) }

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

        return topFiles.compactMap { entry -> CodeSnippet? in
            let fullPath = (projectPath as NSString).appendingPathComponent(entry.file.path)
            guard let content = try? String(contentsOfFile: fullPath, encoding: .utf8) else {
                return nil // File may have been deleted since last scan — skip it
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
}
