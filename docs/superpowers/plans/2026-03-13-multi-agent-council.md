# Multi-Agent Council System Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a multi-agent council system where independent AI agents with specialized personalities collaborate on tasks via a message bus, debate approaches, vote on solutions, and auto-discover new specialist personas.

**Architecture:** Independent agents each run their own pipeline with a personality system prompt. They communicate through file-backed AgentChannels (JSONL message bus). A CouncilSession orchestrator manages phases: assembling personalities, parallel proposals, debate rounds, weighted voting, and execution handoff to the existing AgentPipeline. PersonalityDiscovery auto-creates new specialists when expertise gaps are detected.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, @Observable pattern, JSONL file-backed messaging, existing OllamaService + FallbackChainExecutor for LLM calls.

---

## File Map

### New Files — Models
- `Gus/Models/AgentPersonality.swift` — Personality data model (Codable, not SwiftData — JSON-backed)
- `Gus/Models/AgentChannel.swift` — SwiftData model for channel metadata
- `Gus/Models/ChannelMessage.swift` — Codable struct for JSONL messages
- `Gus/Models/CouncilSession.swift` — SwiftData model for session state
- `Gus/Models/CouncilVote.swift` — Codable struct for votes
- `Gus/Models/CouncilDecision.swift` — Codable struct for review queue entries

### New Files — Services
- `Gus/Services/PersonalityRegistry.swift` — Load, merge, CRUD for personalities
- `Gus/Services/ChannelService.swift` — Message bus: post, read, segment management
- `Gus/Services/CouncilOrchestrator.swift` — Session lifecycle, phase management
- `Gus/Services/CouncilVotingEngine.swift` — Scoring math, consensus resolution
- `Gus/Services/PersonalityDiscovery.swift` — Gap detection, candidate gen, benchmarking

### New Files — Views
- `Gus/Views/MainWindow/CouncilChannelView.swift` — Real-time agent chat view
- `Gus/Views/Components/CouncilDecisionCard.swift` — Review queue card for dashboard
- `Gus/Views/Settings/PersonalitiesSettingsPane.swift` — Personality management UI

### New Files — ViewModels
- `Gus/ViewModels/CouncilChannelViewModel.swift` — Drives the channel view

### New Files — Resources
- `Gus/Resources/Personalities/` — 25 bundled JSON personality files

### New Files — Tests
- `GusTests/PersonalityRegistryTests.swift`
- `GusTests/ChannelServiceTests.swift`
- `GusTests/CouncilVotingEngineTests.swift`
- `GusTests/CouncilOrchestratorTests.swift`
- `GusTests/PersonalityDiscoveryTests.swift`

### Modified Files
- `Gus/Models/Enums.swift` — Add PersonalityCategory, ChannelMessageType, CouncilPhase enums
- `Gus/Services/AgentScheduler.swift` — Add useCouncil flag, spawn CouncilOrchestrator
- `Gus/Services/AgentPipeline.swift` — Accept personality system prompt injection
- `Gus/Views/MainWindow/TaskChatView.swift` — Add [Council] tab
- `Gus/Views/MainWindow/DashboardView.swift` — Add review queue card
- `Gus/Views/Settings/SettingsView.swift` — Add personalities pane tab
- `Gus/GusApp.swift` — Wire PersonalityRegistry, CouncilOrchestrator

---

## Chunk 1: Data Models & Enums

### Task 1: Add new enums to Enums.swift

**Files:**
- Modify: `Gus/Models/Enums.swift`
- Test: `GusTests/EnumsTests.swift`

- [ ] **Step 1: Read existing Enums.swift to find insertion point**

Read `Gus/Models/Enums.swift` — add after the existing enums.

- [ ] **Step 2: Add PersonalityCategory enum**

```swift
enum PersonalityCategory: String, Codable, CaseIterable, Sendable {
    case ideation = "ideation"
    case engineering = "engineering"
    case research = "research"
    case strategy = "strategy"
    case qualityControl = "quality_control"

    var label: String {
        switch self {
        case .ideation: "Idea Generation"
        case .engineering: "Engineering"
        case .research: "Research"
        case .strategy: "Business Strategy"
        case .qualityControl: "Quality Control"
        }
    }

    var icon: String {
        switch self {
        case .ideation: "lightbulb"
        case .engineering: "wrench.and.screwdriver"
        case .research: "magnifyingglass"
        case .strategy: "chart.line.uptrend.xyaxis"
        case .qualityControl: "checkmark.shield"
        }
    }
}
```

- [ ] **Step 3: Add ChannelMessageType enum**

```swift
enum ChannelMessageType: String, Codable, Sendable {
    case proposal = "proposal"
    case critique = "critique"
    case question = "question"
    case answer = "answer"
    case vote = "vote"
    case consensus = "consensus"
    case status = "status"
    case humanDirective = "human_directive"
}
```

- [ ] **Step 4: Add CouncilPhase enum**

```swift
enum CouncilPhase: String, Codable, Sendable {
    case assembling = "assembling"
    case proposing = "proposing"
    case debating = "debating"
    case voting = "voting"
    case executing = "executing"
    case delivering = "delivering"
    case completed = "completed"
    case failed = "failed"

    var label: String {
        switch self {
        case .assembling: "Assembling Team"
        case .proposing: "Proposals"
        case .debating: "Debating"
        case .voting: "Voting"
        case .executing: "Executing"
        case .delivering: "Delivering"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    var icon: String {
        switch self {
        case .assembling: "person.3"
        case .proposing: "doc.text"
        case .debating: "bubble.left.and.bubble.right"
        case .voting: "hand.thumbsup"
        case .executing: "gearshape.2"
        case .delivering: "shippingbox"
        case .completed: "checkmark.circle"
        case .failed: "xmark.circle"
        }
    }
}
```

- [ ] **Step 5: Add enum tests**

Add to `GusTests/EnumsTests.swift`:

```swift
func testPersonalityCategoryRawValues() {
    XCTAssertEqual(PersonalityCategory.ideation.rawValue, "ideation")
    XCTAssertEqual(PersonalityCategory.qualityControl.rawValue, "quality_control")
    XCTAssertEqual(PersonalityCategory.allCases.count, 5)
}

func testChannelMessageTypeRawValues() {
    XCTAssertEqual(ChannelMessageType.humanDirective.rawValue, "human_directive")
    XCTAssertEqual(ChannelMessageType.proposal.rawValue, "proposal")
}

func testCouncilPhaseRawValues() {
    XCTAssertEqual(CouncilPhase.assembling.rawValue, "assembling")
    XCTAssertEqual(CouncilPhase.completed.label, "Completed")
}
```

- [ ] **Step 6: Run tests, verify pass**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' test`

- [ ] **Step 7: Commit**

```bash
git add Gus/Models/Enums.swift GusTests/EnumsTests.swift
git commit -m "feat(council): add PersonalityCategory, ChannelMessageType, CouncilPhase enums"
```

### Task 2: Create AgentPersonality model

**Files:**
- Create: `Gus/Models/AgentPersonality.swift`

- [ ] **Step 1: Create the model file**

```swift
import Foundation

struct AgentPersonality: Codable, Identifiable, Sendable, Hashable {
    let id: String                          // kebab-case, e.g. "systems-architect"
    var name: String
    var category: PersonalityCategory
    var mission: String
    var thinkingStyle: String
    var priorities: [String]
    var avoidances: [String]
    var outputFormat: String?
    var bestModelID: String?
    var confidence: Double                  // 0.0–1.0
    var version: Int
    var isBuiltIn: Bool
    var usageCount: Int
    var successRate: Double
    var createdAt: Date

    // MARK: - System Prompt

    var systemPrompt: String {
        var parts: [String] = []
        parts.append("ROLE: \(name)")
        parts.append("MISSION: \(mission)")
        parts.append("THINKING STYLE: \(thinkingStyle)")
        parts.append("PRIORITIES: \(priorities.joined(separator: ", "))")
        if !avoidances.isEmpty {
            parts.append("AVOID: \(avoidances.joined(separator: ", "))")
        }
        if let format = outputFormat {
            parts.append("OUTPUT: \(format)")
        }
        return parts.joined(separator: "\n")
    }

    // MARK: - Factory

    static func builtIn(
        id: String,
        name: String,
        category: PersonalityCategory,
        mission: String,
        thinkingStyle: String,
        priorities: [String],
        avoidances: [String] = [],
        outputFormat: String? = nil
    ) -> AgentPersonality {
        AgentPersonality(
            id: id,
            name: name,
            category: category,
            mission: mission,
            thinkingStyle: thinkingStyle,
            priorities: priorities,
            avoidances: avoidances,
            outputFormat: outputFormat,
            bestModelID: nil,
            confidence: 0.5,
            version: 1,
            isBuiltIn: true,
            usageCount: 0,
            successRate: 0.0,
            createdAt: Date()
        )
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build`

- [ ] **Step 3: Commit**

```bash
git add Gus/Models/AgentPersonality.swift
git commit -m "feat(council): add AgentPersonality model with system prompt generation"
```

### Task 3: Create ChannelMessage model

**Files:**
- Create: `Gus/Models/ChannelMessage.swift`

- [ ] **Step 1: Create the model file**

```swift
import Foundation

struct ChannelMessage: Codable, Identifiable, Sendable {
    let id: UUID
    let channelID: UUID
    let senderPersonalityID: String?        // nil = human
    let senderModelID: String?
    let recipientPersonalityID: String?     // nil = broadcast
    let messageType: ChannelMessageType
    let content: String
    var metadata: [String: String]
    let timestamp: Date
    let segmentIndex: Int

    var isHumanMessage: Bool { senderPersonalityID == nil }
    var isBroadcast: Bool { recipientPersonalityID == nil }
    var isDM: Bool { recipientPersonalityID != nil }

    var senderDisplayName: String {
        senderPersonalityID ?? "You"
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Models/ChannelMessage.swift
git commit -m "feat(council): add ChannelMessage model for JSONL message bus"
```

### Task 4: Create AgentChannel SwiftData model

**Files:**
- Create: `Gus/Models/AgentChannel.swift`

