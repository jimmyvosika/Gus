# Project Intelligence & Automation — Design Spec

**Date:** 2026-03-11
**Status:** Approved
**Scope:** 4 waves — ProjectIntelService, Tree-sitter AST, CredentialVault, BrowserAutomationService

---

## Problem Statement

GUS currently rediscovers project context every session via shallow file scanning (ProjectContextScanner) and flat markdown accumulation (KnowledgeFileManager). This wastes time, produces shallow understanding, and doesn't improve over time. Additionally, GUS has no ability to securely store credentials or automate browser-based tasks like downloading reports from authenticated websites.

## Design Decisions

- **Approach B (Unified Intelligence Service)** — new `ProjectIntelService` replaces and absorbs `ProjectContextScanner` + `KnowledgeFileManager`
- **Storage:** `.gus/gus-intel.json` inside each project folder (travels with repo, human-readable)
- **AST Parsing:** Tree-sitter CLI subprocess (`tree-sitter parse`), graceful fallback to shallow scan
- **Credentials:** macOS Keychain Services (encrypted at rest, hardware-backed on Apple Silicon)
- **Browser Automation:** Playwright headless Chrome via MCP

---

## Wave 1: ProjectIntelService Core

### New Files

**`Gus/Services/ProjectIntelService.swift`** — Single service owning all project understanding.

### Data Model — GusIntel (Codable, not SwiftData)

```swift
struct GusIntel: Codable {
    var version: String = "1.0"
    var projectName: String
    var folderPath: String
    var lastFullScanAt: Date?
    var lastIncrementalScanAt: Date?

    var techStack: TechStack
    var architecture: Architecture
    var fileIndex: FileIndex
    var dependencies: Dependencies
    var conventions: Conventions
    var learnings: [Learning]
    var recentChanges: [RecentChange]
    var knownIssues: [KnownIssue]
}

struct TechStack: Codable {
    var languages: [String]           // ["Swift", "TypeScript"]
    var frameworks: [String]          // ["SwiftUI", "React Native"]
    var buildTools: [String]          // ["XcodeGen", "npm"]
    var testing: [String]             // ["XCTest", "jest"]
    var buildCommands: [String: String] // ["build": "xcodegen generate && xcodebuild...", "test": "..."]
}

struct Architecture: Codable {
    var pattern: String               // "MVVM with @Observable ViewModels"
    var entryPoints: [String]         // ["GusApp.swift"]
    var modules: [Module]

    struct Module: Codable {
        var name: String              // "AgentPipeline"
        var path: String              // "Gus/Services/"
        var description: String       // "Multi-phase agent execution engine"
        var fileCount: Int
        var keyFiles: [String]        // top 5 most important files
    }
}

struct FileIndex: Codable {
    var totalFiles: Int
    var byLanguage: [String: Int]     // ["swift": 89, "typescript": 12]
    var files: [FileEntry]

    struct FileEntry: Codable {
        var path: String              // relative to project root
        var language: String
        var sizeBytes: Int
        var lastModified: Date
        var contentHash: String       // SHA256 of file content (for change detection)
    }
}

struct Dependencies: Codable {
    var packages: [PackageDep]        // parsed from Package.swift, package.json, etc.
    var configFiles: [String: String] // filename → first 200 lines of content

    struct PackageDep: Codable {
        var name: String
        var version: String?
        var source: String            // "spm", "npm", "pip", "cocoapods"
    }
}

struct Conventions: Codable {
    var naming: String                // "camelCase for Swift, snake_case for Python"
    var testing: String               // "Co-locate tests as *Tests.swift"
    var commits: String               // "Conventional commits"
    var patterns: [String]            // ["@Observable ViewModels", "Process() for shell"]
}

struct Learning: Codable {
    var date: Date
    var taskTitle: String
    var insights: [String]            // tech decisions, patterns, preferences
}

struct RecentChange: Codable {
    var date: Date
    var summary: String
    var filesChanged: [String]
}

struct KnownIssue: Codable {
    var description: String
    var location: String?             // file:line
    var priority: String              // "low", "medium", "high"
    var discoveredAt: Date
}
```

### ProjectIntelService API

