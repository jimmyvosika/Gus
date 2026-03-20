import Foundation
import SwiftData
import os

@Observable
final class CouncilOrchestrator: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "CouncilOrchestrator")

    var personalityRegistry: PersonalityRegistry
    var modelContext: ModelContext
    var votingEngine: CouncilVotingEngine
    var fallbackExecutor: FallbackChainExecutor?
    var ollamaService: OllamaService?
    var questionRouter: QuestionRouter?
    var calibrationEngine: PersonalityCalibrationEngine?
    var auditLedger: AuditLedgerService?
    var modelOrchestrator: ModelOrchestrator?  // Brain unification Phase A: unified routing
    var decisionPersistence: DecisionPersistence?  // Brain unification Phase A: routing traceability

    // Active session state
    private(set) var activeSession: CouncilSession?
    private(set) var isRunning = false

    // 1d. Agent failure tracking
    private var failureCounts: [String: Int] = [:]

    init(registry: PersonalityRegistry, votingEngine: CouncilVotingEngine, modelContext: ModelContext) {
        self.personalityRegistry = registry
        self.votingEngine = votingEngine
        self.modelContext = modelContext
    }

    // MARK: - Team Assembly (static for testability)

    static func assembleTeam(
        taskDescription: String,
        candidateIDs: [String],
        registry: PersonalityRegistry,
        minAgents: Int = 3,
        maxAgents: Int = 5
    ) -> [String] {
        // Filter candidates to only include enabled personalities
        let enabledCandidates = candidateIDs.filter { id in
            registry.personality(id: id)?.isEnabled ?? false
        }
        var team = Set(enabledCandidates.prefix(maxAgents - 1)) // leave room for devil's advocate

        // Always include skeptical reviewer (devil's advocate) regardless of enabled state
        team.insert("skeptical-reviewer")

        // Pad to minimum if needed, using only enabled personalities
        if team.count < minAgents {
            let remaining = registry.allPersonalities
                .filter { !team.contains($0.id) && $0.isEnabled }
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
        failureCounts = [:] // Reset failure counts at session start

        // 1. Assemble team via LLM classification (or fallback to heuristic)
        let candidateIDs = await classifyAndSelectPersonalities(taskDescription: taskDescription)
        let teamIDs = Self.assembleTeam(
            taskDescription: taskDescription,
            candidateIDs: candidateIDs,
            registry: personalityRegistry
        )

        // 2. Create session (channelID kept for migration safety — pass dummy UUID)
        let session = CouncilSession(taskID: taskID, channelID: UUID())
        session.assignedPersonalityIDs = teamIDs
        modelContext.insert(session)
        try? modelContext.save()
        activeSession = session
        auditLedger?.record(.councilStarted(sessionID: session.id, personalityIDs: teamIDs), taskID: nil, personalityID: nil, modelID: nil)

        // Post council start status
        let startMsg = TaskMessage(taskID: taskID, content: "Council assembled: \(teamIDs.joined(separator: ", "))", sender: .system, messageType: .status)
        startMsg.timelineEventTypeRaw = TimelineEventType.councilStart.rawValue
        startMsg.councilSessionID = session.id
        startMsg.isRead = false
        self.modelContext.insert(startMsg)
        try? self.modelContext.save()

        // 3. Run phases
        await runProposalPhase(session: session, taskContext: taskContext, modelContext: modelContext)
        guard session.phase != .failed else { isRunning = false; return }

        // Anti-groupthink check after proposals
        let sessionID = session.id
        let proposalType = TimelineEventType.councilProposal.rawValue
        let proposalDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.councilSessionID == sessionID && $0.timelineEventTypeRaw == proposalType },
            sortBy: [SortDescriptor(\TaskMessage.createdAt)]
        )
        let proposals = (try? self.modelContext.fetch(proposalDescriptor)) ?? []
        let groupthinkAnalysis = detectGroupthink(proposals: proposals)
        if groupthinkAnalysis.shouldTriggerDiscovery {
            let groupthinkMsg = TaskMessage(taskID: taskID, content: "Groupthink detected: proposals are short (\(proposals.map(\.content.count).reduce(0, +) / max(1, proposals.count)) avg chars) and highly similar. Consider adding diverse perspectives.", sender: .system, messageType: .status)
            groupthinkMsg.timelineEventTypeRaw = TimelineEventType.status.rawValue
            groupthinkMsg.councilSessionID = session.id
            groupthinkMsg.isRead = false
            self.modelContext.insert(groupthinkMsg)
            try? self.modelContext.save()
            logger.warning("Groupthink detected in council session for task \(session.taskID)")
        }

        await runDebatePhase(session: session, modelContext: modelContext)
        guard session.phase != .failed else { isRunning = false; return }

        let tallyResult = await runVotingPhase(session: session, modelContext: modelContext)
        guard let tallyResult else { isRunning = false; return }

        // 1c. Merge Resolution — if proposals are very close, merge them
        var finalWinner = tallyResult.winner
        if tallyResult.resolution == .mergeNeeded,
           let runnerUp = tallyResult.runnerUp {
            let mergeProposalType = TimelineEventType.councilProposal.rawValue
            let mergeSessionID = session.id
            let mergeProposalDescriptor = FetchDescriptor<TaskMessage>(
                predicate: #Predicate { $0.councilSessionID == mergeSessionID && $0.timelineEventTypeRaw == mergeProposalType },
                sortBy: [SortDescriptor(\TaskMessage.createdAt)]
            )
            let mergeProposals = (try? self.modelContext.fetch(mergeProposalDescriptor)) ?? []
            let winnerProposal = mergeProposals.first { $0.personalityID == tallyResult.winner }?.content ?? ""
            let runnerUpProposal = mergeProposals.first { $0.personalityID == runnerUp }?.content ?? ""

            let mergePrompt = """
            Two proposals scored very close in a council vote. Merge the best elements of both into a single coherent approach.

            Proposal A (\(tallyResult.winner)):
            \(winnerProposal)

            Proposal B (\(runnerUp)):
            \(runnerUpProposal)

            Produce a merged proposal that combines the strongest elements of both.
            """

            if let mergeResult = await callLLM(prompt: mergePrompt, personality: AgentPersonality.builtIn(
                id: "consensus-builder", name: "Consensus Builder", category: .strategy,
                mission: "Merge proposals", thinkingStyle: "Integrative", priorities: ["synthesis"]
            )) {
                // Brain unification Phase A: Record routing decision
                await recordCouncilRoutingDecision(
                    personalityID: "consensus-builder",
                    personalityName: "Consensus Builder",
                    provider: mergeResult.provider,
                    model: mergeResult.model,
                    routingReasoning: mergeResult.routingReasoning,
                    councilSessionID: session.id,
                    taskID: taskID,
                    purpose: "council_merge"
                )
                
                let mergeMsg = TaskMessage(taskID: taskID, content: mergeResult.output, sender: .ai, messageType: .text)
                mergeMsg.timelineEventTypeRaw = TimelineEventType.councilDecision.rawValue
                mergeMsg.isCollapsible = true
                mergeMsg.personalityID = "consensus-builder"
                mergeMsg.personalityName = "Consensus Builder"
                mergeMsg.personalityEmoji = personalityEmoji(for: AgentPersonality.builtIn(
                    id: "consensus-builder", name: "Consensus Builder", category: .strategy,
                    mission: "Merge proposals", thinkingStyle: "Integrative", priorities: ["synthesis"]
                ))
                mergeMsg.personalityCategory = PersonalityCategory.strategy.rawValue
                mergeMsg.councilSessionID = session.id
                mergeMsg.expandedContent = mergeResult.output
                mergeMsg.providerRaw = mergeResult.provider
                mergeMsg.modelRaw = mergeResult.model
                mergeMsg.isRead = false
                self.modelContext.insert(mergeMsg)
                try? self.modelContext.save()
                finalWinner = "merged: \(tallyResult.winner) + \(runnerUp)"
            }
        }

        // 1e. QuestionRouter escalation — low agreement triggers human review
        if tallyResult.agreementScore < 0.5, let router = questionRouter {
            let questionContent = "Council couldn't reach consensus on: \(taskDescription). Agreement: \(Int(tallyResult.agreementScore * 100))%. Winner: \(tallyResult.winner) (\(String(format: "%.1f", tallyResult.winnerScore))/10). Please review."
            router.ask(taskID: taskID, messageID: UUID(), content: questionContent)
        }

        // 5. Record decision
        let decision = CouncilDecision(
            id: UUID(), sessionID: session.id, taskID: taskID,
            question: taskDescription,
            winningProposal: finalWinner,
            runnerUp: tallyResult.runnerUp,
            finalScore: tallyResult.winnerScore,
            agreementScore: tallyResult.agreementScore,
            wasAutoResolved: tallyResult.agreementScore >= 0.5,
            timestamp: Date()
        )
        persistDecision(decision)

        // Post council decision to timeline
        let winnerPersonality = personalityRegistry.personality(id: tallyResult.winner)
        let decisionMsg = TaskMessage(taskID: taskID, content: "\(winnerPersonality?.name ?? tallyResult.winner) won (\(String(format: "%.1f", tallyResult.winnerScore))/10)", sender: .system, messageType: .text)
        decisionMsg.timelineEventTypeRaw = TimelineEventType.councilDecision.rawValue
        if let wp = winnerPersonality {
            decisionMsg.personalityID = wp.id
            decisionMsg.personalityName = wp.name
            decisionMsg.personalityEmoji = personalityEmoji(for: wp)
            decisionMsg.personalityCategory = wp.category.rawValue
        }
        decisionMsg.councilSessionID = session.id
        decisionMsg.councilScore = tallyResult.winnerScore
        decisionMsg.councilRoundCount = session.roundNumber
        decisionMsg.isRead = false
        self.modelContext.insert(decisionMsg)
        try? self.modelContext.save()

        // 1a. Update personality confidence based on council outcome
        let winnerID = tallyResult.winner
        for personalityID in session.assignedPersonalityIDs {
            let isWinner = personalityID == winnerID
            personalityRegistry.recordUsage(id: personalityID, success: isWinner)
            personalityRegistry.updateConfidence(id: personalityID, delta: isWinner ? 0.02 : -0.01)
        }

        // 6. Transition to executing
        session.phase = .executing
        auditLedger?.record(.councilCompleted(sessionID: session.id, costCents: session.costCents, rounds: session.roundNumber), taskID: nil, personalityID: nil, modelID: nil)
        try? modelContext.save()

        isRunning = false
    }

    // MARK: - Phase Implementations

    private func runProposalPhase(session: CouncilSession, taskContext: String, modelContext: ModelContext) async {
        session.phase = .proposing
        try? modelContext.save()

        // Resolve personalities up front so the task group closure only captures Sendable values
        let personalities: [AgentPersonality] = session.assignedPersonalityIDs.compactMap {
            personalityRegistry.personality(id: $0)
        }
        for personality in personalities {
            await generateProposal(
                personality: personality,
                taskContext: taskContext,
                session: session
            )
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

        // Brain unification Phase A: Record routing decision
        await recordCouncilRoutingDecision(
            personalityID: personality.id,
            personalityName: personality.name,
            provider: result.provider,
            model: result.model,
            routingReasoning: result.routingReasoning,
            councilSessionID: session.id,
            taskID: session.taskID,
            purpose: "council_proposal"
        )

        let msg = TaskMessage(taskID: session.taskID, content: result.output, sender: .ai, messageType: .text)
        msg.timelineEventTypeRaw = TimelineEventType.councilProposal.rawValue
        msg.isCollapsible = true
        msg.personalityID = personality.id
        msg.personalityName = personality.name
        msg.personalityEmoji = personalityEmoji(for: personality)
        msg.personalityCategory = personality.category.rawValue
        msg.councilSessionID = session.id
        msg.expandedContent = result.output
        msg.providerRaw = result.provider
        msg.modelRaw = result.model
        msg.isRead = false
        modelContext.insert(msg)
        try? modelContext.save()
    }

    private func runDebatePhase(session: CouncilSession, modelContext: ModelContext) async {
        session.phase = .debating
        try? modelContext.save()

        for round in 1...session.maxRounds {
            // 1b. Budget check — skip remaining rounds if cost exceeded
            if session.costCents >= session.budgetCents {
                logger.info("Budget exceeded (\(session.costCents)/\(session.budgetCents)¢), ending debate early")
                break
            }

            session.roundNumber = round
            try? modelContext.save()

            for personalityID in session.assignedPersonalityIDs {
                guard let personality = personalityRegistry.personality(id: personalityID) else { continue }
                await generateCritique(personality: personality, session: session)
            }

            // Check early exit: if proposals are converging
            let sessionID = session.id
            let proposalType = TimelineEventType.councilProposal.rawValue
            let proposalDescriptor = FetchDescriptor<TaskMessage>(
                predicate: #Predicate { $0.councilSessionID == sessionID && $0.timelineEventTypeRaw == proposalType },
                sortBy: [SortDescriptor(\TaskMessage.createdAt)]
            )
            let proposals = (try? self.modelContext.fetch(proposalDescriptor)) ?? []
            if proposals.count > 1 {
                // Simple heuristic: if critiques are getting shorter, agreement is growing
                let critiqueType = TimelineEventType.councilCritique.rawValue
                let critiqueDescriptor = FetchDescriptor<TaskMessage>(
                    predicate: #Predicate { $0.councilSessionID == sessionID && $0.timelineEventTypeRaw == critiqueType },
                    sortBy: [SortDescriptor(\TaskMessage.createdAt)]
                )
                let critiques = (try? self.modelContext.fetch(critiqueDescriptor)) ?? []
                let lastRoundCritiques = critiques.suffix(session.assignedPersonalityIDs.count)
                let avgLength = lastRoundCritiques.map(\.content.count).reduce(0, +) / max(1, lastRoundCritiques.count)
                if avgLength < 200 && round >= 2 { break } // Short critiques = convergence
            }
        }
    }

    private func generateCritique(personality: AgentPersonality, session: CouncilSession) async {
        let sessionID = session.id
        let contextDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.councilSessionID == sessionID },
            sortBy: [SortDescriptor(\TaskMessage.createdAt)]
        )
        let allMessages = (try? modelContext.fetch(contextDescriptor)) ?? []
        let recentMessages = Array(allMessages.suffix(20))
        let context = recentMessages.map { "[\($0.personalityName.isEmpty ? "System" : $0.personalityName)] \($0.content)" }.joined(separator: "\n\n")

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

        // Brain unification Phase A: Record routing decision
        await recordCouncilRoutingDecision(
            personalityID: personality.id,
            personalityName: personality.name,
            provider: result.provider,
            model: result.model,
            routingReasoning: result.routingReasoning,
            councilSessionID: session.id,
            taskID: session.taskID,
            purpose: "council_critique"
        )

        let msg = TaskMessage(taskID: session.taskID, content: result.output, sender: .ai, messageType: .text)
        msg.timelineEventTypeRaw = TimelineEventType.councilCritique.rawValue
        msg.isCollapsible = true
        msg.personalityID = personality.id
        msg.personalityName = personality.name
        msg.personalityEmoji = personalityEmoji(for: personality)
        msg.personalityCategory = personality.category.rawValue
        msg.councilSessionID = session.id
        msg.expandedContent = result.output
        msg.providerRaw = result.provider
        msg.modelRaw = result.model
        msg.isRead = false
        modelContext.insert(msg)
        try? modelContext.save()
    }

    private func runVotingPhase(session: CouncilSession, modelContext: ModelContext) async -> TallyResult? {
        session.phase = .voting
        try? modelContext.save()

        var allVotes: [CouncilVote] = []
        let sessionID = session.id
        let proposalType = TimelineEventType.councilProposal.rawValue
        let proposalDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.councilSessionID == sessionID && $0.timelineEventTypeRaw == proposalType },
            sortBy: [SortDescriptor(\TaskMessage.createdAt)]
        )
        let proposalMessages = (try? self.modelContext.fetch(proposalDescriptor)) ?? []
        let proposalAuthors = proposalMessages.map(\.personalityID)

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
        auditLedger?.record(.councilVoteCompleted(sessionID: session.id, winnerPersonalityID: result.winner, agreementScore: result.agreementScore), taskID: nil, personalityID: nil, modelID: nil)

        // Post vote result to timeline
        let voteMsg = TaskMessage(taskID: session.taskID, content: "VOTE RESULT: \(result.winner) wins (\(String(format: "%.1f", result.winnerScore))/10, \(Int(result.agreementScore * 100))% agreement) — \(result.resolution.rawValue)", sender: .system, messageType: .text)
        voteMsg.timelineEventTypeRaw = TimelineEventType.councilVote.rawValue
        voteMsg.councilSessionID = session.id
        voteMsg.isRead = false
        self.modelContext.insert(voteMsg)
        try? self.modelContext.save()

        return result
    }

    private func generateVotes(voter: AgentPersonality, proposalAuthors: [String], session: CouncilSession) async -> [CouncilVote] {
        let sessionID = session.id
        let contextDescriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate { $0.councilSessionID == sessionID },
            sortBy: [SortDescriptor(\TaskMessage.createdAt)]
        )
        let allSessionMessages = (try? modelContext.fetch(contextDescriptor)) ?? []
        let recentMessages = Array(allSessionMessages.suffix(30))
        let context = recentMessages.map { "[\($0.personalityName.isEmpty ? "System" : $0.personalityName)] (\($0.timelineEventTypeRaw)) \($0.content)" }.joined(separator: "\n\n")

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
        
        // Brain unification Phase A: Record routing decision for voting
        await recordCouncilRoutingDecision(
            personalityID: voter.id,
            personalityName: voter.name,
            provider: result.provider,
            model: result.model,
            routingReasoning: result.routingReasoning,
            councilSessionID: session.id,
            taskID: session.taskID,
            purpose: "council_vote"
        )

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
        let routingReasoning: String?  // Brain unification Phase A: trace routing decisions
    }

    private func callLLM(prompt: String, personality: AgentPersonality) async -> LLMResult? {
        // Brain unification Phase A: Use ModelOrchestrator for routing decisions
        var selectedProvider: String?
        var selectedModel: String?
        var routingReasoning: String?
        
        if let orchestrator = modelOrchestrator {
            // Use step-aware routing for council calls (analysis type, medium complexity)
            let selection = await orchestrator.selectModelForStepExecution(
                stepType: .analysis,
                complexity: .medium,
                personalityID: personality.id,
                preferredModelID: personality.bestModelID,
                forceLocal: false
            )
            
            if selection.provider != "none" {
                selectedProvider = selection.provider
                selectedModel = selection.model
                routingReasoning = selection.reasoning
                logger.info("Council routing (personality=\(personality.id)): \(selection.provider):\(selection.model) | \(selection.reasoning)")
            }
        }
        
        // Build preferred model tuple for FallbackChainExecutor (execution adapter)
        var preferred: (provider: LLMProvider, model: String, apiKey: String)?
        if let providerStr = selectedProvider,
           let provider = LLMProvider(rawValue: providerStr),
           let model = selectedModel {
            let apiKey: String
            if provider == .ollama || provider == .bitnet {
                apiKey = ""
            } else if let keychainKey = provider.apiKeychainKey,
                      let key = KeychainHelper.load(key: keychainKey) {
                apiKey = key
            } else {
                apiKey = ""
            }
            preferred = (provider, model, apiKey)
        } else if let calibration = calibrationEngine,
                  let bestOption = calibration.bestModel(for: personality.id) {
            // Fallback to calibration if ModelOrchestrator unavailable
            let apiKey: String
            if bestOption.provider == .ollama || bestOption.provider == .bitnet {
                apiKey = ""
            } else if let keychainKey = bestOption.provider.apiKeychainKey,
                      let key = KeychainHelper.load(key: keychainKey) {
                apiKey = key
            } else {
                apiKey = ""
            }
            preferred = (bestOption.provider, bestOption.model, apiKey)
            logger.info("Calibration fallback: using \(bestOption.provider.rawValue):\(bestOption.model) for \(personality.id)")
        }

        // Try FallbackChainExecutor first (with unified routing decision)
        if let executor = fallbackExecutor {
            if let result = try? await executor.execute(
                prompt: prompt,
                stepType: .analysis,
                preferred: preferred,
                label: personality.id,
                skipQualityGate: true
            ) {
                let llmResult = LLMResult(
                    output: result.output,
                    provider: result.provider.rawValue,
                    model: result.model,
                    routingReasoning: routingReasoning
                )
                accumulateCost(promptChars: prompt.count, outputChars: result.output.count)
                return llmResult
            }
        }

        // Fallback to Ollama (use routing decision or calibrated bestModelID)
        if let ollama = ollamaService, ollama.isRunning {
            let models = ollama.installedModels
            let modelName: String
            if let selected = selectedModel, selectedProvider == "ollama" {
                modelName = selected
            } else {
                modelName = personality.bestModelID ?? models.first?.name ?? "llama3"
            }
            if let response = try? await ollama.generate(model: modelName, prompt: prompt, system: personality.systemPrompt) {
                let llmResult = LLMResult(
                    output: response.response,
                    provider: "ollama",
                    model: modelName,
                    routingReasoning: routingReasoning
                )
                accumulateCost(promptChars: prompt.count, outputChars: response.response.count)
                return llmResult
            }
        }

        // 1d. Track failures per personality
        failureCounts[personality.id, default: 0] += 1
        if failureCounts[personality.id, default: 0] >= 3 {
            logger.warning("Personality \(personality.id) failed 3+ times, removing from session")
            activeSession?.assignedPersonalityIDs.removeAll { $0 == personality.id }
        }

        return nil
    }

    // 1b. Cost accumulation — heuristic: (promptChars + outputChars) / 4 tokens, at 0.3¢ per 1K tokens
    private func accumulateCost(promptChars: Int, outputChars: Int) {
        let tokenEstimate = (promptChars + outputChars) / 4
        let costCents = tokenEstimate * 3 / 10000
        activeSession?.costCents += max(1, costCents) // minimum 1 cent per call
    }

    // MARK: - Session Recovery (Chunk 2a)

    func resetIfStale() {
        if isRunning {
            logger.warning("Council orchestrator was still marked as running — resetting")
            isRunning = false
            activeSession = nil
        }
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

    // MARK: - Anti-Groupthink Detection

    struct GroupthinkAnalysis: Sendable {
        let isShallow: Bool      // All proposals < 500 chars
        let isSimilar: Bool      // Average Jaccard similarity > 0.7
        let shouldTriggerDiscovery: Bool  // Both flags true
    }

    func detectGroupthink(proposals: [TaskMessage]) -> GroupthinkAnalysis {
        guard proposals.count >= 2 else {
            return GroupthinkAnalysis(isShallow: false, isSimilar: false, shouldTriggerDiscovery: false)
        }

        // Check reasoning depth
        let avgLength = proposals.map(\.content.count).reduce(0, +) / proposals.count
        let isShallow = avgLength < 500

        // Check answer similarity (Jaccard on word sets)
        let wordSets = proposals.map { proposal -> Set<String> in
            Set(proposal.content.lowercased()
                .components(separatedBy: .alphanumerics.inverted)
                .filter { $0.count > 3 })  // Skip small words
        }

        var totalSimilarity: Double = 0
        var pairCount = 0
        for i in 0..<wordSets.count {
            for j in (i+1)..<wordSets.count {
                let intersection = wordSets[i].intersection(wordSets[j]).count
                let union = wordSets[i].union(wordSets[j]).count
                let jaccard = union > 0 ? Double(intersection) / Double(union) : 0
                totalSimilarity += jaccard
                pairCount += 1
            }
        }
        let avgSimilarity = pairCount > 0 ? totalSimilarity / Double(pairCount) : 0
        let isSimilar = avgSimilarity > 0.7

        return GroupthinkAnalysis(
            isShallow: isShallow,
            isSimilar: isSimilar,
            shouldTriggerDiscovery: isShallow && isSimilar
        )
    }

    // MARK: - Brain Unification Phase A: Routing Traceability
    
    @MainActor
    private func recordCouncilRoutingDecision(
        personalityID: String,
        personalityName: String,
        provider: String,
        model: String,
        routingReasoning: String?,
        councilSessionID: UUID,
        taskID: UUID,
        purpose: String
    ) async {
        guard let persistence = decisionPersistence else { return }
        
        let reasoning = routingReasoning ?? "Council routing (personality=\(personalityID))"
        let record = DecisionRecord(
            initiator: "council_orchestrator",
            sourceCommand: "Council \(purpose) for personality \(personalityName) (\(personalityID))",
            chosenProvider: provider,
            chosenModel: model,
            alternativesConsidered: [],
            selectionReasoning: reasoning,
            modelExecutionMode: provider == "ollama" || provider == "bitnet" ? "local" : "cloud",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.7,
            reasoningSummary: "Council \(purpose) routing decision",
            confidenceSource: "model",
            fallbackUsed: false,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: ["council_session:\(councilSessionID.uuidString)", "task:\(taskID.uuidString)", "personality:\(personalityID)"]
        )
        
        let shouldPersist = persistence.shouldPersist(record)
        let recordWithPersist = record.with(shouldPersist: shouldPersist)
        await persistence.persist(recordWithPersist)
    }

    // MARK: - Helpers

    private func personalityEmoji(for personality: AgentPersonality) -> String {
        switch personality.category {
        case .ideation: return "✍️"
        case .engineering: return "🏗️"
        case .research: return "🔬"
        case .strategy: return "📊"
        case .qualityControl: return "🔍"
        }
    }
}