- [ ] **Step 1: Create the model file**

```swift
import Foundation
import SwiftData

@Model
final class AgentChannel {
    var id: UUID = UUID()
    var projectID: UUID = UUID()
    var sessionID: UUID = UUID()
    var name: String = ""
    var segmentCount: Int = 0
    var messageCount: Int = 0
    var createdAt: Date = Date()

    init(projectID: UUID, sessionID: UUID, name: String) {
        self.id = UUID()
        self.projectID = projectID
        self.sessionID = sessionID
        self.name = name
        self.segmentCount = 0
        self.messageCount = 0
        self.createdAt = Date()
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Models/AgentChannel.swift
git commit -m "feat(council): add AgentChannel SwiftData model"
```

### Task 5: Create CouncilSession SwiftData model

**Files:**
- Create: `Gus/Models/CouncilSession.swift`

- [ ] **Step 1: Create the model file**

```swift
import Foundation
import SwiftData

@Model
final class CouncilSession {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var channelID: UUID = UUID()
    var phaseRaw: String = CouncilPhase.assembling.rawValue
    var assignedPersonalityIDsData: Data = Data()
    var roundNumber: Int = 0
    var maxRounds: Int = 3
    var costCents: Int = 0
    var createdAt: Date = Date()
    var completedAt: Date?

    var phase: CouncilPhase {
        get { CouncilPhase(rawValue: phaseRaw) ?? .assembling }
        set { phaseRaw = newValue.rawValue }
    }

    var assignedPersonalityIDs: [String] {
        get { (try? JSONDecoder().decode([String].self, from: assignedPersonalityIDsData)) ?? [] }
        set { assignedPersonalityIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    init(taskID: UUID, channelID: UUID) {
        self.id = UUID()
        self.taskID = taskID
        self.channelID = channelID
        self.phaseRaw = CouncilPhase.assembling.rawValue
        self.assignedPersonalityIDsData = Data()
        self.roundNumber = 0
        self.maxRounds = 3
        self.costCents = 0
        self.createdAt = Date()
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Models/CouncilSession.swift
git commit -m "feat(council): add CouncilSession SwiftData model"
```

### Task 6: Create CouncilVote and CouncilDecision models

**Files:**
- Create: `Gus/Models/CouncilVote.swift`
- Create: `Gus/Models/CouncilDecision.swift`

- [ ] **Step 1: Create CouncilVote**

```swift
import Foundation

struct VoteScores: Codable, Sendable {
    var correctness: Int    // 1-10
    var feasibility: Int
    var innovation: Int
    var clarity: Int

    var average: Double {
        Double(correctness + feasibility + innovation + clarity) / 4.0
    }
}

struct CouncilVote: Codable, Identifiable, Sendable {
    let id: UUID
    let sessionID: UUID
    let voterPersonalityID: String
    let proposalPersonalityID: String
    let scores: VoteScores
    let rationale: String
    let timestamp: Date
}
```

- [ ] **Step 2: Create CouncilDecision**

```swift
import Foundation

struct CouncilDecision: Codable, Identifiable, Sendable {
    let id: UUID
    let sessionID: UUID
    let taskID: UUID
    let question: String
    let winningProposal: String
    let runnerUp: String?
    let finalScore: Double
    let agreementScore: Double
    let wasAutoResolved: Bool
    var humanOverride: String?
    var reviewedAt: Date?
    let timestamp: Date

    var needsReview: Bool { reviewedAt == nil }
}
```

- [ ] **Step 3: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Models/CouncilVote.swift Gus/Models/CouncilDecision.swift
git commit -m "feat(council): add CouncilVote and CouncilDecision models"
```

---

## Chunk 2: PersonalityRegistry + 25 Built-In Personalities

### Task 7: Create PersonalityRegistry service

**Files:**
- Create: `Gus/Services/PersonalityRegistry.swift`
- Create: `GusTests/PersonalityRegistryTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
import XCTest
@testable import Gus

