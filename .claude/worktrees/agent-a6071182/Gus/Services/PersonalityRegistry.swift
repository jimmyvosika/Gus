import Foundation
import os

@Observable
final class PersonalityRegistry: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "PersonalityRegistry")
    private let storageDirectory: URL
    private var personalities: [String: AgentPersonality] = [:]
    private var enabledOverrides: [String: Bool] = [:]

    init(storageDirectory: URL? = nil) {
        let dir = storageDirectory ?? Self.defaultDirectory
        self.storageDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appending(path: "discovered"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appending(path: "retired"), withIntermediateDirectories: true)
        loadBuiltIn()
        loadDiscovered()
        loadOverrides()
        applyOverrides()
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

    var enabledPersonalities: [AgentPersonality] {
        allPersonalities.filter { $0.isEnabled }
    }

    func personality(id: String) -> AgentPersonality? {
        personalities[id]
    }

    func personalities(in category: PersonalityCategory) -> [AgentPersonality] {
        allPersonalities.filter { $0.category == category }
    }

    func recentlyDiscovered(days: Int = 7) -> [AgentPersonality] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        return discoveredPersonalities.filter { $0.createdAt > cutoff }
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

    func setBestModel(id: String, modelID: String) {
        guard var p = personalities[id] else { return }
        p.bestModelID = modelID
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

    // MARK: - Enable / Disable

    func setEnabled(id: String, enabled: Bool) {
        enabledOverrides[id] = enabled
        if var p = personalities[id] {
            p.isEnabled = enabled
            personalities[id] = p
        }
        saveOverrides()
    }

    private var overridesURL: URL {
        storageDirectory.appending(path: "overrides.json")
    }

    private func loadOverrides() {
        guard let data = try? Data(contentsOf: overridesURL),
              let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) else { return }
        enabledOverrides = decoded
    }

    private func applyOverrides() {
        for (id, enabled) in enabledOverrides {
            if var p = personalities[id] {
                p.isEnabled = enabled
                personalities[id] = p
            }
        }
    }

    private func saveOverrides() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(enabledOverrides) {
            try? data.write(to: overridesURL)
        }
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

    // swiftlint:disable function_body_length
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
    // swiftlint:enable function_body_length
}
