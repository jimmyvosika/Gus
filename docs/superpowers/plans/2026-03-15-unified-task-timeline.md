# Unified Task Timeline Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the split TaskChat/CouncilChannel/ActivityStream with a single unified timeline per task, where personalities are first-class participants, artifacts have rich cards with full paths, and the sidebar shows live task status.

**Architecture:** Extend `TaskMessage` (SwiftData) with personality attribution, timeline event types, council metadata, and artifact enrichment. All pipeline and council events post as TaskMessages. New SwiftUI components render each event type. CouncilOrchestrator drops ChannelService dependency, posts directly to SwiftData. Sidebar rebuilt with 4 sections and live status.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, macOS 15+, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-15-unified-task-timeline-design.md`

---

## Chunk 1: Data Model & Enum Foundation

Everything depends on these two tasks. They must land first.

### Task 1: TimelineEventType Enum

**Files:**
- Create: `Gus/Models/TimelineEventType.swift`
- Test: `GusTests/TimelineEventTypeTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/TimelineEventTypeTests.swift
import XCTest
@testable import Gus

final class TimelineEventTypeTests: XCTestCase {
    func testAllCasesHaveRawValues() {
        // Every case should round-trip through rawValue
        for eventType in TimelineEventType.allCases {
            let raw = eventType.rawValue
            XCTAssertEqual(TimelineEventType(rawValue: raw), eventType, "Round-trip failed for \(raw)")
        }
    }

    func testLegacyMapping() {
        // Old TaskMessageType cases map correctly
        XCTAssertEqual(TimelineEventType.fromLegacy(.text), .text)
        XCTAssertEqual(TimelineEventType.fromLegacy(.summary), .summary)
        XCTAssertEqual(TimelineEventType.fromLegacy(.question), .question)
        XCTAssertEqual(TimelineEventType.fromLegacy(.status), .status)
        XCTAssertEqual(TimelineEventType.fromLegacy(.artifact), .artifact)
        XCTAssertEqual(TimelineEventType.fromLegacy(.error), .error)
        XCTAssertEqual(TimelineEventType.fromLegacy(.plan), .plan)
        XCTAssertEqual(TimelineEventType.fromLegacy(.verification), .verification)
    }