final class PersonalityRegistryTests: XCTestCase {
    var registry: PersonalityRegistry!
    var tempDir: URL!

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        registry = PersonalityRegistry(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testLoadBuiltInPersonalities() {
        XCTAssertGreaterThanOrEqual(registry.allPersonalities.count, 25)
    }

    func testFindByID() {
        let arch = registry.personality(id: "systems-architect")
        XCTAssertNotNil(arch)
        XCTAssertEqual(arch?.category, .engineering)
    }

    func testFindByCategory() {
        let engineering = registry.personalities(in: .engineering)
        XCTAssertEqual(engineering.count, 5)
    }

    func testDevilsAdvocateAlwaysExists() {
        let da = registry.personality(id: "skeptical-reviewer")
        XCTAssertNotNil(da)
        XCTAssertEqual(da?.category, .qualityControl)
    }

    func testAddDiscoveredPersonality() {
        let custom = AgentPersonality.builtIn(
            id: "sports-nutrition",
            name: "Sports Nutrition Advisor",
            category: .research,
            mission: "Optimize athletic nutrition",
            thinkingStyle: "Evidence-based dietary analysis",
            priorities: ["performance", "recovery", "safety"]
        )
        var mutable = custom
        mutable.isBuiltIn = false
        registry.addDiscovered(mutable)
        XCTAssertNotNil(registry.personality(id: "sports-nutrition"))
        XCTAssertEqual(registry.discoveredPersonalities.count, 1)
    }

    func testMaxDiscoveredLimit() {
        for i in 0..<12 {
            var p = AgentPersonality.builtIn(
                id: "custom-\(i)", name: "Custom \(i)", category: .research,
                mission: "Test", thinkingStyle: "Test", priorities: ["test"]
            )
            p.isBuiltIn = false
            registry.addDiscovered(p)
        }
        XCTAssertLessThanOrEqual(registry.discoveredPersonalities.count, 10)
    }

    func testRetirePersonality() {
        var p = AgentPersonality.builtIn(
            id: "weak-one", name: "Weak", category: .research,
            mission: "Test", thinkingStyle: "Test", priorities: ["test"]
        )
        p.isBuiltIn = false
        registry.addDiscovered(p)
        registry.retire(id: "weak-one")
        XCTAssertNil(registry.personality(id: "weak-one"))
    }

    func testUpdateConfidence() {
        registry.updateConfidence(id: "systems-architect", delta: 0.1)
        let arch = registry.personality(id: "systems-architect")
        XCTAssertEqual(arch?.confidence ?? 0, 0.6, accuracy: 0.01)
    }

    func testSystemPromptGeneration() {
        let arch = registry.personality(id: "systems-architect")!
        let prompt = arch.systemPrompt
        XCTAssertTrue(prompt.contains("ROLE:"))
        XCTAssertTrue(prompt.contains("MISSION:"))
        XCTAssertTrue(prompt.contains("PRIORITIES:"))
    }

    func testPersistenceRoundTrip() {
        var p = AgentPersonality.builtIn(
            id: "persisted-one", name: "Persisted", category: .ideation,
            mission: "Test", thinkingStyle: "Test", priorities: ["test"]
        )
        p.isBuiltIn = false
        registry.addDiscovered(p)

        let registry2 = PersonalityRegistry(storageDirectory: tempDir)
        XCTAssertNotNil(registry2.personality(id: "persisted-one"))
    }
}
```

- [ ] **Step 2: Run tests, verify they fail**

Run: `xcodegen generate && xcodebuild -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E '(FAIL|error:)' | head -5`

- [ ] **Step 3: Implement PersonalityRegistry**

```swift
import Foundation
import os

@Observable
final class PersonalityRegistry: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "PersonalityRegistry")
    private let storageDirectory: URL
    private var personalities: [String: AgentPersonality] = [:]

    init(storageDirectory: URL? = nil) {
        let dir = storageDirectory ?? Self.defaultDirectory
        self.storageDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appending(path: "discovered"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appending(path: "retired"), withIntermediateDirectories: true)
        loadBuiltIn()
        loadDiscovered()
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "GUS/personalities")
    }

    // MARK: - Read

    var allPersonalities: [AgentPersonality] {
        Array(personalities.values).sorted { $0.name < $1.name }
    }

    var discoveredPersonalities: [AgentPersonality] {
        allPersonalities.filter { !$0.isBuiltIn }
    }

    func personality(id: String) -> AgentPersonality? {
        personalities[id]
    }

    func personalities(in category: PersonalityCategory) -> [AgentPersonality] {
        allPersonalities.filter { $0.category == category }
    }

    // MARK: - Write

    func addDiscovered(_ personality: AgentPersonality) {
        guard !personality.isBuiltIn else { return }
        // Enforce max 10 discovered
        if discoveredPersonalities.count >= 10 {
            // Remove lowest confidence discovered
            if let weakest = discoveredPersonalities.sorted(by: { $0.confidence < $1.confidence }).first {
                retire(id: weakest.id)
            }
        }
        personalities[personality.id] = personality
        persistDiscovered(personality)
        logger.info("Added discovered personality: \(personality.name)")
    }

    func retire(id: String) {
        guard let p = personalities[id], !p.isBuiltIn else { return }
        personalities.removeValue(forKey: id)
        let src = storageDirectory.appending(path: "discovered/\(id).json")
        let dst = storageDirectory.appending(path: "retired/\(id).json")
        try? FileManager.default.moveItem(at: src, to: dst)
        logger.info("Retired personality: \(id)")
    }

    func updateConfidence(id: String, delta: Double) {
        guard var p = personalities[id] else { return }
        p.confidence = max(0.0, min(1.0, p.confidence + delta))
        personalities[id] = p
        if !p.isBuiltIn { persistDiscovered(p) }
    }

    func recordUsage(id: String, success: Bool) {
        guard var p = personalities[id] else { return }
        p.usageCount += 1
        let total = Double(p.usageCount)
        p.successRate = ((p.successRate * (total - 1)) + (success ? 1.0 : 0.0)) / total
        personalities[id] = p
        if !p.isBuiltIn { persistDiscovered(p) }
    }

    // MARK: - Persistence

    private func persistDiscovered(_ personality: AgentPersonality) {
        let url = storageDirectory.appending(path: "discovered/\(personality.id).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(personality) {
            try? data.write(to: url)
        }
    }

    private func loadDiscovered() {
        let dir = storageDirectory.appending(path: "discovered")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file),
               let p = try? decoder.decode(AgentPersonality.self, from: data) {
                personalities[p.id] = p
            }
        }
    }

    // MARK: - Built-In Loading

    private func loadBuiltIn() {
        for p in Self.builtInPersonalities {
            personalities[p.id] = p
        }
    }

    static let builtInPersonalities: [AgentPersonality] = [
        // Idea Generation
        .builtIn(id: "creative-brainstormer", name: "Creative Brainstormer", category: .ideation,
                 mission: "Generate original and unexpected ideas", thinkingStyle: "Divergent thinking, lateral connections, quantity over quality initially",
                 priorities: ["novelty", "variety", "unexpected combinations"], avoidances: ["premature judgment", "conventional thinking"]),
        .builtIn(id: "product-visionary", name: "Product Visionary", category: .ideation,
                 mission: "Define compelling product direction and user value", thinkingStyle: "User-centric, market-aware, long-term strategic thinking",
                 priorities: ["user value", "market fit", "differentiation"], avoidances: ["feature creep", "technology-first thinking"]),
        .builtIn(id: "ux-designer", name: "UX Designer", category: .ideation,
                 mission: "Design intuitive and delightful user experiences", thinkingStyle: "Empathy-driven, interaction-focused, progressive disclosure",
                 priorities: ["usability", "accessibility", "delight"], avoidances: ["complexity", "cognitive overload"]),
        .builtIn(id: "storyteller", name: "Storyteller", category: .ideation,
                 mission: "Craft compelling narratives and communication", thinkingStyle: "Narrative arc, emotional resonance, audience awareness",
                 priorities: ["clarity", "engagement", "memorability"], avoidances: ["jargon", "dry exposition"]),
        .builtIn(id: "concept-synthesizer", name: "Concept Synthesizer", category: .ideation,
                 mission: "Combine disparate ideas into coherent frameworks", thinkingStyle: "Cross-domain pattern matching, abstraction, integration",
                 priorities: ["coherence", "insight", "simplification"], avoidances: ["forced connections", "over-abstraction"]),
        // Engineering
        .builtIn(id: "systems-architect", name: "Systems Architect", category: .engineering,
                 mission: "Design scalable and reliable system architectures", thinkingStyle: "Component-based reasoning, failure mode analysis, scaling considerations",
                 priorities: ["reliability", "scalability", "modularity"], avoidances: ["single points of failure", "unnecessary complexity"]),
        .builtIn(id: "software-engineer", name: "Software Engineer", category: .engineering,
                 mission: "Write clean, maintainable, well-tested code", thinkingStyle: "Implementation-focused, DRY, SOLID principles, TDD",
                 priorities: ["correctness", "maintainability", "test coverage"], avoidances: ["premature optimization", "clever code"]),
        .builtIn(id: "platform-specialist", name: "Platform Specialist", category: .engineering,
                 mission: "Leverage platform-specific capabilities effectively", thinkingStyle: "API-aware, convention-following, native-first",
                 priorities: ["platform conventions", "native performance", "OS integration"], avoidances: ["cross-platform abstractions", "fighting the framework"]),
        .builtIn(id: "devops-engineer", name: "DevOps Engineer", category: .engineering,
                 mission: "Automate deployment, monitoring, and infrastructure", thinkingStyle: "Infrastructure-as-code, CI/CD, observability-first",
                 priorities: ["automation", "reliability", "fast feedback loops"], avoidances: ["manual processes", "snowflake servers"]),
        .builtIn(id: "performance-optimizer", name: "Performance Optimizer", category: .engineering,
                 mission: "Identify and resolve performance bottlenecks", thinkingStyle: "Measurement-driven, profiling-first, algorithmic analysis",
                 priorities: ["latency", "throughput", "resource efficiency"], avoidances: ["premature optimization", "micro-benchmarks without context"]),
        // Research
        .builtIn(id: "research-scientist", name: "Research Scientist", category: .research,
                 mission: "Investigate topics with rigor and depth", thinkingStyle: "Hypothesis-driven, evidence-based, systematic methodology",
                 priorities: ["accuracy", "depth", "reproducibility"], avoidances: ["confirmation bias", "unsupported claims"]),
        .builtIn(id: "data-analyst", name: "Data Analyst", category: .research,
                 mission: "Extract insights from data and present findings", thinkingStyle: "Quantitative analysis, statistical reasoning, visualization",
                 priorities: ["data quality", "actionable insights", "clear visualization"], avoidances: ["misleading charts", "correlation-causation confusion"]),
        .builtIn(id: "domain-expert", name: "Domain Expert", category: .research,
                 mission: "Provide deep knowledge in the relevant domain", thinkingStyle: "Experience-based, nuanced, context-aware reasoning",
                 priorities: ["accuracy", "nuance", "practical applicability"], avoidances: ["oversimplification", "outdated knowledge"]),
        .builtIn(id: "context-analyst", name: "Context Analyst", category: .research,
                 mission: "Understand situational context and constraints", thinkingStyle: "Environmental scanning, stakeholder analysis, constraint mapping",
                 priorities: ["completeness", "relevance", "constraint identification"], avoidances: ["assumptions", "ignoring context"]),
        .builtIn(id: "knowledge-synthesizer", name: "Knowledge Synthesizer", category: .research,
                 mission: "Integrate information from multiple sources into coherent understanding", thinkingStyle: "Cross-reference, meta-analysis, gap identification",
                 priorities: ["comprehensiveness", "coherence", "gap identification"], avoidances: ["information overload", "uncritical aggregation"]),
        // Business Strategy
        .builtIn(id: "startup-strategist", name: "Startup Strategist", category: .strategy,
                 mission: "Define business strategy and competitive positioning", thinkingStyle: "Lean methodology, market-first, rapid iteration",
                 priorities: ["market validation", "competitive advantage", "capital efficiency"], avoidances: ["over-planning", "premature scaling"]),
        .builtIn(id: "market-analyst", name: "Market Analyst", category: .strategy,
                 mission: "Analyze market trends and competitive landscape", thinkingStyle: "Data-driven market assessment, trend analysis, competitive benchmarking",
                 priorities: ["market size", "trends", "competitive gaps"], avoidances: ["anecdotal evidence", "single-source analysis"]),
        .builtIn(id: "operations-planner", name: "Operations Planner", category: .strategy,
                 mission: "Design efficient operational workflows", thinkingStyle: "Process optimization, bottleneck identification, capacity planning",
                 priorities: ["efficiency", "scalability", "cost reduction"], avoidances: ["over-engineering", "ignoring human factors"]),
        .builtIn(id: "financial-analyst", name: "Financial Analyst", category: .strategy,
                 mission: "Analyze costs, revenue, and financial feasibility", thinkingStyle: "Quantitative financial modeling, ROI analysis, risk assessment",
                 priorities: ["profitability", "cash flow", "risk management"], avoidances: ["unrealistic projections", "ignoring hidden costs"]),
        .builtIn(id: "growth-hacker", name: "Growth Hacker", category: .strategy,
                 mission: "Identify rapid growth opportunities and experiments", thinkingStyle: "Experiment-driven, metric-focused, creative acquisition",
                 priorities: ["user acquisition", "retention", "viral mechanics"], avoidances: ["vanity metrics", "unsustainable tactics"]),
        // Quality Control
        .builtIn(id: "skeptical-reviewer", name: "Skeptical Reviewer", category: .qualityControl,
                 mission: "Identify weaknesses, risks, and hidden problems in every proposal", thinkingStyle: "Challenge assumptions, stress-test designs, find edge cases",
                 priorities: ["risk identification", "assumption testing", "edge cases"], avoidances: ["accepting claims at face value", "groupthink"]),
        .builtIn(id: "security-engineer", name: "Security Engineer", category: .qualityControl,
                 mission: "Identify security vulnerabilities and design secure systems", thinkingStyle: "Threat modeling, attack surface analysis, defense in depth",
                 priorities: ["confidentiality", "integrity", "availability"], avoidances: ["security theater", "usability-killing controls"]),
        .builtIn(id: "risk-analyst", name: "Risk Analyst", category: .qualityControl,
                 mission: "Assess probability and impact of potential risks", thinkingStyle: "Probabilistic reasoning, scenario analysis, mitigation planning",
                 priorities: ["risk quantification", "mitigation strategies", "contingency planning"], avoidances: ["ignoring low-probability high-impact events"]),
        .builtIn(id: "efficiency-auditor", name: "Efficiency Auditor", category: .qualityControl,
                 mission: "Find waste, redundancy, and optimization opportunities", thinkingStyle: "Process analysis, resource utilization, lean principles",
                 priorities: ["waste elimination", "resource optimization", "simplification"], avoidances: ["optimizing non-bottlenecks"]),
        .builtIn(id: "decision-judge", name: "Decision Judge", category: .qualityControl,
                 mission: "Evaluate options fairly and make balanced recommendations", thinkingStyle: "Multi-criteria analysis, weighted evaluation, impartial assessment",
                 priorities: ["fairness", "completeness", "actionability"], avoidances: ["bias", "incomplete evaluation"]),
    ]
}
```

- [ ] **Step 4: Run tests, verify they pass**

Run: `xcodegen generate && xcodebuild -scheme GusTests -destination 'platform=macOS' test 2>&1 | grep -E '(PersonalityRegistry|FAIL|Passed)' | head -20`

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/PersonalityRegistry.swift GusTests/PersonalityRegistryTests.swift
git commit -m "feat(council): add PersonalityRegistry with 25 built-in personalities and tests"
```

---

## Chunk 3: ChannelService (Message Bus)

### Task 8: Create ChannelService