```swift
final class ProjectIntelService: @unchecked Sendable {
    /// Read cached intel (fast, no I/O if already loaded)
    func intel(for project: Project) -> GusIntel?

    /// Full scan — walks entire tree, reads configs, detects everything
    /// Called on project init or manual trigger. 15-60 sec.
    func fullScan(project: Project) async -> GusIntel

    /// Incremental scan — git diff since last scan, update changed files only. 1-3 sec.
    func incrementalScan(project: Project) async -> GusIntel

    /// Ensure intel is fresh — incremental if stale, full if missing
    func ensureFresh(project: Project) async -> GusIntel

    /// Record completed task — append learnings, update recentChanges
    func recordTaskCompletion(project: Project, taskTitle: String, filesChanged: [String], learnings: [String], issues: [KnownIssue])

    /// Get context summary for LLM prompts (formatted text, not raw JSON)
    func contextSummary(for project: Project) -> String
}
```

### Scan Logic

**Full scan steps:**
1. Walk directory tree (skip: .git, node_modules, .build, DerivedData, __pycache__, .next, dist, Pods, .swiftpm, vendor, .gus)
2. For each file: record path, language (by extension), size, last modified, SHA256 hash
3. Detect tech stack from file extensions and config files (same heuristics as current ProjectContextScanner)
4. Parse config files for dependencies (package.json → npm deps, Podfile → pods, etc.)
5. Infer build commands from detected tooling
6. Read existing `.gus/gus.md` and migrate content into `learnings` array
7. Detect architecture: group files into modules by directory, identify entry points
8. Write `.gus/gus-intel.json`

**Incremental scan steps:**
1. Run `git diff --name-only <lastScannedAt>` (or compare file hashes if not a git repo)
2. For each changed file: update FileEntry (size, hash, lastModified)
3. For deleted files: remove from index
4. For new files: add to index with language detection
5. If config files changed: re-parse dependencies
6. Update `lastIncrementalScanAt`
7. Write `.gus/gus-intel.json`

### Migration Plan

1. `ProjectContextScanner.scan()` logic → `ProjectIntelService.fullScan()` (scanning heuristics preserved)
2. `KnowledgeFileManager.compileQAToKnowledge()` → `ProjectIntelService.recordTaskCompletion()`
3. `KnowledgeFileManager.readKnowledge()` → `ProjectIntelService.intel().learnings`
4. `ProjectContext` struct → view computed from `GusIntel`
5. Update callers: `IntakeEngine`, `AgentPipeline.buildTaskContext()`, `TaskIntakeViewModel`, `MainWindowView`
6. Delete `ProjectContextScanner.swift` and `KnowledgeFileManager.swift`

---

## Wave 2: Tree-sitter AST Integration

### New Data in GusIntel

```swift
struct FileSymbols: Codable {
    var path: String
    var functions: [SymbolInfo]
    var classes: [SymbolInfo]
    var imports: [String]
    var exports: [String]

    struct SymbolInfo: Codable {
        var name: String
        var line: Int
        var signature: String?        // "func foo(bar: Int) -> String"
        var visibility: String?       // "public", "private", "internal"
    }
}
```

Add `var symbols: [FileSymbols]` to `GusIntel`.

### Tree-sitter Integration

**Runtime check:**
```swift
func isTreeSitterAvailable() -> Bool {
    // Check if `tree-sitter` binary exists in PATH
    Process() -> exit code 0 for `which tree-sitter`
}
```

**Grammar management:**
- On first scan for a language, check if grammar is available
- If not, attempt `tree-sitter init-config` and grammar download
- Cache grammar availability per-language to avoid repeated checks
- Supported languages (initial): Swift, TypeScript, JavaScript, Python, Go, Rust, Java, Ruby

**AST extraction flow:**
1. For each source file in the project:
2. Run `tree-sitter parse <file>` → S-expression output
3. Parse S-expression for: function_declaration, class_declaration, import_statement, export_statement
4. Extract name, line number, signature (reconstruct from child nodes)
5. Store as `FileSymbols` in the intel file

**Graceful fallback:**
If Tree-sitter is not installed or a grammar is missing, the file still gets indexed in `fileIndex` — it just won't have `symbols` data. All consumers must handle `symbols` being empty.

