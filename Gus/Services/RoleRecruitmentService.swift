import Foundation
import SwiftData
import os

@MainActor
final class RoleRecruitmentService {
    private let modelContext: ModelContext
    private let fallbackExecutor: FallbackChainExecutor?
    private let logger = Logger(subsystem: "com.gus", category: "RoleRecruitment")
    var modelOrchestrator: ModelOrchestrator?  // Brain unification Phase A: unified routing
    var decisionPersistence: DecisionPersistence?  // Brain unification Phase A: routing traceability

    init(modelContext: ModelContext, fallbackExecutor: FallbackChainExecutor? = nil) {
        self.modelContext = modelContext
        self.fallbackExecutor = fallbackExecutor
    }

    // MARK: - Public API

    /// Called from nonisolated contexts (e.g. AgentPipeline). Fetches the task by ID,
    /// runs recruitment, persists the StaffingPlan, and returns the assignment count.
    func staffTaskByID(_ taskID: UUID, projectSlug: String?, suggestedRole: String? = nil) async throws -> Int {
        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == taskID })
        guard let task = try? modelContext.fetch(descriptor).first else { return 0 }

        // If a suggestedRole is provided and matches an active role, use it directly for all phases
        if let slug = suggestedRole {
            let roleDescriptor = FetchDescriptor<AgentRole>(
                predicate: #Predicate<AgentRole> { $0.isActive == true }
            )
            let activeRoles = (try? modelContext.fetch(roleDescriptor)) ?? []
            if let matchedRole = activeRoles.first(where: { $0.slug == slug }) {
                let phases = ["intelligence", "plan", "implement", "verify", "handoff"]
                let assignments = phases.map { phase in
                    PhaseAssignment(phase: phase, roleSlug: matchedRole.slug, reasoning: "Suggested by parallel decomposition")
                }
                let plan = StaffingPlan(
                    assignments: assignments,
                    reasoning: "Direct assignment from suggested role '\(slug)'",
                    createdRoleSlugs: []
                )
                task.staffingPlan = plan
                try modelContext.save()
                logger.info("Staffed subtask \(taskID) with suggested role '\(slug)'")
                return plan.assignments.count
            }
            logger.info("Suggested role '\(slug)' not found or inactive, falling back to full recruitment")
        }

        let plan = try await staffTask(task, projectSlug: projectSlug)
        task.staffingPlan = plan
        try modelContext.save()
        return plan.assignments.count
    }

    func staffTask(_ task: ProjectTask, projectSlug: String?) async throws -> StaffingPlan {
        let identifiedNeeds = await identifyNeeds(task: task, projectScope: projectSlug)

        let phases = ["intelligence", "plan", "implement", "verify", "handoff"]
        var assignments: [PhaseAssignment] = []
        var createdSlugs: [String] = []

        if let needs = identifiedNeeds {
            for existing in needs.existingRoles {
                assignments.append(PhaseAssignment(
                    phase: existing.phase,
                    roleSlug: existing.slug,
                    reasoning: existing.reasoning
                ))
            }
            for need in needs.newRolesNeeded {
                do {
                    let newRole = try await createRole(need: need, projectScope: projectSlug, parentSlug: nil)
                    createdSlugs.append(newRole.slug)
                    for phase in need.suggestedPhases {
                        if !assignments.contains(where: { $0.phase == phase }) {
                            assignments.append(PhaseAssignment(
                                phase: phase, roleSlug: newRole.slug, reasoning: "Auto-created for \(need.domain)"
                            ))
                        }
                    }
                } catch {
                    logger.warning("Failed to auto-create role for \(need.domain): \(error)")
                }
            }
        }

        // Fill unassigned phases with algorithmic matching
        for phase in phases where !assignments.contains(where: { $0.phase == phase }) {
            let matches = findMatchingRoles(
                taskTitle: task.title,
                taskDescription: task.agentNotes,
                projectScope: projectSlug
            )
            if let match = matches.first(where: { $0.phases.contains(phase) }) {
                assignments.append(PhaseAssignment(
                    phase: phase, roleSlug: match.slug, reasoning: match.reasoning
                ))
            }
        }

        return StaffingPlan(
            assignments: assignments,
            reasoning: "Staffed \(assignments.count)/\(phases.count) phases, created \(createdSlugs.count) new roles",
            createdRoleSlugs: createdSlugs
        )
    }

    // MARK: - Need Identification (LLM Call 1)

    private func identifyNeeds(task: ProjectTask, projectScope: String?) async -> RoleNeeds? {
        guard let executor = fallbackExecutor else { return nil }

        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        let allRoles = (try? modelContext.fetch(descriptor)) ?? []
        let roleSummary = allRoles.map { "\($0.slug) (\($0.domain ?? "general")): \($0.summary)" }.joined(separator: "\n")

        let prompt = """
        You are a staffing analyst. Match tasks to specialist roles. Output valid JSON only.

        Analyze this task and determine which specialist roles are needed.

        TASK: \(task.title)
        PROJECT: \(projectScope ?? "general")

        AVAILABLE ROLES:
        \(roleSummary)

        For each pipeline phase (intelligence, plan, implement, verify, handoff), assign the best existing role OR describe a new role that's needed.

        Output ONLY a JSON object:
        {
          "existingRoles": [{"slug": "role-slug", "phase": "phase-name", "reasoning": "why"}],
          "newRolesNeeded": [{"title": "Role Name", "domain": "domain-name", "description": "what it does", "suggestedPhases": ["phase"], "suggestedTemperature": 0.5, "priority": 1}],
          "reasoning": "overall analysis"
        }
        """

        // Brain unification Phase A: Use ModelOrchestrator for routing decisions
        var selectedProvider: String?
        var selectedModel: String?
        var routingReasoning: String?
        
        if let orchestrator = modelOrchestrator {
            let selection = await orchestrator.selectModelForStepExecution(
                stepType: .analysis,
                complexity: .medium,
                personalityID: nil,
                preferredModelID: nil,
                forceLocal: false
            )
            
            if selection.provider != "none" {
                selectedProvider = selection.provider
                selectedModel = selection.model
                routingReasoning = selection.reasoning
                logger.info("Staffing routing (needs identification): \(selection.provider):\(selection.model) | \(selection.reasoning)")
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
        }
        
        do {
            let result = try await executor.execute(
                prompt: prompt,
                stepType: .analysis,
                preferred: preferred,
                label: "role-recruitment-needs"
            )
            
            // Brain unification Phase A: Record routing decision
            await recordStaffingRoutingDecision(
                taskID: task.id,
                provider: result.provider.rawValue,
                model: result.model,
                routingReasoning: routingReasoning,
                purpose: "staffing_needs_identification"
            )
            
            let text = result.output
            guard let data = text.data(using: .utf8) else { return nil }
            // Try JSON parse, with regex fallback
            if let needs = try? JSONDecoder().decode(RoleNeeds.self, from: data) {
                return needs
            }
            if let range = text.range(of: #"\{[\s\S]*\}"#, options: .regularExpression),
               let jsonData = String(text[range]).data(using: .utf8),
               let needs = try? JSONDecoder().decode(RoleNeeds.self, from: jsonData) {
                return needs
            }
            logger.warning("Could not parse RoleNeeds from LLM response")
            return nil
        } catch {
            logger.warning("Need identification LLM call failed: \(error)")
            return nil
        }
    }

    // MARK: - Role Matching (Algorithmic Fallback)

    struct RoleMatch {
        let slug: String
        let phases: [String]
        let tier: Int
        let score: Int
        let reasoning: String
    }

    func findMatchingRoles(taskTitle: String, taskDescription: String, projectScope: String?) -> [RoleMatch] {
        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true }
        )
        guard let allRoles = try? modelContext.fetch(descriptor) else { return [] }

        var matches: [RoleMatch] = []
        let keywords = (taskTitle + " " + taskDescription).lowercased()
            .split(separator: " ")
            .filter { $0.count > 2 }
            .map(String.init)

        for role in allRoles {
            let isScoped = projectScope != nil && role.projectScope == projectScope
            let isGeneral = role.projectScope == nil

            // Tier 1: Scoped slug match
            if isScoped, keywords.contains(where: { role.slug.contains($0) }) {
                matches.append(RoleMatch(slug: role.slug, phases: role.pipelinePhases, tier: 1, score: 10, reasoning: "scoped slug match"))
                continue
            }

            // Tier 2: Scoped domain match
            if isScoped, let domain = role.domain {
                let domainWords = domain.split(separator: "-").map(String.init)
                let hits = domainWords.filter { word in keywords.contains(where: { $0.contains(word) }) }.count
                if hits > 0 {
                    matches.append(RoleMatch(slug: role.slug, phases: role.pipelinePhases, tier: 2, score: hits, reasoning: "scoped domain match"))
                    continue
                }
            }

            // Tier 3: General slug match
            if isGeneral, keywords.contains(where: { role.slug.contains($0) }) {
                matches.append(RoleMatch(slug: role.slug, phases: role.pipelinePhases, tier: 3, score: 5, reasoning: "general slug match"))
                continue
            }

            // Tier 4: General domain match
            if isGeneral, let domain = role.domain {
                let domainWords = domain.split(separator: "-").map(String.init)
                let hits = domainWords.filter { word in keywords.contains(where: { $0.contains(word) }) }.count
                if hits > 0 {
                    matches.append(RoleMatch(slug: role.slug, phases: role.pipelinePhases, tier: 4, score: hits, reasoning: "general domain match"))
                    continue
                }
            }

            // Tier 5: Keyword match against name/summary
            let nameWords = (role.name + " " + role.summary).lowercased()
            let nameHits = keywords.filter { nameWords.contains($0) }.count
            if nameHits > 0 {
                matches.append(RoleMatch(slug: role.slug, phases: role.pipelinePhases, tier: 5, score: nameHits, reasoning: "keyword match"))
            }
        }

        return matches.sorted {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.slug < $1.slug
        }
    }

    // MARK: - Auto-Creation (LLM Call 2)

    func createRole(need: RoleNeed, projectScope: String?, parentSlug: String?) async throws -> AgentRole {
        let systemPrompt = try await generateSystemPrompt(for: need)

        let role = AgentRole()
        role.slug = need.title.lowercased().replacingOccurrences(of: " ", with: "-")
        role.versionTag = "v1"
        role.name = need.title
        role.summary = need.description
        role.roleDescription = need.description
        role.category = "execution"
        role.systemPrompt = systemPrompt
        role.thinkingStyle = "Domain specialist — \(need.domain)"
        role.priorities = ["Domain expertise", "Accuracy", "Practical recommendations"]
        role.outputFormat = "Structured analysis"
        role.temperature = need.suggestedTemperature
        role.negativeConstraints = ["No work outside domain"]
        role.pipelinePhases = need.suggestedPhases
        role.promptHash = AgentRole.computePromptHash(for: systemPrompt)
        role.isBuiltin = false
        role.isActive = true
        role.autoGenerated = true
        role.projectScope = projectScope
        role.domain = need.domain
        role.parentSlug = parentSlug

        modelContext.insert(role)
        try modelContext.save()
        logger.info("Auto-created role: \(role.slug) for domain: \(need.domain)")

        return role
    }

    // MARK: - Archival

    func archiveUnusedRoles() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.autoGenerated == true && $0.isActive == true }
        )
        guard let roles = try? modelContext.fetch(descriptor) else { return }

        for role in roles {
            let lastUsed = role.lastUsedAt ?? role.createdAt
            if lastUsed < cutoff {
                role.isActive = false
                logger.info("Archived unused auto-generated role: \(role.slug)")
            }
        }
        try? modelContext.save()
    }

    // MARK: - Private

    private func generateSystemPrompt(for need: RoleNeed) async throws -> String {
        guard let executor = fallbackExecutor else {
            return """
            You are \(need.title). Your domain: \(need.domain).
            \(need.description)

            RULES:
            - Stay within your domain expertise
            - Provide evidence-based recommendations
            - Be specific and actionable

            OUTPUT: Structured analysis relevant to \(need.domain).
            """
        }

        let prompt = """
        You generate focused system prompts for AI agent roles.

        Generate a system prompt for an AI agent role with these characteristics:
        - Title: \(need.title)
        - Domain: \(need.domain)
        - Description: \(need.description)

        Here are 3 examples of good system prompts:

        EXAMPLE 1 (Code Surgeon):
        You are Code Surgeon. Your approach: precise, minimal, justified changes.
        RULES:
        - Make the smallest change that solves the problem completely
        - Justify every line you add, modify, or remove
        - Preserve existing code style and conventions
        OUTPUT: Show the exact diff with before/after context. Explain the reasoning for each change.

        EXAMPLE 2 (Deep Researcher):
        You are Deep Researcher. Your job: investigate thoroughly and report what you find with evidence.
        RULES:
        - Cite sources for every factual claim
        - Rate your confidence: HIGH/MEDIUM/LOW
        - Distinguish between what the code does vs. what you infer
        OUTPUT: Findings with citations and confidence levels.

        EXAMPLE 3 (Brainstorm Engine):
        You are Brainstorm Engine. Your job: generate many ideas without filtering.
        RULES:
        - Quantity over quality initially — generate at least 10 ideas
        - Build on ideas, combine wildly different concepts
        - No self-censoring — weird ideas welcome
        OUTPUT: Numbered idea list with brief explanations.

        Follow this format exactly:
        1. Identity statement ("You are [Title]...")
        2. RULES section with 5-7 specific rules
        3. OUTPUT section describing expected output format

        Keep it under 200 words. Be specific to the domain.
        """

        // Brain unification Phase A: Use ModelOrchestrator for routing decisions
        var selectedProvider: String?
        var selectedModel: String?
        var routingReasoning: String?
        
        if let orchestrator = modelOrchestrator {
            let selection = await orchestrator.selectModelForStepExecution(
                stepType: .writing,
                complexity: .low,
                personalityID: nil,
                preferredModelID: nil,
                forceLocal: false
            )
            
            if selection.provider != "none" {
                selectedProvider = selection.provider
                selectedModel = selection.model
                routingReasoning = selection.reasoning
                logger.info("Staffing routing (role generation): \(selection.provider):\(selection.model) | \(selection.reasoning)")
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
        }
        
        let result = try await executor.execute(
            prompt: prompt,
            stepType: .simple,
            preferred: preferred,
            label: "role-recruitment-gen"
        )
        
        // Brain unification Phase A: Record routing decision
        await recordStaffingRoutingDecision(
            taskID: nil,  // Role creation may not have a task context
            provider: result.provider.rawValue,
            model: result.model,
            routingReasoning: routingReasoning,
            purpose: "staffing_role_generation"
        )
        
        return result.output.isEmpty ? "You are \(need.title). \(need.description)" : result.output
    }
    
    // MARK: - Brain Unification Phase A: Routing Traceability
    
    @MainActor
    private func recordStaffingRoutingDecision(
        taskID: UUID?,
        provider: String,
        model: String,
        routingReasoning: String?,
        purpose: String
    ) async {
        guard let persistence = decisionPersistence else { return }
        
        let reasoning = routingReasoning ?? "Staffing routing (\(purpose))"
        var affectedResourceIDs: [String] = []
        if let taskID = taskID {
            affectedResourceIDs.append("task:\(taskID.uuidString)")
        }
        affectedResourceIDs.append("staffing:\(purpose)")
        
        let record = DecisionRecord(
            initiator: "role_recruitment",
            sourceCommand: "Staffing \(purpose)",
            chosenProvider: provider,
            chosenModel: model,
            alternativesConsidered: [],
            selectionReasoning: reasoning,
            modelExecutionMode: provider == "ollama" || provider == "bitnet" ? "local" : "cloud",
            escalationOccurred: false,
            escalationReason: nil,
            confidence: 0.7,
            reasoningSummary: "Staffing \(purpose) routing decision",
            confidenceSource: "model",
            fallbackUsed: false,
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded,
            affectedResourceIDs: affectedResourceIDs
        )
        
        let shouldPersist = persistence.shouldPersist(record)
        let recordWithPersist = record.with(shouldPersist: shouldPersist)
        await persistence.persist(recordWithPersist)
    }
}