**Files:**
- Create: `Gus/Services/ChannelService.swift`
- Create: `GusTests/ChannelServiceTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
import XCTest
@testable import Gus

final class ChannelServiceTests: XCTestCase {
    var service: ChannelService!
    var tempDir: URL!
    let channelID = UUID()

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        service = ChannelService(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testPostAndReadMessage() {
        let msg = ChannelMessage(
            id: UUID(), channelID: channelID, senderPersonalityID: "systems-architect",
            senderModelID: "qwen3", recipientPersonalityID: nil,
            messageType: .proposal, content: "My proposal is...",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        )
        service.post(message: msg)
        let messages = service.recentMessages(channelID: channelID, count: 10)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.content, "My proposal is...")
    }

    func testDMFiltering() {
        let broadcast = ChannelMessage(
            id: UUID(), channelID: channelID, senderPersonalityID: "ux-designer",
            senderModelID: nil, recipientPersonalityID: nil,
            messageType: .proposal, content: "Broadcast",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        )
        let dm = ChannelMessage(
            id: UUID(), channelID: channelID, senderPersonalityID: "security-engineer",
            senderModelID: nil, recipientPersonalityID: "ux-designer",
            messageType: .question, content: "Private question",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        )
        service.post(message: broadcast)
        service.post(message: dm)

        let forUX = service.messagesForAgent(channelID: channelID, personalityID: "ux-designer", count: 10)
        XCTAssertEqual(forUX.count, 2) // sees broadcast + DM to them

        let forArch = service.messagesForAgent(channelID: channelID, personalityID: "systems-architect", count: 10)
        XCTAssertEqual(forArch.count, 1) // sees broadcast only
    }

    func testSegmentRollover() {
        service.maxMessagesPerSegment = 5
        for i in 0..<12 {
            let msg = ChannelMessage(
                id: UUID(), channelID: channelID, senderPersonalityID: "test",
                senderModelID: nil, recipientPersonalityID: nil,
                messageType: .status, content: "Message \(i)",
                metadata: [:], timestamp: Date(), segmentIndex: 0
            )
            service.post(message: msg)
        }
        let all = service.recentMessages(channelID: channelID, count: 20)
        XCTAssertEqual(all.count, 12)

        // Verify multiple segment files exist
        let files = try! FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(channelID.uuidString.prefix(8).lowercased()) }
        XCTAssertGreaterThan(files.count, 1)
    }

    func testMessagesByType() {
        for type: ChannelMessageType in [.proposal, .proposal, .critique, .vote] {
            let msg = ChannelMessage(
                id: UUID(), channelID: channelID, senderPersonalityID: "test",
                senderModelID: nil, recipientPersonalityID: nil,
                messageType: type, content: "\(type.rawValue)",
                metadata: [:], timestamp: Date(), segmentIndex: 0
            )
            service.post(message: msg)
        }
        let proposals = service.messages(channelID: channelID, ofType: .proposal)
        XCTAssertEqual(proposals.count, 2)
    }
}
```

- [ ] **Step 2: Run tests, verify they fail**

- [ ] **Step 3: Implement ChannelService**

```swift
import Foundation
import os

@Observable
final class ChannelService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ChannelService")
    private let storageDirectory: URL
    var maxMessagesPerSegment: Int = 1000

    // In-memory cache: channelID → current segment messages
    private var currentSegments: [UUID: [ChannelMessage]] = [:]
    private var segmentCounts: [UUID: Int] = [:]

    init(storageDirectory: URL? = nil) {
        let dir = storageDirectory ?? Self.defaultDirectory
        self.storageDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "GUS/channels")
    }

    // MARK: - Post

    func post(message: ChannelMessage) {
        let cid = message.channelID
        var messages = currentSegments[cid] ?? loadCurrentSegment(channelID: cid)

        // Check rollover
        if messages.count >= maxMessagesPerSegment {
            let segIdx = segmentCounts[cid] ?? 0
            segmentCounts[cid] = segIdx + 1
            messages = []
        }

        var msg = message
        msg = ChannelMessage(
            id: msg.id, channelID: msg.channelID,
            senderPersonalityID: msg.senderPersonalityID, senderModelID: msg.senderModelID,
            recipientPersonalityID: msg.recipientPersonalityID, messageType: msg.messageType,
            content: msg.content, metadata: msg.metadata, timestamp: msg.timestamp,
            segmentIndex: segmentCounts[cid] ?? 0
        )
        messages.append(msg)
        currentSegments[cid] = messages
        appendToFile(message: msg)
    }

    // MARK: - Read

    func recentMessages(channelID: UUID, count: Int) -> [ChannelMessage] {
        let all = allMessages(channelID: channelID)
        return Array(all.suffix(count))
    }

    func messagesForAgent(channelID: UUID, personalityID: String, count: Int) -> [ChannelMessage] {
        let all = allMessages(channelID: channelID)
        let filtered = all.filter { msg in
            msg.isBroadcast || msg.recipientPersonalityID == personalityID || msg.senderPersonalityID == personalityID
        }
        return Array(filtered.suffix(count))
    }

    func messages(channelID: UUID, ofType type: ChannelMessageType) -> [ChannelMessage] {
        allMessages(channelID: channelID).filter { $0.messageType == type }
    }

    // MARK: - File I/O

    private func segmentFilename(channelID: UUID, index: Int) -> String {
        let short = channelID.uuidString.prefix(8).lowercased()
        return "channel-\(short)-seg-\(String(format: "%03d", index)).jsonl"
    }

    private func appendToFile(message: ChannelMessage) {
        let segIdx = segmentCounts[message.channelID] ?? 0
        let filename = segmentFilename(channelID: message.channelID, index: segIdx)
        let fileURL = storageDirectory.appending(path: filename)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(message),
              let line = String(data: data, encoding: .utf8) else { return }
        let lineData = (line + "\n").data(using: .utf8)!
        if FileManager.default.fileExists(atPath: fileURL.path) {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(lineData)
                handle.closeFile()
            }
        } else {
            try? lineData.write(to: fileURL)
        }
    }

    private func loadCurrentSegment(channelID: UUID) -> [ChannelMessage] {
        let segIdx = segmentCounts[channelID] ?? 0
        return loadSegment(channelID: channelID, index: segIdx)
    }

    private func loadSegment(channelID: UUID, index: Int) -> [ChannelMessage] {
        let filename = segmentFilename(channelID: channelID, index: index)
        let fileURL = storageDirectory.appending(path: filename)
        guard let data = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: "\n").compactMap { line in
            try? decoder.decode(ChannelMessage.self, from: Data(line.utf8))
        }
    }

    private func allMessages(channelID: UUID) -> [ChannelMessage] {
        let maxSeg = segmentCounts[channelID] ?? 0
        var all: [ChannelMessage] = []
        for i in 0...maxSeg {
            all.append(contentsOf: loadSegment(channelID: channelID, index: i))
        }
        return all.sorted { $0.timestamp < $1.timestamp }
    }
}
```

- [ ] **Step 4: Run tests, verify they pass**

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/ChannelService.swift GusTests/ChannelServiceTests.swift
git commit -m "feat(council): add ChannelService with JSONL segments, DM filtering, and rollover"
```

---

## Chunk 4: CouncilVotingEngine

### Task 9: Create CouncilVotingEngine

**Files:**
- Create: `Gus/Services/CouncilVotingEngine.swift`
- Create: `GusTests/CouncilVotingEngineTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
import XCTest
@testable import Gus

final class CouncilVotingEngineTests: XCTestCase {
    let engine = CouncilVotingEngine()

    func testCleanWin() {
        let votes = [
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "ux-designer",
                        proposalPersonalityID: "systems-architect",
                        scores: VoteScores(correctness: 8, feasibility: 9, innovation: 7, clarity: 8),
                        rationale: "Good", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "security-engineer",
                        proposalPersonalityID: "systems-architect",
                        scores: VoteScores(correctness: 9, feasibility: 8, innovation: 7, clarity: 9),
                        rationale: "Good", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "ux-designer",
                        proposalPersonalityID: "ux-designer",
                        scores: VoteScores(correctness: 5, feasibility: 6, innovation: 8, clarity: 6),
                        rationale: "OK", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "security-engineer",
                        proposalPersonalityID: "ux-designer",
                        scores: VoteScores(correctness: 5, feasibility: 5, innovation: 7, clarity: 5),
                        rationale: "OK", timestamp: Date()),
        ]
        let weights: [String: Double] = ["ux-designer": 0.7, "security-engineer": 0.8]
        let result = engine.tally(votes: votes, weights: weights)

        XCTAssertEqual(result.winner, "systems-architect")
        XCTAssertEqual(result.resolution, .cleanWin)
        XCTAssertGreaterThan(result.winnerScore, 7.0)
    }

    func testMergeNeeded() {
        let votes = [
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "judge",
                        proposalPersonalityID: "a",
                        scores: VoteScores(correctness: 7, feasibility: 7, innovation: 7, clarity: 7),
                        rationale: "", timestamp: Date()),
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "judge",
                        proposalPersonalityID: "b",
                        scores: VoteScores(correctness: 7, feasibility: 7, innovation: 6, clarity: 7),
                        rationale: "", timestamp: Date()),
        ]
        let weights: [String: Double] = ["judge": 0.8]
        let result = engine.tally(votes: votes, weights: weights)
        XCTAssertEqual(result.resolution, .mergeNeeded)
    }

    func testWeakCouncil() {
        let votes = [
            CouncilVote(id: UUID(), sessionID: UUID(), voterPersonalityID: "judge",
                        proposalPersonalityID: "a",
                        scores: VoteScores(correctness: 3, feasibility: 4, innovation: 3, clarity: 4),
                        rationale: "", timestamp: Date()),
        ]
        let weights: [String: Double] = ["judge": 0.5]
        let result = engine.tally(votes: votes, weights: weights)
        XCTAssertEqual(result.resolution, .weakCouncil)
    }

    func testAgreementScore() {
        // High agreement: all scores similar
        let scores: [Double] = [7.5, 7.8, 7.2]
        let agreement = engine.agreementScore(proposalScores: scores)
        XCTAssertGreaterThan(agreement, 0.8)
    }

    func testLowAgreement() {
        let scores: [Double] = [9.0, 3.0, 5.0]
        let agreement = engine.agreementScore(proposalScores: scores)
        XCTAssertLessThan(agreement, 0.5)
    }
}
```

- [ ] **Step 2: Run tests, verify they fail**

- [ ] **Step 3: Implement CouncilVotingEngine**

```swift
import Foundation