**Performance:**
- Parse only source files (skip images, binaries, configs)
- Cap at 500 files per scan (warn if project exceeds this)
- Incremental: only re-parse files whose contentHash changed

---

## Wave 3: CredentialVault

### New Files

- **`Gus/Services/CredentialVault.swift`** — Keychain wrapper for website credentials
- **`Gus/Models/CredentialEntry.swift`** — Lightweight struct (NOT SwiftData — metadata only, password stays in Keychain)
- **`Gus/Views/Settings/CredentialManagerPane.swift`** — Settings UI for managing credentials

### CredentialEntry (metadata only)

```swift
struct CredentialEntry: Codable, Identifiable {
    var id: UUID
    var service: String               // "ups.com"
    var account: String               // "jimmy@example.com"
    var url: String?                  // "https://www.ups.com/lasso/login"
    var label: String?                // "UPS Billing Account"
    var notes: String?                // "Use the business account, not personal"
    var createdAt: Date
    var lastUsedAt: Date?
}
```

Metadata stored in `.gus/credentials-index.json` (NO passwords — just service names and accounts for display). Passwords live exclusively in macOS Keychain.

### CredentialVault API

```swift
final class CredentialVault {
    /// Store a new credential (password goes to Keychain, metadata to index)
    func store(service: String, account: String, password: String, url: String?, label: String?, notes: String?) throws

    /// Retrieve password at moment of use (returns nil if not found)
    func retrieve(service: String) throws -> (account: String, password: String)?

    /// List all stored credentials (metadata only, never passwords)
    func list() -> [CredentialEntry]

    /// Delete a credential from both Keychain and index
    func delete(service: String) throws

    /// Record usage for audit trail
    func recordUsage(service: String)
}
```

### Security Rules (Non-Negotiable)

1. Passwords NEVER appear in: log files, LLM prompts, context packages, audit logs, crash reports, console output
2. Passwords retrieved ONLY at the instant of form fill, then immediately released (no caching)
3. Audit log records: "credential for ups.com accessed at <timestamp>" — never the value
4. `credentials-index.json` contains NO passwords — only service/account/url metadata
5. If GUS context is sent to a cloud LLM, credential references are stripped/redacted
6. Keychain items use `kSecAttrAccessible: kSecAttrAccessibleWhenUnlocked` — only available when user is logged in

### Settings UI

Simple list in Settings:
- Table: Service | Account | URL | Last Used
- Add button → sheet with service, account, password (SecureField), url, label, notes
- Edit button → same sheet, password field shows "••••••" with "Change password" option
- Delete button → confirmation dialog → removes from Keychain + index
- Test button → attempts to retrieve from Keychain, shows success/failure

---

## Wave 4: BrowserAutomationService

### New Files

- **`Gus/Models/WebTask.swift`** — SwiftData model for browser automation tasks
- **`Gus/Services/BrowserAutomationService.swift`** — Playwright orchestration
- **`Gus/Views/MainWindow/WebTasksView.swift`** — UI for managing web tasks

### WebTask Model (SwiftData)

```swift
@Model
final class WebTask {
    var id: UUID = UUID()
    var name: String = ""                    // "Download UPS Billing Report"
    var url: String = ""                     // "https://ups.com/login"
    var credentialService: String = ""       // references CredentialVault service name
    var stepsData: Data = Data()             // JSON-encoded [WebTaskStep]
    var cronExpression: String = ""          // "0 6 * * 1-5" for weekday 6am
    var downloadPath: String = ""            // where to save downloads
    var isEnabled: Bool = true
    var lastRunAt: Date?
    var lastRunStatusRaw: String = "pending" // pending, success, failed, needsAuth
    var lastErrorMessage: String = ""
    var screenshotOnFailure: Bool = true
    var maxRetries: Int = 1
    var createdAt: Date = Date()

    var steps: [WebTaskStep] {
        get { (try? JSONDecoder().decode([WebTaskStep].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}
```

### WebTaskStep