    func testIsCollapsibleByDefault() {
        XCTAssertTrue(TimelineEventType.councilStart.isCollapsibleByDefault)
        XCTAssertTrue(TimelineEventType.councilProposal.isCollapsibleByDefault)
        XCTAssertTrue(TimelineEventType.councilCritique.isCollapsibleByDefault)
        XCTAssertTrue(TimelineEventType.councilVote.isCollapsibleByDefault)
        XCTAssertFalse(TimelineEventType.councilDecision.isCollapsibleByDefault)
        XCTAssertFalse(TimelineEventType.stepStart.isCollapsibleByDefault)
        XCTAssertFalse(TimelineEventType.userMessage.isCollapsibleByDefault)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E "TimelineEventType|error:|BUILD"`
Expected: Compile error — `TimelineEventType` not defined

- [ ] **Step 3: Write the enum**

```swift
// Gus/Models/TimelineEventType.swift
import Foundation

enum TimelineEventType: String, Codable, CaseIterable, Sendable {
    // User interaction
    case userMessage
    case userReply

    // Pipeline phases
    case phaseTransition
    case stepStart
    case stepComplete
    case stepFailed

    // Council events (grouped by councilSessionID)
    case councilStart
    case councilProposal
    case councilCritique
    case councilVote
    case councilDecision

    // Artifacts & output
    case artifact
    case verification

    // System
    case question
    case status
    case error

    // Legacy compatibility
    case text
    case summary
    case plan

    // MARK: - Legacy Mapping

    /// Maps old TaskMessageType to TimelineEventType.
    static func fromLegacy(_ legacy: TaskMessageType) -> TimelineEventType {
        switch legacy {
        case .text: return .text
        case .summary: return .summary
        case .question: return .question
        case .status: return .status
        case .artifact: return .artifact
        case .error: return .error
        case .plan: return .plan
        case .verification: return .verification
        }
    }

    // MARK: - Display Helpers

    /// Whether this event type should be rendered collapsed by default.
    var isCollapsibleByDefault: Bool {
        switch self {
        case .councilStart, .councilProposal, .councilCritique, .councilVote:
            return true
        default:
            return false
        }
    }

    /// Rendering decision: if timelineEventType is set and not plain "text",
    /// use it. Otherwise fall back to legacy TaskMessageType mapping.
    static func resolve(timelineRaw: String, legacyRaw: String) -> TimelineEventType {
        if !timelineRaw.isEmpty, timelineRaw != "text",
           let resolved = TimelineEventType(rawValue: timelineRaw) {
            return resolved
        }
        if let legacy = TaskMessageType(rawValue: legacyRaw) {
            return fromLegacy(legacy)
        }
        return .text
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E "TimelineEventType|Passed|Failed|BUILD"`
Expected: All 3 tests PASS

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/TimelineEventType.swift GusTests/TimelineEventTypeTests.swift
git commit -m "feat: add TimelineEventType enum with legacy mapping"
```

---

### Task 2: Extend TaskMessage with Timeline Properties

**Files:**
- Modify: `Gus/Models/TaskMessage.swift` (after line 24, before line 26)
- Test: `GusTests/TaskMessageTimelineTests.swift`

- [ ] **Step 1: Write the test file**

```swift
// GusTests/TaskMessageTimelineTests.swift
import XCTest
import SwiftData
@testable import Gus

final class TaskMessageTimelineTests: XCTestCase {
    func testNewPropertiesHaveDefaults() {
        let msg = TaskMessage(taskID: UUID(), content: "test")
        XCTAssertEqual(msg.personalityID, "")
        XCTAssertEqual(msg.personalityName, "")
        XCTAssertEqual(msg.personalityEmoji, "")
        XCTAssertEqual(msg.personalityCategory, "")
        XCTAssertEqual(msg.timelineEventTypeRaw, "text")
        XCTAssertNil(msg.parentMessageID)
        XCTAssertNil(msg.councilSessionID)
        XCTAssertEqual(msg.expandedContent, "")
        XCTAssertEqual(msg.isCollapsible, false)
        XCTAssertEqual(msg.councilScore, 0.0)
        XCTAssertEqual(msg.councilRoundCount, 0)
        XCTAssertEqual(msg.artifactType, "")
        XCTAssertEqual(msg.artifactFileSize, 0)
    }

    func testResolvedTimelineEventType() {
        let msg = TaskMessage(taskID: UUID(), content: "test")

        // Default: falls back to legacy .text
        XCTAssertEqual(msg.resolvedEventType, .text)

        // Set timeline event type explicitly
        msg.timelineEventTypeRaw = TimelineEventType.councilDecision.rawValue
        XCTAssertEqual(msg.resolvedEventType, .councilDecision)

        // Legacy mapping when timeline is "text"
        msg.timelineEventTypeRaw = "text"
        msg.messageTypeRaw = TaskMessageType.question.rawValue
        XCTAssertEqual(msg.resolvedEventType, .question)
    }

    func testPersonalityCategoryMatchesEnum() {
        let msg = TaskMessage(taskID: UUID(), content: "test")
        msg.personalityCategory = PersonalityCategory.research.rawValue
        XCTAssertEqual(PersonalityCategory(rawValue: msg.personalityCategory), .research)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E "TaskMessageTimeline|error:|BUILD"`
Expected: Compile error — `personalityID` not found on TaskMessage

- [ ] **Step 3: Add properties to TaskMessage**

Add the following after `var isDev: Bool = false` (line 24) in `Gus/Models/TaskMessage.swift`:

```swift
    // MARK: - Timeline Properties

    // Personality attribution
    var personalityID: String = ""
    var personalityName: String = ""
    var personalityEmoji: String = ""
    var personalityCategory: String = ""  // PersonalityCategory.rawValue

    // Timeline structure
    var timelineEventTypeRaw: String = "text"
    var parentMessageID: UUID?
    var councilSessionID: UUID?
    var expandedContent: String = ""
    var isCollapsible: Bool = false

    // Council metadata
    var councilScore: Double = 0.0
    var councilRoundCount: Int = 0

    // Artifact enrichment
    var artifactType: String = ""
    var artifactFileSize: Int64 = 0

    // MARK: - Computed Timeline Helpers

    var resolvedEventType: TimelineEventType {
        TimelineEventType.resolve(timelineRaw: timelineEventTypeRaw, legacyRaw: messageTypeRaw)
    }

    var timelineEventType: TimelineEventType? {
        TimelineEventType(rawValue: timelineEventTypeRaw)
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E "TaskMessageTimeline|Passed|Failed|BUILD"`
Expected: All 3 tests PASS

- [ ] **Step 5: Verify full build succeeds (no migration issues)**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Gus/Models/TaskMessage.swift GusTests/TaskMessageTimelineTests.swift
git commit -m "feat: extend TaskMessage with timeline, personality, and artifact properties"
```

---

## Chunk 2: UI Components (Independent, Parallelizable)

These components have no dependencies on each other. They only depend on the data model from Chunk 1. Each can be built and tested independently.

### Task 3: PersonalityBadgeView

**Files:**
- Create: `Gus/Views/Components/PersonalityBadgeView.swift`

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Components/PersonalityBadgeView.swift
import SwiftUI

/// Displays a personality's avatar (emoji in colored circle), name, and model badge.
/// Reused across all personality-attributed timeline messages.
struct PersonalityBadgeView: View {
    let emoji: String
    let name: String
    let category: String      // PersonalityCategory.rawValue
    let modelName: String     // e.g., "llama3" or "gemini-1.5-flash"
    let providerRaw: String   // LLMProvider.rawValue
    let timestamp: Date

    var body: some View {
        HStack(spacing: 8) {
            // Avatar circle
            ZStack {
                Circle()
                    .fill(categoryGradient)
                    .frame(width: 28, height: 28)
                Text(emoji.isEmpty ? "🤖" : emoji)
                    .font(.system(size: 13))
            }

            // Name
            Text(name.isEmpty ? "AI Agent" : name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)

            // Model badge pill
            if !modelName.isEmpty {
                HStack(spacing: 3) {
                    Text(modelName)
                    Text(isLocal ? "local" : "cloud")
                }
                .font(.system(size: 9, weight: .medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isLocal ? Color.purple.opacity(0.15) : Color.green.opacity(0.15))
                .foregroundStyle(isLocal ? .purple : .green)
                .clipShape(Capsule())
            }

            Spacer()

            // Timestamp
            Text(timestamp, style: .time)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private var isLocal: Bool {
        providerRaw == "ollama" || providerRaw == "bitnet"
    }

    private var categoryGradient: LinearGradient {
        let colors: [Color] = switch PersonalityCategory(rawValue: category) {
        case .ideation: [.orange, .yellow]
        case .engineering: [.blue, .cyan]
        case .research: [.purple, .indigo]
        case .strategy: [.green, .mint]
        case .qualityControl: [.red, .pink]
        case nil: [.gray, .gray.opacity(0.7)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/PersonalityBadgeView.swift
git commit -m "feat: add PersonalityBadgeView component"
```

---

### Task 4: PhaseTransitionView

**Files:**
- Create: `Gus/Views/Components/PhaseTransitionView.swift`

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Components/PhaseTransitionView.swift
import SwiftUI

/// Centered divider with phase icon and label, used to visually separate pipeline phases.
struct PhaseTransitionView: View {
    let content: String  // e.g., "Investigating", "Decomposing into 4 steps"

    var body: some View {
        HStack(spacing: 8) {
            line
            HStack(spacing: 4) {
                Text(phaseIcon)
                    .font(.system(size: 12))
                Text(content)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            line
        }
        .padding(.vertical, 12)
    }

    private var line: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.2))
            .frame(height: 1)
    }

    private var phaseIcon: String {
        let lower = content.lowercased()
        if lower.contains("investigat") { return "🔍" }
        if lower.contains("decompos") || lower.contains("planning") { return "🧩" }
        if lower.contains("execut") { return "⚡" }
        if lower.contains("deliver") { return "📦" }
        if lower.contains("start") { return "🚀" }
        if lower.contains("complet") { return "✅" }
        return "▸"
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/PhaseTransitionView.swift
git commit -m "feat: add PhaseTransitionView divider component"
```

---

### Task 5: ArtifactCardView

**Files:**
- Create: `Gus/Views/Components/ArtifactCardView.swift`

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Components/ArtifactCardView.swift
import SwiftUI
import AppKit

/// Rich artifact card showing file icon, name, full path, size, and action buttons.
struct ArtifactCardView: View {
    let filePath: String
    let artifactType: String
    let fileSize: Int64
    let personalityName: String
    let stepNumber: Int
    var onPreview: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Icon + filename
            HStack(spacing: 8) {
                Text(typeIcon)
                    .font(.system(size: 20))
                Text(fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            // Full path
            Text(directoryPath)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            // Metadata line
            HStack(spacing: 8) {
                if fileSize > 0 {
                    Text(formattedSize)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if !personalityName.isEmpty {
                    Text("Created by \(personalityName)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if stepNumber > 0 {
                    Text("Step \(stepNumber)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }

            // Action buttons
            HStack(spacing: 12) {
                Button("Open File") { openFile() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Reveal in Finder") { revealInFinder() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if onPreview != nil {
                    Button("Preview") { onPreview?(filePath) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.green.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Computed

    private var fileName: String {
        (filePath as NSString).lastPathComponent
    }

    private var directoryPath: String {
        (filePath as NSString).deletingLastPathComponent
    }

    private var formattedSize: String {
        if fileSize == 0 { return "" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    private var typeIcon: String {
        switch artifactType.lowercased() {
        case "pdf": return "📄"
        case "image", "jpg", "jpeg", "png", "gif", "svg": return "🖼"
        case "code", "swift", "py", "js", "ts", "html", "css": return "💻"
        case "spreadsheet", "csv", "xlsx": return "📊"
        case "html", "web": return "🌐"
        default:
            // Infer from file extension
            let ext = (filePath as NSString).pathExtension.lowercased()
            switch ext {
            case "pdf": return "📄"
            case "jpg", "jpeg", "png", "gif", "svg", "webp": return "🖼"
            case "swift", "py", "js", "ts", "rb", "go", "rs": return "💻"
            case "csv", "xlsx", "xls": return "📊"
            case "html", "htm": return "🌐"
            default: return "📁"
            }
        }
    }

    // MARK: - Actions

    private func openFile() {
        let url = URL(fileURLWithPath: filePath)
        NSWorkspace.shared.open(url)
    }

    private func revealInFinder() {
        let url = URL(fileURLWithPath: filePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/ArtifactCardView.swift
git commit -m "feat: add ArtifactCardView with Open/Reveal/Preview actions"
```

---

### Task 6: CouncilBlockView (Progressive Depth)

**Files:**
- Create: `Gus/Views/Components/CouncilBlockView.swift`

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Components/CouncilBlockView.swift
import SwiftUI

/// Collapsible council debate section with progressive depth.
/// Groups council messages by councilSessionID and renders as:
/// - Collapsed: one-line summary with winner and score
/// - Expanded: proposal summaries, key critiques, vote grid
/// - Full depth: "Show full" expands individual proposal/critique text
struct CouncilBlockView: View {
    let messages: [TaskMessage]  // All messages with same councilSessionID
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header (always visible) — click to expand/collapse
            collapsedHeader
                .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() } }

            if isExpanded {
                expandedContent
                    .padding(.top, 8)
            }
        }
        .padding(12)
        .background(Color.purple.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.purple.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Collapsed Header

    private var collapsedHeader: some View {
        HStack(spacing: 8) {
            Text("COUNCIL")
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.purple)
                .foregroundColor(.white)
                .clipShape(Capsule())

            if let decision = decisionMessage {
                Text(decision.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer()

            // Metadata
            Text("\(uniquePersonalities.count) personalities")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            if let decision = decisionMessage, decision.councilRoundCount > 0 {
                Text("· \(decision.councilRoundCount) rounds")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Expanded Content

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Proposals
            if !proposals.isEmpty {
                sectionHeader("Proposals")
                ForEach(proposals) { msg in
                    ProposalRow(message: msg, isWinner: msg.personalityID == decisionMessage?.personalityID)
                }
            }

            // Key critiques
            if !critiques.isEmpty {
                sectionHeader("Key Debate Moments")
                ForEach(critiques.prefix(4)) { msg in
                    CritiqueRow(message: msg)
                }
            }

            // Vote results
            if !votes.isEmpty {
                sectionHeader("Vote Results")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(proposals.count, 3)), spacing: 8) {
                    ForEach(proposals) { proposal in
                        VoteCard(
                            emoji: proposal.personalityEmoji,
                            name: proposal.personalityName,
                            score: voteScore(for: proposal.personalityID),
                            isWinner: proposal.personalityID == decisionMessage?.personalityID
                        )
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var decisionMessage: TaskMessage? {
        messages.first { $0.resolvedEventType == .councilDecision }
    }

    private var proposals: [TaskMessage] {
        messages.filter { $0.resolvedEventType == .councilProposal }
    }

    private var critiques: [TaskMessage] {
        messages.filter { $0.resolvedEventType == .councilCritique }
            .sorted { $0.content.count > $1.content.count }  // Longest (richest) first
    }

    private var votes: [TaskMessage] {
        messages.filter { $0.resolvedEventType == .councilVote }
    }

    private var uniquePersonalities: Set<String> {
        Set(messages.compactMap { $0.personalityID.isEmpty ? nil : $0.personalityID })
    }

    private func voteScore(for personalityID: String) -> Double {
        // Find the decision message's score if this is the winner
        if personalityID == decisionMessage?.personalityID {
            return decisionMessage?.councilScore ?? 0.0
        }
        // Otherwise extract from vote messages if available
        return 0.0
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .tracking(0.5)
    }
}

// MARK: - Subviews

private struct ProposalRow: View {
    let message: TaskMessage
    let isWinner: Bool
    @State private var showFull = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Mini avatar
            ZStack {
                Circle()
                    .fill(Color.purple.opacity(0.2))
                    .frame(width: 24, height: 24)
                Text(message.personalityEmoji.isEmpty ? "🤖" : message.personalityEmoji)
                    .font(.system(size: 11))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(message.personalityName)
                        .font(.system(size: 11, weight: .semibold))
                    if isWinner {
                        Text("WINNER")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.2))
                            .foregroundStyle(.purple)
                            .clipShape(Capsule())
                    }
                }

                Text(message.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(showFull ? nil : 3)

                if !message.expandedContent.isEmpty {
                    Button(showFull ? "Hide full proposal" : "Show full proposal →") {
                        withAnimation { showFull.toggle() }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.purple)
                    .buttonStyle(.plain)

                    if showFull {
                        Text(message.expandedContent)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .padding(8)
                            .background(Color.primary.opacity(0.03))
                            .cornerRadius(6)
                    }
                }
            }
        }
        .padding(8)
        .background(isWinner ? Color.purple.opacity(0.06) : Color.clear)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isWinner ? Color.purple.opacity(0.3) : Color.clear, lineWidth: 1)
        )
    }
}

private struct CritiqueRow: View {
    let message: TaskMessage
    @State private var showFull = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.secondary.opacity(0.1))
                    .frame(width: 20, height: 20)
                Text(message.personalityEmoji.isEmpty ? "🤖" : message.personalityEmoji)
                    .font(.system(size: 10))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(message.personalityName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                Text(message.content)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(showFull ? nil : 2)

                if !message.expandedContent.isEmpty {
                    Button(showFull ? "Hide" : "Show full critique →") {
                        withAnimation { showFull.toggle() }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)

                    if showFull {
                        Text(message.expandedContent)
                            .font(.system(size: 11))
                            .foregroundStyle(.primary)
                            .padding(6)
                            .background(Color.primary.opacity(0.02))
                            .cornerRadius(4)
                    }
                }
            }
        }
        .padding(.leading, 12)
    }
}

