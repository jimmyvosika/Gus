# Project Context Index (5A RAG) Design

## Goal

Structured retrieval service over existing GusIntel data. Exposes `getRepresentativeCode()`, `getArchitectureDescription()`, `search()`, and `getRecentPatterns()` — the APIs the calibration system's ProjectPromptGenerator will call to auto-generate project-specific test prompts. Zero extra memory overhead. No embeddings — BM25 over symbol table with an optional ranking enhancer closure for future embedding integration.

## Why a Separate Service

`ProjectIntelService` (~800 lines) handles scanning, parsing, and persistence. Adding retrieval/ranking logic would overload it. `ProjectContextIndex` is a consumer of GusIntel, not a producer. Clear boundary: intel service writes the index, context index reads it.

## Core Service

```swift
final class ProjectContextIndex: @unchecked Sendable {
    private let intelService: ProjectIntelService

    /// Optional ranking enhancer — embeddings slot in here later.
    /// Takes (query, initial BM25-ranked results) → re-ranked results.
    /// When nil, BM25 ordering is used as-is.
    var rankingEnhancer: ((String, [ScoredResult]) -> [ScoredResult])?

    init(intelService: ProjectIntelService)

    func getRepresentativeCode(projectPath: String, language: String?, maxSnippets: Int) -> [CodeSnippet]
    func getArchitectureDescription(projectPath: String) -> ArchitectureSnapshot
    func search(query: String, projectPath: String, maxResults: Int) -> [ScoredResult]
    func getRecentPatterns(projectPath: String, since: Date?) -> [PatternSummary]
}
```

## Retrieval Methods

### getRepresentativeCode

Selects files that represent how this project actually works. Selection strategy:

1. Filter GusIntel file index by language (or all if nil)
2. Score each file by three signals already in GusIntel:
   - Module importance: files in architecture modules with more `keyFiles` entries rank higher
   - Symbol density: files with more functions/classes (from tree-sitter symbols) are more representative than config/glue files
   - Recency: files in `recentChanges` get a small boost
3. Select top N, read first ~100 lines from disk
4. Return as `CodeSnippet` with module name included

### getArchitectureDescription

Structured accessor over existing GusIntel data — no new scanning:
- `pattern`: detected architecture (MVVM, MVC, feature-based, etc.)
- `modules`: name, path, description, file count — from `GusIntel.architecture.modules`
- `techStack`: languages, frameworks, build tools — from `GusIntel.techStack`
- `conventions`: naming, testing, commit patterns — from `GusIntel.conventions`
- `entryPoints`: from `GusIntel.architecture.entryPoints`

### search

BM25-style text search over symbol table + file paths + module descriptions. Tokenize query, score by TF-IDF across the project. If `rankingEnhancer` is set, pass results through it for re-ranking. Returns `ScoredResult` with path, match context, normalized score.

BM25 implementation is a private helper inside ProjectContextIndex. Builds an inverted index from symbols on first query per project, cached in memory, invalidated when GusIntel's `lastIncrementalScanAt` changes.

### getRecentPatterns

Surfaces recent learnings and changes from `GusIntel.learnings` and `GusIntel.recentChanges`, filtered by optional `since` date. Returns `PatternSummary` with description, files changed, and date.

## Data Types

All pure Sendable structs, no SwiftData:

```swift
struct CodeSnippet: Sendable {
    let path: String           // relative path
    let language: String
    let content: String        // first ~100 lines
    let moduleName: String?    // from architecture module, nil if unassigned
    let symbolCount: Int       // functions + classes in this file
}

struct ArchitectureSnapshot: Sendable {
    let pattern: String
    let modules: [(name: String, path: String, description: String, fileCount: Int)]
    let techStack: [String]
    let conventions: [String]
    let entryPoints: [String]
}

struct ScoredResult: Sendable {
    let path: String
    let matchContext: String
    let score: Double          // 0.0–1.0 normalized
    let language: String
}

struct PatternSummary: Sendable {
    let description: String
    let filesChanged: [String]
    let date: Date
}
```

## Integration Points

1. **AgentPipeline.buildTaskContext()** — add optional `contextIndex` property. Use `search()` to pull code relevant to step instruction instead of dumping full context summary. More focused = better LLM output.

2. **Future calibration system** — `ProjectPromptGenerator` calls `getRepresentativeCode()` and `getArchitectureDescription()` to auto-generate project-specific test prompts.

3. **IntakeEngine** — can use `getArchitectureDescription()` for smarter scope estimation.

4. **GusApp.swift** — create `ProjectContextIndex(intelService:)` and wire to pipeline.

## Files

### Create
| File | Purpose |
|------|---------|
| `Gus/Services/ProjectContextIndex.swift` | Core retrieval service + BM25 helper |
| `Gus/Models/ContextIndexTypes.swift` | CodeSnippet, ArchitectureSnapshot, ScoredResult, PatternSummary |
| `GusTests/ProjectContextIndexTests.swift` | Tests for all retrieval methods + BM25 |

### Modify
| File | Change |
|------|--------|
| `Gus/Services/AgentPipeline.swift` | Add `contextIndex` property, use in `buildTaskContext()` |
| `Gus/GusApp.swift` | Create and wire `ProjectContextIndex` |

## Design Decisions

- **No embeddings** — BM25 over existing symbol data is sufficient. Jetson VRAM is shared; 500MB per project × 5 projects = 2.5GB unavailable during Night Shift calibration runs.
- **rankingEnhancer closure** — future embedding system sets this to re-rank BM25 results by cosine similarity. Callers never change.
- **Inverted index cached in memory** — invalidated when `lastIncrementalScanAt` changes. Zero disk overhead beyond what GusIntel already stores.
- **100-line snippet cap** — enough for calibration prompts without blowing context windows.