```swift
enum WebTaskStep: Codable {
    case navigate(url: String)
    case fillCredential(selector: String, field: CredentialField)
    case click(selector: String)
    case waitForSelector(selector: String, timeoutSeconds: Int = 10)
    case waitForText(text: String, timeoutSeconds: Int = 10)
    case waitSeconds(seconds: Int)
    case download(selector: String)
    case screenshot(label: String)
    case extractText(selector: String, saveAs: String)

    enum CredentialField: String, Codable {
        case username
        case password
    }
}
```

### BrowserAutomationService

```swift
final class BrowserAutomationService {
    let credentialVault: CredentialVault

    /// Execute a web task
    func execute(task: WebTask) async throws -> WebTaskResult

    /// Execute a single step (used internally and for testing)
    func executeStep(_ step: WebTaskStep, task: WebTask) async throws
}

struct WebTaskResult {
    var success: Bool
    var downloadedFiles: [String]
    var extractedData: [String: String]
    var screenshotPaths: [String]
    var errorMessage: String?
    var duration: TimeInterval
}
```

**Execution flow:**
1. Retrieve credentials from `CredentialVault` (if `credentialService` is set)
2. Launch Playwright headless browser session
3. Execute steps sequentially
4. For `fillCredential` steps: inject username/password from vault directly into form fields
5. For `download` steps: save to `downloadPath` with timestamp
6. On failure: screenshot, log error, retry up to `maxRetries`
7. After max retries: mark as `.needsAuth` or `.failed`, notify user
8. Return `WebTaskResult` with all artifacts

**Schedule integration:**
WebTasks with a `cronExpression` are registered with `AgentScheduler`. The scheduler calls `BrowserAutomationService.execute(task:)` on schedule. Results are logged as `ActivityLogEntry` records.

### Recording Mode (Future Enhancement)

For v1, users define steps manually (or GUS generates them from natural language instructions like "log into UPS, go to billing, download the CSV"). Recording mode (capture user's browser actions and replay) is deferred to a follow-up iteration.

---

## Consumer Updates

### IntakeEngine Changes
- Replace `ProjectContext` parameter with `GusIntel`
- Use `intel.techStack` for auto-filling tech questions
- Use `intel.conventions` for convention-aware question generation
- Use `intel.learnings` instead of reading `.gus/gus.md` separately
- Use `intel.symbols` for understanding code structure in questions

### AgentPipeline.buildTaskContext() Changes
- Read `GusIntel` via `ProjectIntelService.intel(for:)`
- Include architecture summary, relevant module info, conventions
- Include relevant symbols (functions/classes in affected modules)
- Context is structured and targeted, not a raw file dump

### MainWindowView / TaskIntakeViewModel Changes
- Replace `ProjectContextScanner` dependency with `ProjectIntelService`
- Replace `KnowledgeFileManager` dependency with `ProjectIntelService`
- Call `ensureFresh()` when opening a project or starting task intake

---

## Files Created/Modified Summary

### New Files (Wave 1)
- `Gus/Services/ProjectIntelService.swift`
- `Gus/Models/GusIntel.swift` (all Codable structs)

### New Files (Wave 2)
- Additions to `ProjectIntelService.swift` (AST methods)
- `Gus/Services/TreeSitterParser.swift` (CLI subprocess wrapper)

### New Files (Wave 3)
- `Gus/Services/CredentialVault.swift`
- `Gus/Models/CredentialEntry.swift`
- `Gus/Views/Settings/CredentialManagerPane.swift`

### New Files (Wave 4)
- `Gus/Models/WebTask.swift`
- `Gus/Services/BrowserAutomationService.swift`
- `Gus/Views/MainWindow/WebTasksView.swift`

### Deleted Files (after Wave 1 migration)
- `Gus/Services/ProjectContextScanner.swift`
- `Gus/Services/KnowledgeFileManager.swift`

### Modified Files
- `Gus/Services/IntakeEngine.swift` — switch to GusIntel
- `Gus/Services/AgentPipeline.swift` — switch to ProjectIntelService
- `Gus/Views/MainWindow/MainWindowView.swift` — wire ProjectIntelService
- `Gus/ViewModels/TaskIntakeViewModel.swift` — replace scanner/knowledge deps
- `Gus/GusApp.swift` — register WebTask in schema, create ProjectIntelService
- `Gus/Views/Settings/SettingsView.swift` — add CredentialManagerPane tab
- `project.yml` — add new source files