private struct VoteCard: View {
    let emoji: String
    let name: String
    let score: Double
    let isWinner: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(emoji.isEmpty ? "🤖" : emoji)
                .font(.system(size: 18))
            Text(String(format: "%.1f", score))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isWinner ? .purple : .secondary)
            Text(name)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(isWinner ? Color.purple.opacity(0.08) : Color.primary.opacity(0.03))
        .cornerRadius(8)
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/CouncilBlockView.swift
git commit -m "feat: add CouncilBlockView with progressive depth"
```

---

### Task 7: ReplyPreviewView and InlineImagePreview

**Files:**
- Create: `Gus/Views/Components/ReplyPreviewView.swift`
- Create: `Gus/Views/Components/InlineImagePreview.swift`

- [ ] **Step 1: Create ReplyPreviewView**

```swift
// Gus/Views/Components/ReplyPreviewView.swift
import SwiftUI

/// Small "replying to" card shown above .userReply messages.
struct ReplyPreviewView: View {
    let parentContent: String
    let parentPersonalityEmoji: String
    let parentPersonalityName: String

    var body: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(Color.blue.opacity(0.4))
                .frame(width: 2)

            if !parentPersonalityEmoji.isEmpty {
                Text(parentPersonalityEmoji)
                    .font(.system(size: 10))
            }