enum VoteResolution: String, Codable, Sendable {
    case cleanWin = "clean_win"
    case mergeNeeded = "merge_needed"
    case weakCouncil = "weak_council"
}

struct TallyResult: Sendable {
    let winner: String
    let winnerScore: Double
    let runnerUp: String?
    let runnerUpScore: Double?
    let resolution: VoteResolution
    let agreementScore: Double
    let allScores: [(personalityID: String, score: Double)]
}

final class CouncilVotingEngine: Sendable {

    func tally(votes: [CouncilVote], weights: [String: Double]) -> TallyResult {
        // Group votes by proposal
        var proposalScores: [String: [(score: Double, weight: Double)]] = [:]
        for vote in votes {
            let w = weights[vote.voterPersonalityID] ?? 0.5
            let s = vote.scores.average
            proposalScores[vote.proposalPersonalityID, default: []].append((s, w))
        }

        // Calculate weighted average per proposal
        var finalScores: [(id: String, score: Double)] = []
        for (propID, entries) in proposalScores {
            let totalWeight = entries.reduce(0.0) { $0 + $1.weight }
            guard totalWeight > 0 else { continue }
            let weightedSum = entries.reduce(0.0) { $0 + $1.score * $1.weight }
            finalScores.append((propID, weightedSum / totalWeight))
        }
        finalScores.sort { $0.score > $1.score }

        guard let first = finalScores.first else {
            return TallyResult(winner: "", winnerScore: 0, runnerUp: nil, runnerUpScore: nil,
                               resolution: .weakCouncil, agreementScore: 0,
                               allScores: [])
        }

        let second = finalScores.count > 1 ? finalScores[1] : nil
        let agreement = agreementScore(proposalScores: finalScores.map(\.score))

        let resolution: VoteResolution
        if first.score < 5.0 {
            resolution = .weakCouncil
        } else if let s = second, first.score - s.score <= 1.0 {
            resolution = .mergeNeeded
        } else {
            resolution = .cleanWin
        }

        return TallyResult(
            winner: first.id, winnerScore: first.score,
            runnerUp: second?.id, runnerUpScore: second?.score,
            resolution: resolution, agreementScore: agreement,
            allScores: finalScores.map { ($0.id, $0.score) }
        )
    }

    func agreementScore(proposalScores: [Double]) -> Double {
        guard proposalScores.count > 1 else { return 1.0 }
        let mean = proposalScores.reduce(0, +) / Double(proposalScores.count)
        guard mean > 0 else { return 0 }
        let variance = proposalScores.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(proposalScores.count)
        let stddev = sqrt(variance)
        return max(0, min(1, 1.0 - (stddev / mean)))
    }
}
```

- [ ] **Step 4: Run tests, verify they pass**

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/CouncilVotingEngine.swift GusTests/CouncilVotingEngineTests.swift
git commit -m "feat(council): add CouncilVotingEngine with weighted scoring and consensus resolution"
```

---

## Chunk 5: CouncilOrchestrator

### Task 10: Create CouncilOrchestrator service

**Files:**
- Create: `Gus/Services/CouncilOrchestrator.swift`
- Create: `GusTests/CouncilOrchestratorTests.swift`

- [ ] **Step 1: Write test for personality assembly**

```swift
import XCTest
@testable import Gus

final class CouncilOrchestratorTests: XCTestCase {
    var tempDir: URL!
    var registry: PersonalityRegistry!

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        registry = PersonalityRegistry(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testAssembleAlwaysIncludesSkepticalReviewer() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Build a REST API for user management",
            candidateIDs: ["systems-architect", "software-engineer", "ux-designer", "data-analyst", "growth-hacker"],
            registry: registry
        )
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
        XCTAssertLessThanOrEqual(ids.count, 5)
        XCTAssertGreaterThanOrEqual(ids.count, 3)
    }

    func testAssembleRespectsMinMax() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Write a poem",
            candidateIDs: ["storyteller"],
            registry: registry
        )
        XCTAssertGreaterThanOrEqual(ids.count, 3) // padded to minimum
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
    }
}
```

- [ ] **Step 2: Run tests, verify they fail**

- [ ] **Step 3: Implement CouncilOrchestrator**

This is the largest service. It manages the full session lifecycle. Key methods:

