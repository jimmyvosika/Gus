import Foundation
import SwiftData
import os

@Observable
final class CouncilOrchestrator: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "CouncilOrchestrator")

    var personalityRegistry: PersonalityRegistry
    var channelService: ChannelService
    var votingEngine: CouncilVotingEngine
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

        let channelID = session.channelID
        // Resolve personalities up front so the task group closure only captures Sendable values
        let personalities: [AgentPersonality] = session.assignedPersonalityIDs.compactMap {
            personalityRegistry.personality(id: $0)
        }
        for personality in personalities {
            await generateProposal(
                personality: personality,
                taskContext: taskContext,
                channelID: channelID
            )
        }
    }

    private func generateProposal(personality: AgentPersonality, taskContext: String, channelID: UUID) async {
        let prompt = """
        \(personality.systemPrompt)

        TASK:
        \(taskContext)

        Provide your independent proposal for approaching this task. Be specific and actionable.
        Focus on your area of expertise. Structure your response clearly.
        """

        guard let result = await callLLM(prompt: prompt, personality: personality) else { return }

        channelService.post(message: ChannelMessage(
            id: UUID(), channelID: channelID,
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
        // Try FallbackChainExecutor first
        if let executor = fallbackExecutor {
            if let result = try? await executor.execute(
                prompt: prompt,
                stepType: .analysis,
                preferred: nil,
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
            let dir = Self.decisionsURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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