            Text(parentPersonalityName.isEmpty ? "Message" : parentPersonalityName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            Text(String(parentContent.prefix(80)))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(6)
    }
}
```

- [ ] **Step 2: Create InlineImagePreview**

```swift
// Gus/Views/Components/InlineImagePreview.swift
import SwiftUI
import AppKit

/// Thumbnail preview for image artifacts in the timeline.
struct InlineImagePreview: View {
    let filePath: String
    var onTap: (() -> Void)?

    var body: some View {
        if let nsImage = NSImage(contentsOfFile: filePath) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 300, maxHeight: 200)
                .cornerRadius(8)
                .onTapGesture { onTap?() }
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                )
        }
    }
}
```

- [ ] **Step 3: Build to verify**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Components/ReplyPreviewView.swift Gus/Views/Components/InlineImagePreview.swift
git commit -m "feat: add ReplyPreviewView and InlineImagePreview components"
```

---

### Task 8: TimelineEventView (Main Renderer)

**Files:**
- Create: `Gus/Views/Components/TimelineEventView.swift`

This is the master renderer that dispatches to the right sub-view based on `resolvedEventType`. It replaces `ChatMessageView` as the primary message renderer.

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Components/TimelineEventView.swift
import SwiftUI

/// Master renderer for all timeline event types. Dispatches to specialized sub-views.
struct TimelineEventView: View {
    let message: TaskMessage
    let allMessages: [TaskMessage]  // For council grouping and reply lookups
    var onAnswer: ((TaskMessage, String) -> Void)?
    var onArtifactPreview: ((String) -> Void)?

    var body: some View {
        switch message.resolvedEventType {
        // Phase transitions — centered dividers
        case .phaseTransition:
            PhaseTransitionView(content: message.content)

        // User messages — blue bubble, right-aligned
        case .userMessage:
            userMessageView

        // User replies — with "replying to" preview
        case .userReply:
            userReplyView

        // Questions — orange card with inline reply
        case .question:
            questionView

        // Step lifecycle
        case .stepStart:
            stepStartView
        case .stepComplete:
            stepCompleteView
        case .stepFailed:
            errorView

        // Council events — grouped and collapsible
        case .councilDecision:
            councilDecisionView
        case .councilStart, .councilProposal, .councilCritique, .councilVote:
            // These are rendered as part of CouncilBlockView, grouped by councilSessionID.
            // If they appear individually (no session grouping), render as status.
            if message.councilSessionID != nil {
                EmptyView()  // Rendered by the council block grouping in the parent
            } else {
                statusView
            }

        // Artifacts
        case .artifact:
            artifactView

        // Verification
        case .verification:
            verificationView

        // Status — small gray text
        case .status:
            statusView

        // Error
        case .error:
            errorView

        // Legacy types
        case .text, .summary:
            textView
        case .plan:
            planView
        }
    }

    // MARK: - User Messages

    private var userMessageView: some View {
        HStack {
            Spacer(minLength: 60)
            Text(message.content)
                .font(.system(size: 13))
                .padding(10)
                .background(Color.blue.opacity(0.12))
                .foregroundStyle(.primary)
                .cornerRadius(12)
        }
        .padding(.vertical, 2)
    }

    private var userReplyView: some View {
        VStack(alignment: .trailing, spacing: 4) {
            // Find parent message
            if let parentID = message.parentMessageID,
               let parent = allMessages.first(where: { $0.id == parentID }) {
                ReplyPreviewView(
                    parentContent: parent.content,
                    parentPersonalityEmoji: parent.personalityEmoji,
                    parentPersonalityName: parent.personalityName
                )
            }
            userMessageView
        }
    }

    // MARK: - Questions

    @State private var replyText = ""

    private var questionView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            }

            Text(message.content)
                .font(.system(size: 13))

            if message.awaitingReply {
                HStack(spacing: 8) {
                    TextField("Type your answer...", text: $replyText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { submitAnswer() }
                    Button("Send") { submitAnswer() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(replyText.isEmpty)
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.06))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1.5)
        )
    }

    private func submitAnswer() {
        guard !replyText.isEmpty else { return }
        onAnswer?(message, replyText)
        replyText = ""
    }

    // MARK: - Step Events

    private var stepStartView: some View {
        VStack(alignment: .leading, spacing: 4) {
            PersonalityBadgeView(
                emoji: message.personalityEmoji, name: message.personalityName,
                category: message.personalityCategory, modelName: message.modelRaw,
                providerRaw: message.providerRaw, timestamp: message.createdAt
            )
            Text(message.content)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(8)
    }

    private var stepCompleteView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            }
            Text(message.content)
                .font(.system(size: 13))
                .foregroundStyle(.primary)

            // Show artifact chips if any
            if !message.artifactPaths.isEmpty {
                ForEach(message.artifactPaths, id: \.self) { path in
                    ArtifactCardView(
                        filePath: path,
                        artifactType: message.artifactType,
                        fileSize: message.artifactFileSize,
                        personalityName: message.personalityName,
                        stepNumber: message.stepNumber,
                        onPreview: onArtifactPreview
                    )
                }
            }
        }
        .padding(12)
        .overlay(
            Rectangle()
                .fill(Color.green.opacity(0.4))
                .frame(width: 3),
            alignment: .leading
        )
        .background(Color.primary.opacity(0.02))
        .cornerRadius(8)
    }

    // MARK: - Council Decision (the summary line)

    private var councilDecisionView: some View {
        let sessionMessages = allMessages.filter { $0.councilSessionID == message.councilSessionID }
        if sessionMessages.count > 1 {
            CouncilBlockView(messages: sessionMessages)
        } else {
            // Standalone decision (no other council messages found)
            HStack(spacing: 8) {
                Text("COUNCIL")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.purple)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                Text(message.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
            }
            .padding(10)
            .background(Color.purple.opacity(0.06))
            .cornerRadius(8)
        }
    }

    // MARK: - Artifacts

    private var artifactView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(message.artifactPaths, id: \.self) { path in
                ArtifactCardView(
                    filePath: path,
                    artifactType: message.artifactType.isEmpty ? inferType(from: path) : message.artifactType,
                    fileSize: message.artifactFileSize > 0 ? message.artifactFileSize : fileSize(at: path),
                    personalityName: message.personalityName,
                    stepNumber: message.stepNumber,
                    onPreview: onArtifactPreview
                )

                // Inline image preview
                let ext = (path as NSString).pathExtension.lowercased()
                if ["jpg", "jpeg", "png", "gif", "webp", "svg"].contains(ext) {
                    InlineImagePreview(filePath: path) { onArtifactPreview?(path) }
                }
            }
        }
    }

    // MARK: - Standard Views

    private var statusView: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(message.content)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var errorView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            }
            Text(message.content)
                .font(.system(size: 13))
        }
        .padding(12)
        .background(Color.red.opacity(0.06))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.red.opacity(0.3), lineWidth: 1.5)
        )
    }

    private var textView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            } else if message.sender != .human {
                // Legacy provider header for old messages
                LegacyProviderHeader(message: message)
            }
            Text(message.content)
                .font(.system(size: 13))
                .textSelection(.enabled)
        }
        .padding(10)
        .background(message.sender == .human ? Color.blue.opacity(0.08) : Color.primary.opacity(0.04))
        .cornerRadius(10)
    }

    private var planView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Task Plan")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.purple)
                Spacer()
            }
            Text(message.content)
                .font(.system(size: 12))
                .textSelection(.enabled)
        }
        .padding(12)
        .background(Color.purple.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.purple.opacity(0.2), lineWidth: 1)
        )
    }

    private var verificationView: some View {
        let borderColor: Color = message.content.contains("✅") ? .green :
                                  message.content.contains("❌") ? .red : .orange
        VStack(alignment: .leading) {
            Text(message.content)
                .font(.system(size: 12))
        }
        .padding(10)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor.opacity(0.4), lineWidth: 1)
        )
    }

    // MARK: - Helpers

    private func inferType(from path: String) -> String {
        (path as NSString).pathExtension.lowercased()
    }

    private func fileSize(at path: String) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
    }
}