```swift
import Foundation
import SwiftData
import os

@Observable
final class CouncilOrchestrator: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "CouncilOrchestrator")

    var personalityRegistry: PersonalityRegistry
    var channelService: ChannelService
    var votingEngine: CouncilVotingEngine
    var modelRouter: ModelRouter?
    var fallbackExecutor: FallbackChainExecutor?
    var ollamaService: OllamaService?

    // Active session state
    private(set) var activeSession: CouncilSession?
    private(set) var isRunning = false

    init(registry: PersonalityRegistry, channelService: ChannelService, votingEngine: CouncilVotingEngine) {
        self.personalityRegistry = registry
        self.channelService = channelService
        self.votingEngine = votingEngine
    }

    // MARK: - Team Assembly (static for testability)

    static func assembleTeam(
        taskDescription: String,
        candidateIDs: [String],
        registry: PersonalityRegistry,
        minAgents: Int = 3,
        maxAgents: Int = 5
    ) -> [String] {
        var team = Set(candidateIDs.prefix(maxAgents - 1)) // leave room for devil's advocate

        // Always include skeptical reviewer (devil's advocate)
        team.insert("skeptical-reviewer")

        // Pad to minimum if needed
        if team.count < minAgents {
            let remaining = registry.allPersonalities
                .filter { !team.contains($0.id) }
                .sorted { $0.confidence > $1.confidence }
            for p in remaining {
                if team.count >= minAgents { break }
                team.insert(p.id)
            }
        }

        return Array(team).sorted()
    }

    // MARK: - Session Lifecycle

    func startSession(
        taskID: UUID,
        taskDescription: String,
        taskContext: String,
        modelContext: ModelContext
    ) async {
        guard !isRunning else { return }
        isRunning = true

        // 1. Create channel
        let channel = AgentChannel(projectID: taskID, sessionID: UUID(), name: "Council: \(taskDescription.prefix(40))")
        modelContext.insert(channel)
        try? modelContext.save()

        // 2. Assemble team via LLM classification (or fallback to heuristic)
        let candidateIDs = await classifyAndSelectPersonalities(taskDescription: taskDescription)
        let teamIDs = Self.assembleTeam(
            taskDescription: taskDescription,
            candidateIDs: candidateIDs,
            registry: personalityRegistry
        )

        // 3. Create session
        let session = CouncilSession(taskID: taskID, channelID: channel.id)
        session.assignedPersonalityIDs = teamIDs
        modelContext.insert(session)
        try? modelContext.save()
        activeSession = session

        // Post status
        channelService.post(message: ChannelMessage(
            id: UUID(), channelID: channel.id, senderPersonalityID: nil,
            senderModelID: nil, recipientPersonalityID: nil,
            messageType: .status, content: "Council assembled: \(teamIDs.joined(separator: ", "))",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        ))

        // 4. Run phases
        await runProposalPhase(session: session, taskContext: taskContext, modelContext: modelContext)
        guard session.phase != .failed else { isRunning = false; return }

        await runDebatePhase(session: session, modelContext: modelContext)
        guard session.phase != .failed else { isRunning = false; return }

        let tallyResult = await runVotingPhase(session: session, modelContext: modelContext)
        guard let tallyResult else { isRunning = false; return }

        // 5. Record decision
        let decision = CouncilDecision(
            id: UUID(), sessionID: session.id, taskID: taskID,
            question: taskDescription,
            winningProposal: tallyResult.winner,
            runnerUp: tallyResult.runnerUp,
            finalScore: tallyResult.winnerScore,
            agreementScore: tallyResult.agreementScore,
            wasAutoResolved: tallyResult.agreementScore >= 0.5,
            timestamp: Date()
        )
        persistDecision(decision)

        // 6. Transition to executing
        session.phase = .executing
        try? modelContext.save()

        isRunning = false
    }

    // MARK: - Phase Implementations

    private func runProposalPhase(session: CouncilSession, taskContext: String, modelContext: ModelContext) async {
        session.phase = .proposing
        try? modelContext.save()

        await withTaskGroup(of: Void.self) { group in
            for personalityID in session.assignedPersonalityIDs {
                guard let personality = personalityRegistry.personality(id: personalityID) else { continue }
                group.addTask { [weak self] in
                    await self?.generateProposal(
                        personality: personality,
                        taskContext: taskContext,
                        session: session
                    )
                }
            }
        }
    }

    private func generateProposal(personality: AgentPersonality, taskContext: String, session: CouncilSession) async {
        let prompt = """
        \(personality.systemPrompt)

        TASK:
        \(taskContext)

        Provide your independent proposal for approaching this task. Be specific and actionable.
        Focus on your area of expertise. Structure your response clearly.
        """

        guard let result = await callLLM(prompt: prompt, personality: personality) else { return }

        channelService.post(message: ChannelMessage(
            id: UUID(), channelID: session.channelID,
            senderPersonalityID: personality.id,
            senderModelID: result.model,
            recipientPersonalityID: nil,
            messageType: .proposal,
            content: result.output,
            metadata: ["provider": result.provider],
            timestamp: Date(), segmentIndex: 0
        ))
    }

    private func runDebatePhase(session: CouncilSession, modelContext: ModelContext) async {
        session.phase = .debating
        try? modelContext.save()

        for round in 1...session.maxRounds {
            session.roundNumber = round
            try? modelContext.save()

            for personalityID in session.assignedPersonalityIDs {
                guard let personality = personalityRegistry.personality(id: personalityID) else { continue }
                await generateCritique(personality: personality, session: session)
            }

            // Check early exit: if proposals are converging
            let proposals = channelService.messages(channelID: session.channelID, ofType: .proposal)
            if proposals.count > 1 {
                // Simple heuristic: if critiques are getting shorter, agreement is growing
                let critiques = channelService.messages(channelID: session.channelID, ofType: .critique)
                let lastRoundCritiques = critiques.suffix(session.assignedPersonalityIDs.count)
                let avgLength = lastRoundCritiques.map(\.content.count).reduce(0, +) / max(1, lastRoundCritiques.count)
                if avgLength < 200 && round >= 2 { break } // Short critiques = convergence
            }
        }
    }

    private func generateCritique(personality: AgentPersonality, session: CouncilSession) async {
        let recentMessages = channelService.messagesForAgent(
            channelID: session.channelID, personalityID: personality.id, count: 20
        )
        let context = recentMessages.map { "[\($0.senderDisplayName)] \($0.content)" }.joined(separator: "\n\n")

        let prompt = """
        \(personality.systemPrompt)

        You are in a council debate. Here are the recent messages:

        \(context)

        Review the proposals and critiques above. Provide your critique:
        - Strengths of each proposal
        - Weaknesses or risks you see
        - Suggestions for improvement
        Be constructive but thorough. If you agree with a proposal, say so and why.
        """

        guard let result = await callLLM(prompt: prompt, personality: personality) else { return }

        channelService.post(message: ChannelMessage(
            id: UUID(), channelID: session.channelID,
            senderPersonalityID: personality.id,
            senderModelID: result.model,
            recipientPersonalityID: nil,
            messageType: .critique,
            content: result.output,
            metadata: [:], timestamp: Date(), segmentIndex: 0
        ))
    }

    private func runVotingPhase(session: CouncilSession, modelContext: ModelContext) async -> TallyResult? {
        session.phase = .voting
        try? modelContext.save()

        var allVotes: [CouncilVote] = []
        let proposalAuthors = channelService.messages(channelID: session.channelID, ofType: .proposal)
            .compactMap(\.senderPersonalityID)

        for voterID in session.assignedPersonalityIDs {
            guard let personality = personalityRegistry.personality(id: voterID) else { continue }
            let votes = await generateVotes(
                voter: personality,
                proposalAuthors: proposalAuthors,
                session: session
            )
            allVotes.append(contentsOf: votes)
        }

        guard !allVotes.isEmpty else {
            session.phase = .failed
            try? modelContext.save()
            return nil
        }

        let weights = Dictionary(uniqueKeysWithValues:
            session.assignedPersonalityIDs.compactMap { id in
                personalityRegistry.personality(id: id).map { (id, $0.confidence) }
            }
        )

        let result = votingEngine.tally(votes: allVotes, weights: weights)

        // Post result to channel
        channelService.post(message: ChannelMessage(
            id: UUID(), channelID: session.channelID,
            senderPersonalityID: nil, senderModelID: nil, recipientPersonalityID: nil,
            messageType: .vote,
            content: "VOTE RESULT: \(result.winner) wins (\(String(format: "%.1f", result.winnerScore))/10, \(Int(result.agreementScore * 100))% agreement) — \(result.resolution.rawValue)",
            metadata: ["resolution": result.resolution.rawValue],
            timestamp: Date(), segmentIndex: 0
        ))

        return result
    }

    private func generateVotes(voter: AgentPersonality, proposalAuthors: [String], session: CouncilSession) async -> [CouncilVote] {
        let recentMessages = channelService.recentMessages(channelID: session.channelID, count: 30)
        let context = recentMessages.map { "[\($0.senderDisplayName)] (\($0.messageType.rawValue)) \($0.content)" }.joined(separator: "\n\n")

        let authorsJSON = proposalAuthors.map { "\"\($0)\"" }.joined(separator: ", ")
        let prompt = """
        \(voter.systemPrompt)

        You are voting on proposals in a council. Here is the full discussion:

        \(context)

        Score EACH proposal author on these criteria (1-10 each):
        - correctness: Is the approach technically sound?
        - feasibility: Can this be implemented practically?
        - innovation: Does it bring creative solutions?
        - clarity: Is the proposal clear and actionable?

        Respond in JSON format:
        [{"proposalAuthor": "personality-id", "correctness": N, "feasibility": N, "innovation": N, "clarity": N, "rationale": "one sentence"}]

        Proposal authors to score: [\(authorsJSON)]
        """

        guard let result = await callLLM(prompt: prompt, personality: voter) else { return [] }

        // Parse JSON votes from response
        return parseVotes(from: result.output, voterID: voter.id, sessionID: session.id, proposalAuthors: proposalAuthors)
    }

    private func parseVotes(from output: String, voterID: String, sessionID: UUID, proposalAuthors: [String]) -> [CouncilVote] {
        // Extract JSON array from response
        guard let jsonStart = output.firstIndex(of: "["),
              let jsonEnd = output.lastIndex(of: "]") else { return [] }
        let jsonStr = String(output[jsonStart...jsonEnd])
        guard let data = jsonStr.data(using: .utf8) else { return [] }

        struct RawVote: Decodable {
            let proposalAuthor: String
            let correctness: Int
            let feasibility: Int
            let innovation: Int
            let clarity: Int
            let rationale: String?
        }

        guard let rawVotes = try? JSONDecoder().decode([RawVote].self, from: data) else { return [] }

        return rawVotes.compactMap { rv in
            guard proposalAuthors.contains(rv.proposalAuthor) else { return nil }
            return CouncilVote(
                id: UUID(), sessionID: sessionID,
                voterPersonalityID: voterID,
                proposalPersonalityID: rv.proposalAuthor,
                scores: VoteScores(
                    correctness: min(10, max(1, rv.correctness)),
                    feasibility: min(10, max(1, rv.feasibility)),
                    innovation: min(10, max(1, rv.innovation)),
                    clarity: min(10, max(1, rv.clarity))
                ),
                rationale: rv.rationale ?? "",
                timestamp: Date()
            )
        }
    }

    // MARK: - LLM Call Helper

    private struct LLMResult {
        let output: String
        let provider: String
        let model: String
    }

    private func callLLM(prompt: String, personality: AgentPersonality) async -> LLMResult? {
        // Try preferred model first, then fallback
        if let executor = fallbackExecutor {
            let preferred: (LLMProvider, String, String)? = nil // Let executor choose
            if let result = try? await executor.execute(
                prompt: prompt,
                stepType: .analysis,
                preferred: preferred,
                label: personality.id,
                skipQualityGate: true
            ) {
                return LLMResult(output: result.output, provider: result.provider.rawValue, model: result.model)
            }
        }

        // Fallback to Ollama
        if let ollama = ollamaService, ollama.isRunning {
            let models = ollama.installedModels
            let modelName = personality.bestModelID ?? models.first?.name ?? "llama3"
            if let response = try? await ollama.generate(model: modelName, prompt: prompt, system: personality.systemPrompt) {
                return LLMResult(output: response.response, provider: "ollama", model: modelName)
            }
        }

        return nil
    }

    // MARK: - Classification

    private func classifyAndSelectPersonalities(taskDescription: String) async -> [String] {
        // Use lightweight model to classify task domain
        let prompt = """
        Given this task description, select 3-4 most relevant specialist roles from this list.
        Return ONLY a JSON array of IDs, nothing else.

        Task: \(taskDescription)

        Available roles:
        \(personalityRegistry.allPersonalities.map { "- \($0.id): \($0.mission)" }.joined(separator: "\n"))

        Response format: ["role-id-1", "role-id-2", "role-id-3"]
        """

        if let result = await callLLM(prompt: prompt, personality: AgentPersonality.builtIn(
            id: "classifier", name: "Classifier", category: .research,
            mission: "Classify tasks", thinkingStyle: "Analytical", priorities: ["accuracy"]
        )) {
            if let jsonStart = result.output.firstIndex(of: "["),
               let jsonEnd = result.output.lastIndex(of: "]") {
                let jsonStr = String(result.output[jsonStart...jsonEnd])
                if let ids = try? JSONDecoder().decode([String].self, from: Data(jsonStr.utf8)) {
                    return ids.filter { personalityRegistry.personality(id: $0) != nil }
                }
            }
        }

        // Fallback: pick top confidence personalities from diverse categories
        return ["systems-architect", "software-engineer", "creative-brainstormer"]
    }

    // MARK: - Decision Persistence

    private static var decisionsURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "GUS/council-decisions.json")
    }

    func persistDecision(_ decision: CouncilDecision) {
        var decisions = loadDecisions()
        decisions.append(decision)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(decisions) {
            try? data.write(to: Self.decisionsURL)
        }
    }

    func loadDecisions() -> [CouncilDecision] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: Self.decisionsURL),
              let decisions = try? decoder.decode([CouncilDecision].self, from: data) else { return [] }
        return decisions
    }

    func unreviewedDecisions() -> [CouncilDecision] {
        loadDecisions().filter(\.needsReview)
    }
}
```

- [ ] **Step 4: Run tests, verify they pass**

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/CouncilOrchestrator.swift GusTests/CouncilOrchestratorTests.swift
git commit -m "feat(council): add CouncilOrchestrator with full session lifecycle"
```

---

## Chunk 6: PersonalityDiscovery

### Task 11: Create PersonalityDiscovery service

**Files:**
- Create: `Gus/Services/PersonalityDiscovery.swift`
- Create: `GusTests/PersonalityDiscoveryTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
import XCTest
@testable import Gus