// MARK: - Legacy Provider Header (self-contained, no ChatMessageView dependency)

private struct LegacyProviderHeader: View {
        let message: TaskMessage
        var body: some View {
            HStack(spacing: 6) {
                if let provider = message.provider {
                    Text(provider.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if !message.modelRaw.isEmpty {
                    Text(message.modelRaw)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if message.stepNumber > 0 {
                    Text("Step \(message.stepNumber)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Text(message.createdAt, style: .time)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
```

**Note:** The `LegacyProviderHeader` is defined as a self-contained struct inside `TimelineEventView.swift` (not as an extension on `ChatMessageView`) to avoid access-level conflicts with `ChatMessageView`'s private `providerHeader()` method. Move it out of the `ChatMessageView` extension and make it a private struct within the file:

- [ ] **Step 2: Build to verify**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|BUILD" | head -10`
Expected: BUILD SUCCEEDED (may need minor fixes for ChatMessageView access)

- [ ] **Step 3: Fix any build errors from ChatMessageView access levels**

If `ChatMessageView` has a private `providerHeader()` that conflicts, make the `LegacyProviderHeader` self-contained instead of referencing `ChatMessageView`.

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Components/TimelineEventView.swift
git commit -m "feat: add TimelineEventView master renderer for all timeline event types"
```

---

## Chunk 3: ViewModel Rebuild & TaskSidebarRowView

**IMPORTANT:** Task 10 (ViewModel) must complete before Task 9 (SidebarRowView) because the view depends on new `TaskChatSidebarItem` properties added in the ViewModel task.

### Task 9: TaskSidebarRowView

**Files:**
- Create: `Gus/Views/Components/TaskSidebarRowView.swift`

- [ ] **Step 1: Create the view**

```swift
// Gus/Views/Components/TaskSidebarRowView.swift
import SwiftUI

/// Enriched sidebar row showing live status, progress bar, personality avatars, and local/cloud counts.
struct TaskSidebarRowView: View {
    let item: TaskChatSidebarItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Title + unread badge
            HStack {
                Text(item.title)
                    .font(.system(size: 12, weight: item.unreadCount > 0 ? .bold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if item.unreadCount > 0 {
                    Text("\(item.unreadCount)")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
            }

            // Live status line
            if !item.liveStatus.isEmpty {
                Text(item.liveStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // Progress bar (only during execution)
            if item.totalSteps > 0 {
                ProgressView(value: Double(item.completedSteps), total: Double(item.totalSteps))
                    .progressViewStyle(.linear)
                    .tint(.blue)
                HStack {
                    Text("Step \(item.completedSteps)/\(item.totalSteps)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

            // Personality avatars + local/cloud counts
            HStack {
                // Personality emoji circles
                HStack(spacing: 2) {
                    ForEach(item.personalityEmojis.prefix(5), id: \.self) { emoji in
                        ZStack {
                            Circle()
                                .fill(Color.purple.opacity(0.15))
                                .frame(width: 18, height: 18)
                            Text(emoji)
                                .font(.system(size: 9))
                        }
                    }
                    if item.personalityEmojis.count > 5 {
                        Text("+\(item.personalityEmojis.count - 5)")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                // Local/cloud counters
                HStack(spacing: 4) {
                    if item.localCallCount > 0 {
                        Text("\(item.localCallCount) local")
                            .font(.system(size: 9))
                            .foregroundStyle(.purple)
                    }
                    if item.localCallCount > 0 && item.cloudCallCount > 0 {
                        Text("·")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    if item.cloudCallCount > 0 {
                        Text("\(item.cloudCallCount) cloud")
                            .font(.system(size: 9))
                            .foregroundStyle(.green)
                    }
                    if item.localCallCount == 0 && item.cloudCallCount == 0 {
                        Text("no calls yet")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(8)
    }
}
```

- [ ] **Step 2: Build to verify**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -3`
Expected: BUILD SUCCEEDED (Task 10 must be completed BEFORE this task — it adds the required `TaskChatSidebarItem` properties)

**IMPORTANT:** Task 10 (TaskChatViewModel rebuild) MUST run before this task. Task 10 adds `liveStatus`, `totalSteps`, `completedSteps`, `personalityEmojis`, `localCallCount`, `cloudCallCount` to `TaskChatSidebarItem`. This view depends on those properties.

- [ ] **Step 3: Commit**

```bash
git add Gus/Views/Components/TaskSidebarRowView.swift
git commit -m "feat: add TaskSidebarRowView with live status and personality avatars"
```

---

### Task 10: TaskChatViewModel Rebuild

**Files:**
- Modify: `Gus/ViewModels/TaskChatViewModel.swift`

This is the biggest ViewModel change. The sidebar item model needs new fields, `refresh()` needs 4-section logic, and live status computation must be added.

- [ ] **Step 1: Read current TaskChatViewModel to identify exact structures**

Read `Gus/ViewModels/TaskChatViewModel.swift` fully. Identify:
- `TaskChatSidebarItem` struct definition and its current properties
- `TaskChatSidebarSection` struct definition
- `refresh()` method (lines 73-202)
- `loadMessages()` method (lines 207-233)
- `answerQuestion()` and `sendReply()` methods

- [ ] **Step 2: Extend TaskChatSidebarItem with new fields**

Add these properties to the `TaskChatSidebarItem` struct:

```swift
var liveStatus: String = ""           // "Storyteller drafting...", "Council debating Round 2/3"
var totalSteps: Int = 0               // 0 = no progress bar
var completedSteps: Int = 0
var personalityEmojis: [String] = []  // unique emojis from messages
var localCallCount: Int = 0           // messages where provider is ollama/bitnet
var cloudCallCount: Int = 0           // messages where provider is cloud
```

- [ ] **Step 3: Add SidebarSectionType enum**

Add before the sections property:

```swift
enum SidebarSectionType: String {
    case needsAttention = "Needs Attention"
    case active = "Active"
    case queued = "Queued"
    case completed = "Completed"
}
```

Update `TaskChatSidebarSection` to include a `type: SidebarSectionType` property.

- [ ] **Step 4: Rewrite refresh() with 4-section logic**

Replace the `refresh()` method body. The new logic:

1. Fetch all TaskMessages grouped by taskID (same as before)
2. Fetch all ProjectTasks that have messages
3. Build sidebar items with NEW fields:
   - `liveStatus`: derived from the latest `.status`, `.stepStart`, or `.councilStart` message
   - `totalSteps` / `completedSteps`: count AgentSteps for the task
   - `personalityEmojis`: unique emojis from all messages for this task
   - `localCallCount` / `cloudCallCount`: count messages by provider type
4. Partition into 4 sections based on `TaskProgress`:
   - Needs Attention: any task with `awaitingReply == true` message
   - Active: `.investigating`, `.inProgress` (and not in Needs Attention)
   - Queued: `.fresh`, `.awaitingReview`, `.awaitingHuman` with no awaiting questions, `.paused`
   - Completed: `.done`

- [ ] **Step 5: Add createTaskAndOpenChat() method**

```swift
func createTaskAndOpenChat(title: String, project: Project?) {
    let task = ProjectTask(title: title, project: project)
    task.isAITask = true
    task.owner = .ai
    task.progress = .investigating
    modelContext.insert(task)
    try? modelContext.save()

    // Post first timeline message
    let msg = TaskMessage(taskID: task.id, content: "Starting...", sender: .system, messageType: .status)
    msg.timelineEventTypeRaw = TimelineEventType.phaseTransition.rawValue
    modelContext.insert(msg)
    try? modelContext.save()

    // Select the new task's chat
    selectedTaskID = task.id
    loadMessages(for: task.id)
}
```

- [ ] **Step 6: Update loadMessages() for unread scroll**

In `loadMessages(for:)`, before marking all as read, record the index of the first unread message:

```swift
let firstUnreadIndex = messages.firstIndex(where: { !$0.isRead })
// ... mark all read ...
// Expose firstUnreadIndex for the view to scroll to
self.scrollToMessageIndex = firstUnreadIndex
```

Add `var scrollToMessageIndex: Int?` to the state variables.

- [ ] **Step 7: Build and fix any issues**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep "error:" | head -20`

Fix compile errors — likely from TaskChatView referencing old section structure or old sidebar row views.

- [ ] **Step 8: Commit**

```bash
git add Gus/ViewModels/TaskChatViewModel.swift
git commit -m "feat: rebuild TaskChatViewModel with 4-section sidebar and live status"
```

---

## Chunk 4: TaskChatView Overhaul & Pipeline Integration

### Task 11: TaskChatView — Timeline Renderer & Kill Toggle

**Files:**
- Modify: `Gus/Views/MainWindow/TaskChatView.swift`

- [ ] **Step 1: Read current TaskChatView to identify exact sections to change**

Read fully. Key areas:
- `showCouncil` state and the Picker toggle (lines 8, 209-217)
- The message list rendering (lines 256-270)
- The sidebar rendering (lines 51-165)

- [ ] **Step 2: Remove Chat/Council toggle and ChannelService dependency**

Delete the `@State private var showCouncil = false` declaration and the entire `Picker("View", ...)` block.

Also remove from `TaskChatView`:
- The `var channelService: ChannelService?` stored property (line 11)
- The `channelService: ChannelService? = nil` init parameter (line 18)
- The `self.channelService = channelService` assignment (line 24)
- The entire `CouncilChannelView` conditional block (lines ~243-251) that uses `channelService`

Then update `Gus/Views/MainWindow/MainWindowView.swift` — remove the `channelService:` argument from the `TaskChatView(...)` call (line 80).

- [ ] **Step 3: Replace message list with timeline renderer**

Replace the `LazyVStack` that iterates `viewModel.filteredMessages` with `ChatMessageView` with a new timeline renderer:

```swift
ScrollViewReader { proxy in
    ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(groupedForTimeline(viewModel.filteredMessages)) { message in
                // Council events are grouped — only render the decision message,
                // which pulls in its siblings via CouncilBlockView
                if message.resolvedEventType == .councilDecision ||
                   (message.councilSessionID == nil || ![.councilStart, .councilProposal, .councilCritique, .councilVote].contains(message.resolvedEventType)) {
                    TimelineEventView(
                        message: message,
                        allMessages: viewModel.filteredMessages,
                        onAnswer: { msg, answer in viewModel.answerQuestion(message: msg, answer: answer) },
                        onArtifactPreview: { path in selectedArtifactPath = path }
                    )
                    .id(message.id)
                }
            }
        }
        .padding()
    }
    .onChange(of: viewModel.scrollToMessageIndex) { _, index in
        if let index, index < viewModel.filteredMessages.count {
            withAnimation {
                proxy.scrollTo(viewModel.filteredMessages[index].id, anchor: .top)
            }
        }
    }
}
```

- [ ] **Step 4: Replace sidebar rows with TaskSidebarRowView**

In the sidebar section, replace the current row rendering with `TaskSidebarRowView(item:)`.

- [ ] **Step 5: Add "New Task" button at top of sidebar**

Add before the search bar:

```swift
Button {
    // Show inline text field for new task
    isCreatingTask = true
} label: {
    Label("New Task", systemImage: "plus")
}
.buttonStyle(.borderedProminent)
.controlSize(.small)
.padding(.horizontal, 12)

if isCreatingTask {
    HStack {
        TextField("What needs doing?", text: $newTaskTitle)
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                viewModel.createTaskAndOpenChat(title: newTaskTitle, project: nil)
                newTaskTitle = ""
                isCreatingTask = false
            }
        Button("Cancel") {
            isCreatingTask = false
            newTaskTitle = ""
        }
        .controlSize(.small)
    }
    .padding(.horizontal, 12)
}
```

Add state: `@State private var isCreatingTask = false` and `@State private var newTaskTitle = ""`

- [ ] **Step 6: Add "X new messages" pill**

Add a floating pill at the bottom of the scroll area that shows when there are unread messages below the fold:

```swift
if let count = viewModel.scrollToMessageIndex, count > 0 {
    Button("↓ \(viewModel.filteredMessages.count - count) new messages") {
        // Scroll to first unread
        if let index = viewModel.scrollToMessageIndex,
           index < viewModel.filteredMessages.count {
            proxy.scrollTo(viewModel.filteredMessages[index].id)
        }
    }
    .font(.system(size: 11, weight: .medium))
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(.ultraThinMaterial)
    .clipShape(Capsule())
}
```

- [ ] **Step 7: Build and iterate**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep "error:" | head -20`

Fix compile errors iteratively. Common issues: old `showCouncil` references, old sidebar item types, missing method signatures.

- [ ] **Step 8: Commit**

```bash
git add Gus/Views/MainWindow/TaskChatView.swift
git commit -m "feat: overhaul TaskChatView with timeline renderer and enriched sidebar"
```

---

### Task 12: AgentPipeline — Extended postMessage()

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift` (postMessage at ~line 1925)

- [ ] **Step 1: Extend postMessage() signature**

Replace the current `postMessage()` method with an extended version:

```swift
func postMessage(
    content: String,
    type: TaskMessageType = .text,
    timelineEvent: TimelineEventType? = nil,
    provider: LLMProvider? = nil,
    model: String? = nil,
    stepNumber: Int = 0,
    isDev: Bool = false,
    personality: AgentPersonality? = nil,
    councilSessionID: UUID? = nil,
    expandedContent: String = "",
    councilScore: Double = 0.0,
    councilRoundCount: Int = 0,
    artifactPaths: [String] = [],
    artifactType: String = "",
    artifactFileSize: Int64 = 0,
    parentMessageID: UUID? = nil
) {
    let safeContent = Self.truncate(content, limit: Self.maxMessageChars)
    let sender: MessageSender = (type == .plan || type == .verification) ? .system : .ai
    let msg = TaskMessage(taskID: taskID, content: safeContent, sender: sender, messageType: type)
    if let provider { msg.providerRaw = provider.rawValue }
    if let model { msg.modelRaw = model }
    msg.stepNumber = stepNumber
    msg.isDev = isDev
    msg.isRead = false  // Unread by default — marked read when user views chat

    // Timeline properties
    if let event = timelineEvent {
        msg.timelineEventTypeRaw = event.rawValue
        msg.isCollapsible = event.isCollapsibleByDefault
    }

    // Personality attribution
    if let p = personality {
        msg.personalityID = p.id
        msg.personalityName = p.name
        msg.personalityEmoji = personalityEmoji(for: p)
        msg.personalityCategory = p.category.rawValue
    }

    // Council metadata
    msg.councilSessionID = councilSessionID
    msg.expandedContent = Self.truncate(expandedContent, limit: 8000)
    msg.councilScore = councilScore
    msg.councilRoundCount = councilRoundCount

    // Artifact metadata
    if !artifactPaths.isEmpty {
        msg.artifactPathsData = (try? JSONEncoder().encode(artifactPaths)) ?? Data()
    }
    msg.artifactType = artifactType
    msg.artifactFileSize = artifactFileSize

    // Reply threading
    msg.parentMessageID = parentMessageID

    modelContext.insert(msg)
    try? modelContext.save()
    observer?.pipelineDidPostMessage(safeContent, type: type.rawValue, taskID: taskID)
}

/// Map personality to emoji based on category and built-in set.
private func personalityEmoji(for personality: AgentPersonality) -> String {
    switch personality.category {
    case .ideation: return "✍️"
    case .engineering: return "🏗️"
    case .research: return "🔬"
    case .strategy: return "📊"
    case .qualityControl: return "🔍"
    }
}
```

- [ ] **Step 2: Update existing postMessage() call sites to use timeline event types**

Search for all `postMessage(` calls in AgentPipeline.swift and update key ones:

- Phase transitions: add `timelineEvent: .phaseTransition`
- Step starts: add `timelineEvent: .stepStart, personality: effectivePersonality`
- Step completions: add `timelineEvent: .stepComplete, personality: effectivePersonality`
- Step failures: add `timelineEvent: .stepFailed`
- Errors: add `timelineEvent: .error`
- Questions: add `timelineEvent: .question`
- Artifact creation: add `timelineEvent: .artifact, artifactPaths: [...], artifactType: "...", artifactFileSize: ...`

This is a large find-and-replace effort. Search for every `postMessage(content:` call and add the appropriate `timelineEvent:` parameter.

- [ ] **Step 3: Add output path convention**

In the `executeSteps()` method, before the step loop, add output directory setup:

```swift
// Set up output directory: {projectFolder}/gus-output/{task-slug}/
let taskSlug = taskTitle.lowercased()
    .replacingOccurrences(of: " ", with: "-")
    .replacingOccurrences(of: "[^a-z0-9-]", with: "", options: .regularExpression)
var outputDir = "\(projectFolder)/gus-output/\(taskSlug)"
if FileManager.default.fileExists(atPath: outputDir) {
    outputDir += "-\(taskID.uuidString.prefix(6))"
}
try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
postMessage(content: "Output directory: \(outputDir)", timelineEvent: .phaseTransition)
```

Then pass `outputDir` to each step's working directory.

- [ ] **Step 4: Build and fix**

Run: `xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep "error:" | head -20`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/AgentPipeline.swift
git commit -m "feat: extend postMessage with timeline events, personality, artifacts, output paths"
```

---

### Task 13: CouncilOrchestrator — Drop ChannelService, Post TaskMessages

**Files:**
- Modify: `Gus/Services/CouncilOrchestrator.swift`
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Read CouncilOrchestrator init and all channelService references**

Read `Gus/Services/CouncilOrchestrator.swift` fully. Identify:
- The init signature (line ~24-28)
- All `channelService.post()` calls (7 total per explore agent)
- How `channelID` is used
- Whether `activeSession` stores a channel reference

- [ ] **Step 2: Replace init signature**

Change from:
```swift
init(registry: PersonalityRegistry, channelService: ChannelService, votingEngine: CouncilVotingEngine)
```
To:
```swift
init(registry: PersonalityRegistry, votingEngine: CouncilVotingEngine, modelContext: ModelContext)
```

Replace stored `channelService` property with `modelContext: ModelContext`.

- [ ] **Step 3: Replace all channelService.post() calls with TaskMessage inserts**

For each of the ~7 `channelService.post()` calls, replace with:

```swift
// Example for a proposal:
let msg = TaskMessage(taskID: session.taskID, content: proposal.output, sender: .ai)
msg.timelineEventTypeRaw = TimelineEventType.councilProposal.rawValue
msg.isCollapsible = true
msg.personalityID = personality.id
msg.personalityName = personality.name
msg.personalityEmoji = personalityEmoji(for: personality)
msg.personalityCategory = personality.category.rawValue
msg.councilSessionID = session.id
msg.expandedContent = fullProposalText  // full text for progressive depth
msg.providerRaw = result.provider
msg.modelRaw = result.model
modelContext.insert(msg)
try? modelContext.save()
```

Map each `ChannelMessageType` to the corresponding `TimelineEventType`:
- `.proposal` → `.councilProposal`
- `.critique` → `.councilCritique`
- `.vote` → `.councilVote`
- `.consensus` → `.councilDecision`
- `.status` → `.councilStart` or `.status`

- [ ] **Step 4: Post councilDecision at the end with score and round count**

After voting is complete and a winner is determined:

```swift
let decisionMsg = TaskMessage(taskID: session.taskID, content: "\(winnerName) won (\(String(format: "%.1f", winnerScore))/10)", sender: .system)
decisionMsg.timelineEventTypeRaw = TimelineEventType.councilDecision.rawValue
decisionMsg.personalityID = winnerID
decisionMsg.personalityName = winnerName
decisionMsg.personalityEmoji = personalityEmoji(for: winnerPersonality)
decisionMsg.personalityCategory = winnerPersonality.category.rawValue
decisionMsg.councilSessionID = session.id
decisionMsg.councilScore = winnerScore
decisionMsg.councilRoundCount = completedRounds
modelContext.insert(decisionMsg)
try? modelContext.save()
```

- [ ] **Step 5: Remove AgentChannel creation from startSession() and fix CouncilSession init**

The council no longer needs to create an `AgentChannel` entity. Remove the `AgentChannel` creation code from `startSession()`.

`CouncilSession` has `init(taskID: UUID, channelID: UUID)`. Since we no longer use channels, pass `UUID()` as a dummy channelID (the field stays for migration safety but is unused):

```swift
// Old:
let channel = AgentChannel(projectID: ..., sessionID: ..., name: ...)
modelContext.insert(channel)
let session = CouncilSession(taskID: taskID, channelID: channel.id)

// New:
let session = CouncilSession(taskID: taskID, channelID: UUID())  // channelID unused, kept for migration
```

Do NOT change `CouncilSession.swift`'s init — the `channelID` property stays to avoid a SwiftData migration issue. It just gets a throwaway UUID.

- [ ] **Step 6: Update GusApp.swift**

In `GusApp.swift` (lines ~128-139):
- Remove `let channelService = ChannelService()`
- Create a dedicated ModelContext for the council (matching existing patterns like `wbContext`, `vmContext`):
```swift
let councilContext = ModelContext(container)
```
- Update CouncilOrchestrator init:
```swift
let council = CouncilOrchestrator(registry: registry, votingEngine: votingEngine, modelContext: councilContext)
```
- Keep `AgentChannel.self` in the SwiftData schema array for migration safety — it just won't get new entries. Keep `AgentChannel.swift` file to avoid compile errors from the schema reference.

- [ ] **Step 7: Build and fix**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep "error:" | head -20`

Fix all compile errors from the ChannelService removal.

- [ ] **Step 8: Commit**

```bash
git add Gus/Services/CouncilOrchestrator.swift Gus/GusApp.swift
git commit -m "feat: migrate CouncilOrchestrator from ChannelService to TaskMessage timeline"
```

---

## Chunk 5: Cleanup & Verification

### Task 14: Delete Removed Files

**Files to delete:**
- `Gus/Views/MainWindow/CouncilChannelView.swift`
- `Gus/ViewModels/CouncilChannelViewModel.swift`
- `Gus/Views/TaskIntake/ActivityStreamView.swift`
- `Gus/Models/ActivityLogEntry.swift`
- `Gus/Models/ChannelMessage.swift`
- `Gus/Services/ChannelService.swift`
- `Gus/Models/AgentChannel.swift` — **KEEP this file**. `AgentChannel.self` is in the SwiftData schema array in `GusApp.swift`. Removing the file while keeping the schema ref causes a compile error. The model stays but gets no new entries.
- `Gus/Views/TaskIntake/QuestionFlowView.swift`
- `Gus/Views/TaskIntake/IntakeQuestionCard.swift`
- `Gus/Views/TaskIntake/IntakeProgressBar.swift`
- `Gus/Views/TaskIntake/AttachmentDropZone.swift`
- `Gus/Views/TaskIntake/ProjectPickerGrid.swift`
- `Gus/Views/TaskIntake/TaskSpecReviewCard.swift`

- [ ] **Step 1: Search for references to each file before deleting**

For each file, grep the codebase for imports or usage. Only delete if no remaining references (after the Task 13 changes).

```bash
for file in CouncilChannelView CouncilChannelViewModel ActivityStreamView ActivityLogEntry ChannelMessage ChannelService AgentChannel QuestionFlowView IntakeQuestionCard IntakeProgressBar AttachmentDropZone ProjectPickerGrid TaskSpecReviewCard; do
    echo "=== $file ==="
    grep -r "$file" Gus/ --include="*.swift" -l
done
```

- [ ] **Step 2: Fix remaining references**

For each file that still has references:
- If it's an import or type usage, update/remove it
- If it's critical logic, refactor to use the new timeline approach

- [ ] **Step 3: Delete the files**

```bash
git rm Gus/Views/MainWindow/CouncilChannelView.swift
git rm Gus/ViewModels/CouncilChannelViewModel.swift
git rm Gus/Views/TaskIntake/ActivityStreamView.swift
git rm Gus/Models/ActivityLogEntry.swift
git rm Gus/Models/ChannelMessage.swift
git rm Gus/Services/ChannelService.swift
# AgentChannel.swift is KEPT — required by SwiftData schema in GusApp.swift
git rm Gus/Views/TaskIntake/QuestionFlowView.swift
git rm Gus/Views/TaskIntake/IntakeQuestionCard.swift
git rm Gus/Views/TaskIntake/IntakeProgressBar.swift
git rm Gus/Views/TaskIntake/AttachmentDropZone.swift
git rm Gus/Views/TaskIntake/ProjectPickerGrid.swift
git rm Gus/Views/TaskIntake/TaskSpecReviewCard.swift
```

- [ ] **Step 4: Build to verify nothing is broken**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep "error:" | head -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git commit -m "chore: remove replaced files (CouncilChannel, ActivityStream, ChannelService, intake views)"
```

---

### Task 15: Final Build & Test Verification

- [ ] **Step 1: Full build**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | tail -5`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run all tests**

Run: `xcodebuild -project Gus.xcodeproj -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E "Test Suite|Passed|Failed|error:" | head -30`

Fix any test failures caused by:
- CouncilOrchestratorTests referencing old init with ChannelService
- Any tests referencing deleted models/views

- [ ] **Step 3: Fix failing tests and add behavioral tests for TaskMessage posting**

Update `CouncilOrchestratorTests` to use new init signature:
```swift
// Old:
let council = CouncilOrchestrator(registry: registry, channelService: channelService, votingEngine: engine)
// New:
let councilContext = ModelContext(container)
let council = CouncilOrchestrator(registry: registry, votingEngine: engine, modelContext: councilContext)
```

Add new behavioral tests verifying the council posts TaskMessages correctly:

```swift
func testCouncilPostsProposalTaskMessages() async throws {
    // After running a council session, verify TaskMessages were inserted
    // with correct timelineEventTypeRaw values
    let descriptor = FetchDescriptor<TaskMessage>(
        predicate: #Predicate { $0.timelineEventTypeRaw == "councilProposal" }
    )
    let proposals = try modelContext.fetch(descriptor)
    XCTAssertFalse(proposals.isEmpty, "Council should post proposal TaskMessages")

    // Verify personality attribution
    for proposal in proposals {
        XCTAssertFalse(proposal.personalityID.isEmpty, "Proposals must have personalityID")
        XCTAssertFalse(proposal.personalityName.isEmpty, "Proposals must have personalityName")
        XCTAssertNotNil(proposal.councilSessionID, "Proposals must have councilSessionID")
    }
}

func testCouncilPostsDecisionWithScore() async throws {
    let descriptor = FetchDescriptor<TaskMessage>(
        predicate: #Predicate { $0.timelineEventTypeRaw == "councilDecision" }
    )
    let decisions = try modelContext.fetch(descriptor)
    XCTAssertFalse(decisions.isEmpty, "Council should post a decision TaskMessage")

    if let decision = decisions.first {
        XCTAssertGreaterThan(decision.councilScore, 0.0, "Decision must have a score")
        XCTAssertGreaterThan(decision.councilRoundCount, 0, "Decision must have round count")
        XCTAssertNotNil(decision.councilSessionID, "Decision must have councilSessionID")
    }
}
```

- [ ] **Step 4: Run tests again to confirm all pass**

Run: `xcodebuild -project Gus.xcodeproj -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E "Test Suite|Passed|Failed" | head -20`
Expected: All tests pass

- [ ] **Step 5: Final commit**

```bash
git add -A
git commit -m "fix: update tests for unified timeline architecture"
```