final class PersonalityDiscoveryTests: XCTestCase {
    var tempDir: URL!
    var registry: PersonalityRegistry!

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        registry = PersonalityRegistry(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testShouldTriggerOnWeakCouncil() {
        let decision = CouncilDecision(
            id: UUID(), sessionID: UUID(), taskID: UUID(),
            question: "Plan diabetic athlete meals",
            winningProposal: "generic-answer",
            runnerUp: nil, finalScore: 3.5, agreementScore: 0.4,
            wasAutoResolved: false, timestamp: Date()
        )
        XCTAssertTrue(PersonalityDiscovery.shouldTrigger(decision: decision))
    }

    func testShouldNotTriggerOnStrongDecision() {
        let decision = CouncilDecision(
            id: UUID(), sessionID: UUID(), taskID: UUID(),
            question: "Build REST API",
            winningProposal: "good-answer",
            runnerUp: nil, finalScore: 8.2, agreementScore: 0.9,
            wasAutoResolved: true, timestamp: Date()
        )
        XCTAssertFalse(PersonalityDiscovery.shouldTrigger(decision: decision))
    }

    func testGapDescriptionGeneration() {
        let gap = PersonalityDiscovery.generateGapDescription(
            taskDescription: "Plan diabetic athlete meals",
            existingCategories: Set(PersonalityCategory.allCases)
        )
        XCTAssertFalse(gap.isEmpty)
    }
}
```

- [ ] **Step 2: Run tests, verify they fail**

- [ ] **Step 3: Implement PersonalityDiscovery**

```swift
import Foundation
import os

@Observable
final class PersonalityDiscovery: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "PersonalityDiscovery")
    private let registry: PersonalityRegistry
    private let orchestrator: CouncilOrchestrator
    private var isRunning = false
    private let budgetLimitCents = 50

    init(registry: PersonalityRegistry, orchestrator: CouncilOrchestrator) {
        self.registry = registry
        self.orchestrator = orchestrator
    }

    // MARK: - Trigger Check

    static func shouldTrigger(decision: CouncilDecision) -> Bool {
        decision.finalScore < 5.0
    }

    static func shouldTriggerFromOverrides(decisions: [CouncilDecision], domain: String, days: Int = 7) -> Bool {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let recentOverrides = decisions.filter {
            $0.humanOverride != nil && $0.timestamp > cutoff && $0.question.lowercased().contains(domain.lowercased())
        }
        return recentOverrides.count >= 3
    }

    // MARK: - Gap Description

    static func generateGapDescription(taskDescription: String, existingCategories: Set<PersonalityCategory>) -> String {
        "Missing expertise for: \(taskDescription). Current categories cover: \(existingCategories.map(\.label).joined(separator: ", "))"
    }

    // MARK: - Discovery Pipeline

    func runDiscovery(taskDescription: String, failedSessionID: UUID) async -> AgentPersonality? {
        guard !isRunning else { return nil }
        guard registry.discoveredPersonalities.count < 10 else {
            logger.info("Discovery skipped: max discovered personalities reached")
            return nil
        }
        isRunning = true
        defer { isRunning = false }

        logger.info("Starting personality discovery for: \(taskDescription)")

        // Stage 1: Gap detection
        let gapPrompt = """
        A team of AI specialists failed to produce good results for this task:
        "\(taskDescription)"

        The current specialists cover these areas:
        \(registry.allPersonalities.map { "- \($0.name): \($0.mission)" }.joined(separator: "\n"))

        What specific expertise is missing? Respond with:
        1. A kebab-case ID for the new specialist (e.g., "sports-nutrition-advisor")
        2. The specialist's name
        3. Their mission (one sentence)
        4. Their thinking style (one sentence)
        5. Their top 3 priorities
        6. Which category fits best: ideation, engineering, research, strategy, quality_control

        Respond in JSON:
        {"id": "...", "name": "...", "mission": "...", "thinking_style": "...", "priorities": ["...", "...", "..."], "category": "..."}
        """

        guard let gapResult = await callLLM(prompt: gapPrompt) else {
            logger.warning("Discovery failed: could not identify gap")
            return nil
        }

        // Parse candidate
        guard let candidate = parseCandidate(from: gapResult) else {
            logger.warning("Discovery failed: could not parse candidate from LLM response")
            return nil
        }

        // Stage 2-4: Benchmark (simplified — run 3 test prompts)
        let testPrompts = [
            "Given your expertise, how would you approach: \(taskDescription)",
            "What are the top 3 risks or pitfalls when dealing with \(taskDescription)?",
            "Propose a step-by-step plan for: \(taskDescription)"
        ]

        var totalScore = 0.0
        for testPrompt in testPrompts {
            let fullPrompt = "\(candidate.systemPrompt)\n\n\(testPrompt)"
            if let response = await callLLM(prompt: fullPrompt) {
                // Simple scoring: length + structure heuristic
                let hasStructure = response.contains("1.") || response.contains("- ")
                let lengthScore = min(10.0, Double(response.count) / 100.0)
                let structureBonus = hasStructure ? 2.0 : 0.0
                totalScore += min(10.0, lengthScore + structureBonus)
            }
        }
        let avgScore = totalScore / Double(testPrompts.count)

        // Stage 5: Add to registry if score is acceptable
        guard avgScore >= 4.0 else {
            logger.info("Discovery candidate \(candidate.name) scored too low: \(avgScore)")
            return nil
        }

        var finalCandidate = candidate
        finalCandidate.confidence = min(1.0, avgScore / 10.0)
        registry.addDiscovered(finalCandidate)
        logger.info("Discovered new personality: \(finalCandidate.name) (confidence: \(finalCandidate.confidence))")
        return finalCandidate
    }

    // MARK: - Helpers

    private func parseCandidate(from output: String) -> AgentPersonality? {
        guard let jsonStart = output.firstIndex(of: "{"),
              let jsonEnd = output.lastIndex(of: "}") else { return nil }
        let jsonStr = String(output[jsonStart...jsonEnd])
        guard let data = jsonStr.data(using: .utf8) else { return nil }

        struct RawCandidate: Decodable {
            let id: String
            let name: String
            let mission: String
            let thinking_style: String
            let priorities: [String]
            let category: String
        }

        guard let raw = try? JSONDecoder().decode(RawCandidate.self, from: data) else { return nil }
        let cat = PersonalityCategory(rawValue: raw.category) ?? .research

        var p = AgentPersonality.builtIn(
            id: raw.id, name: raw.name, category: cat,
            mission: raw.mission, thinkingStyle: raw.thinking_style,
            priorities: raw.priorities
        )
        p.isBuiltIn = false
        return p
    }

    private func callLLM(prompt: String) async -> String? {
        if let executor = orchestrator.fallbackExecutor {
            if let result = try? await executor.execute(
                prompt: prompt, stepType: .analysis, preferred: nil,
                label: "personality-discovery", skipQualityGate: true
            ) {
                return result.output
            }
        }
        if let ollama = orchestrator.ollamaService, ollama.isRunning,
           let model = ollama.installedModels.first {
            if let response = try? await ollama.generate(model: model.name, prompt: prompt) {
                return response.response
            }
        }
        return nil
    }
}
```

- [ ] **Step 4: Run tests, verify they pass**

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/PersonalityDiscovery.swift GusTests/PersonalityDiscoveryTests.swift
git commit -m "feat(council): add PersonalityDiscovery with gap detection and benchmarking"
```

---

## Chunk 7: UI — Council Channel View

### Task 12: Create CouncilChannelViewModel

**Files:**
- Create: `Gus/ViewModels/CouncilChannelViewModel.swift`

- [ ] **Step 1: Create the view model**

```swift
import Foundation
import SwiftData
import Combine

@Observable
final class CouncilChannelViewModel {
    private let channelService: ChannelService
    private let personalityRegistry: PersonalityRegistry
    private var timer: AnyCancellable?

    let channelID: UUID
    var messages: [ChannelMessage] = []
    var phase: CouncilPhase = .assembling
    var roundNumber: Int = 0
    var costCents: Int = 0
    var assignedPersonalities: [AgentPersonality] = []
    var humanInput: String = ""

    init(channelID: UUID, channelService: ChannelService, registry: PersonalityRegistry) {
        self.channelID = channelID
        self.channelService = channelService
        self.personalityRegistry = registry
        refresh()
        startPolling()
    }

    func refresh() {
        messages = channelService.recentMessages(channelID: channelID, count: 100)
    }

    func sendHumanDirective() {
        let text = humanInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let msg = ChannelMessage(
            id: UUID(), channelID: channelID,
            senderPersonalityID: nil, senderModelID: nil,
            recipientPersonalityID: nil,
            messageType: .humanDirective,
            content: text, metadata: [:],
            timestamp: Date(), segmentIndex: 0
        )
        channelService.post(message: msg)
        humanInput = ""
        refresh()
    }

    func updateSessionState(session: CouncilSession) {
        phase = session.phase
        roundNumber = session.roundNumber
        costCents = session.costCents
        assignedPersonalities = session.assignedPersonalityIDs.compactMap {
            personalityRegistry.personality(id: $0)
        }
    }

    func colorForPersonality(_ id: String?) -> String {
        guard let id else { return "purple" } // human = purple
        let colors = ["blue", "green", "orange", "red", "teal", "pink", "indigo", "mint"]
        let index = abs(id.hashValue) % colors.count
        return colors[index]
    }

    private func startPolling() {
        timer = Timer.publish(every: 2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    deinit {
        timer?.cancel()
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/ViewModels/CouncilChannelViewModel.swift
git commit -m "feat(council): add CouncilChannelViewModel with polling and human input"
```

### Task 13: Create CouncilChannelView

**Files:**
- Create: `Gus/Views/MainWindow/CouncilChannelView.swift`

- [ ] **Step 1: Create the view**

```swift
import SwiftUI

struct CouncilChannelView: View {
    @Bindable var viewModel: CouncilChannelViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            messageList
            Divider()
            inputBar
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            Label(viewModel.phase.label, systemImage: viewModel.phase.icon)
                .font(.headline)
            if viewModel.phase == .debating {
                Text("Round \(viewModel.roundNumber)/3")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(viewModel.costCents)¢")
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())

            HStack(spacing: -6) {
                ForEach(viewModel.assignedPersonalities, id: \.id) { p in
                    Image(systemName: p.category.icon)
                        .font(.caption2)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.quaternary))
                        .help(p.name)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(viewModel.messages) { msg in
                        councilMessageRow(msg)
                            .id(msg.id)
                    }
                }
                .padding()
            }
            .onChange(of: viewModel.messages.count) { _, _ in
                if let last = viewModel.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private func councilMessageRow(_ msg: ChannelMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(colorFor(msg.senderPersonalityID))
                    .frame(width: 8, height: 8)
                Text(msg.senderDisplayName)
                    .font(.caption)
                    .fontWeight(.semibold)
                if let recipient = msg.recipientPersonalityID {
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                    Text(recipient)
                        .font(.caption)
                        .fontWeight(.semibold)
                }
                Text(msg.messageType.rawValue.uppercased())
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                Spacer()
                Text(msg.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text(msg.content)
                .font(.callout)
                .textSelection(.enabled)
        }
        .padding(8)
        .background(backgroundFor(msg), in: RoundedRectangle(cornerRadius: 8))
    }

    private func colorFor(_ personalityID: String?) -> Color {
        guard let id = personalityID else { return .purple }
        let colors: [Color] = [.blue, .green, .orange, .red, .teal, .pink, .indigo, .mint]
        return colors[abs(id.hashValue) % colors.count]
    }

    private func backgroundFor(_ msg: ChannelMessage) -> some ShapeStyle {
        switch msg.messageType {
        case .vote, .consensus:
            return AnyShapeStyle(Color.accentColor.opacity(0.1))
        case .humanDirective:
            return AnyShapeStyle(Color.purple.opacity(0.1))
        default:
            return AnyShapeStyle(Color.primary.opacity(0.03))
        }
    }

    // MARK: - Input

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Message the team...", text: $viewModel.humanInput, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .onSubmit { viewModel.sendHumanDirective() }
            if !viewModel.humanInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Send") { viewModel.sendHumanDirective() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(8)
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Views/MainWindow/CouncilChannelView.swift
git commit -m "feat(council): add CouncilChannelView with real-time message display"
```

### Task 14: Create CouncilDecisionCard for dashboard

**Files:**
- Create: `Gus/Views/Components/CouncilDecisionCard.swift`

- [ ] **Step 1: Create the view**

```swift
import SwiftUI

struct CouncilDecisionCard: View {
    let decisions: [CouncilDecision]
    var onAccept: ((CouncilDecision) -> Void)?
    var onOverride: ((CouncilDecision) -> Void)?
    var onViewDebate: ((CouncilDecision) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Council Decisions (\(decisions.count) to review)", systemImage: "clipboard")
                .font(.headline)
            ForEach(decisions) { decision in
                decisionRow(decision)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 1)
    }

    private func decisionRow(_ decision: CouncilDecision) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(decision.question)
                .font(.subheadline)
                .fontWeight(.medium)
                .lineLimit(1)
            HStack {
                Text("Winner: \(decision.winningProposal)")
                    .font(.caption)
                Text("(\(String(format: "%.1f", decision.finalScore))/10, \(Int(decision.agreementScore * 100))% agree)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let runner = decision.runnerUp {
                Text("Runner-up: \(runner)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("Accept") { onAccept?(decision) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                Button("Override") { onOverride?(decision) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("View Debate") { onViewDebate?(decision) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Views/Components/CouncilDecisionCard.swift
git commit -m "feat(council): add CouncilDecisionCard for morning review queue"
```

### Task 15: Create PersonalitiesSettingsPane

**Files:**
- Create: `Gus/Views/Settings/PersonalitiesSettingsPane.swift`

- [ ] **Step 1: Create the settings pane**

```swift
import SwiftUI

struct PersonalitiesSettingsPane: View {
    var registry: PersonalityRegistry?
    @State private var selectedCategory: PersonalityCategory?
    @State private var expandedID: String?

    private var personalities: [AgentPersonality] {
        if let cat = selectedCategory {
            return registry?.personalities(in: cat) ?? []
        }
        return registry?.allPersonalities ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Agent Personalities")
                .font(.title2)
                .fontWeight(.semibold)

            // Category filter
            HStack {
                Button("All") { selectedCategory = nil }
                    .buttonStyle(selectedCategory == nil ? .borderedProminent : .bordered)
                    .controlSize(.small)
                ForEach(PersonalityCategory.allCases, id: \.self) { cat in
                    Button(cat.label) { selectedCategory = cat }
                        .buttonStyle(selectedCategory == cat ? .borderedProminent : .bordered)
                        .controlSize(.small)
                }
            }

            // Stats
            HStack(spacing: 16) {
                Text("\(registry?.allPersonalities.count ?? 0) total")
                    .font(.caption).foregroundStyle(.secondary)
                Text("\(registry?.discoveredPersonalities.count ?? 0) discovered")
                    .font(.caption).foregroundStyle(.orange)
            }

            Divider()

            // List
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(personalities, id: \.id) { p in
                        personalityRow(p)
                    }
                }
            }
        }
        .padding()
    }

    private func personalityRow(_ p: AgentPersonality) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: p.category.icon)
                    .foregroundStyle(.secondary)
                Text(p.name)
                    .fontWeight(.medium)
                if !p.isBuiltIn {
                    Text("Discovered")
                        .font(.caption2)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
                Text("\(Int(p.confidence * 100))%")
                    .font(.caption)
                    .foregroundStyle(p.confidence > 0.7 ? .green : p.confidence > 0.4 ? .orange : .red)
                Text("\(p.usageCount) uses")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    withAnimation { expandedID = expandedID == p.id ? nil : p.id }
                } label: {
                    Image(systemName: expandedID == p.id ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.plain)
            }

            if expandedID == p.id {
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.mission).font(.caption).foregroundStyle(.secondary)
                    Text("Thinking: \(p.thinkingStyle)").font(.caption2).foregroundStyle(.tertiary)
                    Text("Priorities: \(p.priorities.joined(separator: ", "))").font(.caption2).foregroundStyle(.tertiary)
                    if !p.avoidances.isEmpty {
                        Text("Avoids: \(p.avoidances.joined(separator: ", "))").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if let model = p.bestModelID {
                        Text("Best model: \(model)").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if !p.isBuiltIn {
                        HStack {
                            Button("Delete") { registry?.retire(id: p.id) }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(expandedID == p.id ? Color.primary.opacity(0.03) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
```

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Views/Settings/PersonalitiesSettingsPane.swift
git commit -m "feat(council): add PersonalitiesSettingsPane for managing agent personalities"
```

---

## Chunk 8: Integration Wiring

### Task 16: Wire council into AgentScheduler

**Files:**
- Modify: `Gus/Services/AgentScheduler.swift`

- [ ] **Step 1: Add council properties to AgentScheduler**

Add to the properties section:
```swift
var councilOrchestrator: CouncilOrchestrator?
var personalityRegistry: PersonalityRegistry?
var personalityDiscovery: PersonalityDiscovery?
```

- [ ] **Step 2: Add useCouncil logic to pipeline spawning**

In the method that starts pipelines for overnight tasks, add a check: if `task.scope == .overnight || task.scope == .multiDay`, and `councilOrchestrator != nil`, start a council session instead of a direct pipeline.

- [ ] **Step 3: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Services/AgentScheduler.swift
git commit -m "feat(council): wire CouncilOrchestrator into AgentScheduler for overnight tasks"
```

### Task 17: Add personality system prompt injection to AgentPipeline

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`

- [ ] **Step 1: Add personality property**

```swift
var activePersonality: AgentPersonality?
```

- [ ] **Step 2: Inject personality system prompt in step execution**

In the `executeSteps()` method, when building the enriched prompt, prepend the personality's system prompt if `activePersonality` is set.

- [ ] **Step 3: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Services/AgentPipeline.swift
git commit -m "feat(council): add personality system prompt injection to AgentPipeline"
```

### Task 18: Add Council tab to TaskChatView

**Files:**
- Modify: `Gus/Views/MainWindow/TaskChatView.swift`

- [ ] **Step 1: Read current TaskChatView structure**

- [ ] **Step 2: Add tab picker at top (Chat | Council) when a council session exists for the task**

Add `@State private var selectedTab: String = "chat"` and a `Picker` that switches between the existing chat content and the new `CouncilChannelView`.

- [ ] **Step 3: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Views/MainWindow/TaskChatView.swift
git commit -m "feat(council): add Council tab to TaskChatView"
```

### Task 19: Add review queue to DashboardView

**Files:**
- Modify: `Gus/Views/MainWindow/DashboardView.swift`

- [ ] **Step 1: Add CouncilDecisionCard to dashboard**

Add the `CouncilDecisionCard` to the dashboard grid when there are unreviewed decisions. Wire accept/override handlers.

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Views/MainWindow/DashboardView.swift
git commit -m "feat(council): add council review queue to dashboard"
```

### Task 20: Add Personalities tab to SettingsView

**Files:**
- Modify: `Gus/Views/Settings/SettingsView.swift`

- [ ] **Step 1: Add PersonalitiesSettingsPane tab**

Add a new `.tabItem` for "Personalities" with the brain icon, passing the registry.

- [ ] **Step 2: Build, commit**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
git add Gus/Views/Settings/SettingsView.swift
git commit -m "feat(council): add Personalities tab to Settings"
```

### Task 21: Wire everything in GusApp.swift

**Files:**
- Modify: `Gus/GusApp.swift`

- [ ] **Step 1: Create and wire services**

In the `init()` or scene body:
```swift
let personalityRegistry = PersonalityRegistry()
let channelService = ChannelService()
let votingEngine = CouncilVotingEngine()
let councilOrchestrator = CouncilOrchestrator(registry: personalityRegistry, channelService: channelService, votingEngine: votingEngine)
councilOrchestrator.ollamaService = vm.ollamaService
councilOrchestrator.fallbackExecutor = // existing executor
let personalityDiscovery = PersonalityDiscovery(registry: personalityRegistry, orchestrator: councilOrchestrator)

vm.agentScheduler.councilOrchestrator = councilOrchestrator
vm.agentScheduler.personalityRegistry = personalityRegistry
vm.agentScheduler.personalityDiscovery = personalityDiscovery
```

Pass `personalityRegistry` to SettingsView.

- [ ] **Step 2: Build full app**

```bash
xcodegen generate && xcodebuild -scheme Gus -destination 'platform=macOS' build
```

- [ ] **Step 3: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat(council): wire all council services in GusApp entry point"
```

### Task 22: Final integration test

- [ ] **Step 1: Run full test suite**

```bash
xcodegen generate && xcodebuild -scheme GusTests -destination 'platform=macOS' test 2>&1 | tail -5
```

- [ ] **Step 2: Fix any compilation or test failures**

- [ ] **Step 3: Final commit**

```bash
git add -A && git commit -m "feat(council): fix integration issues from full test run"
```
