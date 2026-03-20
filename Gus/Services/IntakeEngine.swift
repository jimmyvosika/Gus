import Foundation
import SwiftData
import os

/// Generates contextual Q&A questions and determines task scope using LLM.
///
/// The IntakeEngine is the brain of the task intake system. Given a task description
/// and project context, it asks the LLM to generate smart multiple-choice questions,
/// then uses the answers to determine scope, deliverables, and success criteria.
///
/// Question generation happens in rounds (max 3, 2-3 questions each). The engine
/// auto-fills questions when the project context already contains the answer.
@MainActor
final class IntakeEngine: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "IntakeEngine")
    private let cognitiveEngine: CognitiveEngine?
    private let preferredModelID: String?

    /// Maximum number of Q&A rounds before forcing scope determination
    let maxRounds = 3
    /// Maximum questions per round
    let questionsPerRound = 3

    /// Optional preference engine — when set, its preferences are injected into question prompts
    var preferenceEngine: PreferenceInferenceEngine?

    init(
        modelContext: ModelContext,
        ollamaService: OllamaService? = nil,
        modelRouter: ModelRouter? = nil,
        fallbackExecutor: FallbackChainExecutor? = nil,
        policyEngine: PolicyEngine? = nil,
        preferredModelID: String? = nil
    ) {
        self.modelContext = modelContext
        self.preferredModelID = preferredModelID
        if let ollamaService {
            let orchestrator = ModelOrchestrator(
                ollamaService: ollamaService,
                modelRouter: modelRouter,
                fallbackExecutor: fallbackExecutor
            )
            let safetyGateway = SafetyGateway(policyEngine: policyEngine)
            let skillEngine = SkillEngine(skillRouter: EmailSkillRouter())
            let verifierLayer = VerifierLayer(modelOrchestrator: orchestrator)
            let persistence = DecisionPersistence(modelContext: modelContext)
            self.cognitiveEngine = CognitiveEngine(
                modelOrchestrator: orchestrator,
                safetyGateway: safetyGateway,
                skillEngine: skillEngine,
                verifierLayer: verifierLayer,
                decisionPersistence: persistence
            )
        } else {
            self.cognitiveEngine = nil
        }
    }

    // MARK: - Question Generation

    /// Generate contextual questions for the current round.
    ///
    /// - Parameters:
    ///   - taskDescription: What the user wants to build
    ///   - projectContext: Scanned project folder context
    ///   - previousAnswers: Answered questions from prior rounds
    ///   - round: Current round number (1-based)
    ///   - taskID: The ProjectTask ID to associate questions with
    /// - Returns: Array of `IntakeQuestion` models (not yet inserted into SwiftData)
    func generateQuestions(
        taskDescription: String,
        projectContext: ProjectContext,
        previousAnswers: [IntakeQuestion],
        round: Int,
        taskID: UUID,
        projectID: UUID? = nil,
        projectName: String? = nil,
        attachmentSummaries: [String] = []
    ) async throws -> [IntakeQuestion] {
        let prompt = buildQuestionPrompt(
            taskDescription: taskDescription,
            projectContext: projectContext,
            previousAnswers: previousAnswers,
            round: round,
            projectID: projectID,
            attachmentSummaries: attachmentSummaries
        )

        let response = try await callLLM(
            prompt: prompt,
            purpose: "generate_questions",
            taskTitle: taskDescription,
            projectName: projectName,
            taskSpec: nil,
            attachmentSummaries: attachmentSummaries,
            projectIntelSnippets: projectIntelSnippets(from: projectContext),
            taskID: taskID
        )
        let parsed = parseQuestionResponse(response, taskID: taskID, round: round)

        logger.info("Generated \(parsed.count) questions for round \(round)")
        return parsed
    }

    // MARK: - Scope Determination

    /// Determine the task scope, deliverables, and success criteria from Q&A.
    ///
    /// Called after all Q&A rounds are complete (or user skipped).
    func determineScope(
        taskDescription: String,
        projectContext: ProjectContext,
        answers: [IntakeQuestion],
        additionalContext: String = "",
        projectName: String? = nil,
        existingTaskSpec: TaskSpec? = nil,
        taskID: UUID? = nil,
        attachmentSummaries: [String] = []
    ) async throws -> TaskSpec {
        let prompt = buildScopePrompt(
            taskDescription: taskDescription,
            projectContext: projectContext,
            answers: answers,
            additionalContext: additionalContext,
            attachmentSummaries: attachmentSummaries
        )

        let response = try await callLLM(
            prompt: prompt,
            purpose: "determine_scope",
            taskTitle: taskDescription,
            projectName: projectName,
            taskSpec: existingTaskSpec,
            attachmentSummaries: attachmentSummaries,
            projectIntelSnippets: projectIntelSnippets(from: projectContext),
            taskID: taskID
        )
        let spec = parseScopeResponse(response)

        logger.info("Determined scope: \(spec.scope.rawValue), \(spec.estimatedMinutes) min, \(spec.deliverables.count) deliverables")
        return spec
    }

    // MARK: - Round Control

    /// Whether we should ask another round of questions.
    ///
    /// - Parameters:
    ///   - currentRound: Round just completed (1-based)
    ///   - answers: All answered questions so far
    ///   - skippedAll: User pressed "Skip All"
    ///   - lastRoundWasEmpty: LLM returned 0 questions in the last round (signals "I have enough info")
    func shouldAskMoreQuestions(
        currentRound: Int,
        answers: [IntakeQuestion],
        skippedAll: Bool,
        lastRoundWasEmpty: Bool = false
    ) -> Bool {
        if skippedAll { return false }
        if currentRound >= maxRounds { return false }
        // LLM decided it has enough info
        if lastRoundWasEmpty { return false }
        // If all previous questions were auto-filled, we might not need more
        let manuallyAnswered = answers.filter { $0.isAnswered && !$0.isAutoFilled && !$0.isSkipped }
        // After round 2, if user seems engaged (answered at least 2 manually), continue
        if currentRound >= 2 && manuallyAnswered.count < 2 { return false }
        return true
    }

    // MARK: - Prompt Building

    private func buildQuestionPrompt(
        taskDescription: String,
        projectContext: ProjectContext,
        previousAnswers: [IntakeQuestion],
        round: Int,
        projectID: UUID? = nil,
        attachmentSummaries: [String] = []
    ) -> String {
        var sections: [String] = []

        sections.append("""
        You are helping prepare a task for an AI agent to execute. Generate up to \(questionsPerRound) smart questions to clarify the task scope.

        RULES:
        - Prefer multiple-choice questions with 3-4 concrete options
        - Only ask what you genuinely need — skip questions answered by the context below
        - Each question should map to a specific deliverable or technical decision
        - Include a brief "reason" for each explaining why it matters
        - If the context already implies an answer, set "autoAnswer" and "autoSource"
        - IMPORTANT: If the task is simple enough that no questions are needed, OR if the context and previous answers already provide everything you need, return an EMPTY array []. Do not ask questions just to fill a quota.
        - This is round \(round) of up to \(maxRounds). Only ask questions that will meaningfully improve the execution plan.
        - NEVER ask about file naming conventions unless the user explicitly mentioned naming requirements in their task
        - NEVER ask about file format (jpg, png, etc.) unless the task specifically requires a particular format
        - NEVER ask about filenames for generated output — use descriptive defaults
        - If the answer is something any competent person would know, don't ask — just decide and move on
        - Limit to questions that would genuinely change the execution plan
        - If the USER PREFERENCES section below indicates the user doesn't care about a topic, skip it entirely
        """)

        sections.append("TASK: \(taskDescription)")

        if let knowledge = projectContext.gusKnowledge {
            let capped = String(knowledge.prefix(2000))
            sections.append("PROJECT KNOWLEDGE (gus.md):\n\(capped)")
        }

        if !projectContext.fileTree.isEmpty {
            let files = projectContext.fileTree.prefix(50).joined(separator: "\n")
            sections.append("FILE TREE:\n\(files)")
        }

        if !projectContext.detectedStack.isEmpty {
            sections.append("DETECTED STACK: \(projectContext.detectedStack.joined(separator: ", "))")
        }

        if !projectContext.contextFiles.isEmpty {
            for (name, content) in projectContext.contextFiles.prefix(3) {
                let capped = String(content.prefix(500))
                sections.append("CONTEXT FILE (\(name)):\n\(capped)")
            }
        }

        if !attachmentSummaries.isEmpty {
            sections.append("ATTACHED FILES:\n\(attachmentSummaries.joined(separator: "\n\n"))")
        }

        if !previousAnswers.isEmpty {
            var answerLines: [String] = ["PREVIOUS Q&A:"]
            for q in previousAnswers where q.isAnswered {
                answerLines.append("Q: \(q.question)")
                answerLines.append("A: \(q.resolvedAnswer)")
            }
            sections.append(answerLines.joined(separator: "\n"))
        }

        if let prefEngine = preferenceEngine {
            let prefsText = prefEngine.getPreferencesForPrompt(projectID: projectID)
            if !prefsText.isEmpty {
                sections.append(prefsText)
            }
        }

        sections.append("""
        Return ONLY a JSON array (no markdown, no explanation). Each element:
        {
          "question": "What is the primary goal?",
          "type": "multiple_choice",
          "options": ["Portfolio", "E-commerce", "Blog", "Landing page"],
          "reason": "Determines overall architecture and features",
          "autoAnswer": "",
          "autoSource": ""
        }

        Valid types: "multiple_choice", "free_text", "confirmation"
        For "confirmation", options should be ["Yes", "No"].
        For "free_text", options should be an empty array.
        Set autoAnswer/autoSource only when the context clearly provides the answer.
        """)

        return sections.joined(separator: "\n\n")
    }

    private func buildScopePrompt(
        taskDescription: String,
        projectContext: ProjectContext,
        answers: [IntakeQuestion],
        additionalContext: String = "",
        attachmentSummaries: [String] = []
    ) -> String {
        var sections: [String] = []

        sections.append("""
        Based on the task description and Q&A answers, determine the scope and create a task specification.

        Return ONLY a JSON object (no markdown, no explanation):
        {
          "scope": "quick|overnight|multi_day",
          "estimatedMinutes": 240,
          "deliverables": ["Landing page HTML/CSS", "Contact form"],
          "successCriteria": ["Page loads under 2s", "Form submits correctly"],
          "techDecisions": {"framework": "Next.js", "hosting": "Vercel"},
          "contextSummary": "One sentence about what was learned from project context",
          "userPreferences": {"style": "minimal", "audience": "developers"}
        }

        SCOPE GUIDE:
        - "quick": Simple changes, fixes, small additions (~5 minutes)
        - "overnight": New features, pages, integrations (~1-4 hours)
        - "multi_day": Full builds, redesigns, complex systems (~1-7 days)
        """)

        sections.append("TASK: \(taskDescription)")

        if let knowledge = projectContext.gusKnowledge {
            sections.append("PROJECT KNOWLEDGE: \(String(knowledge.prefix(1000)))")
        }

        if !projectContext.detectedStack.isEmpty {
            sections.append("DETECTED STACK: \(projectContext.detectedStack.joined(separator: ", "))")
        }

        if !answers.isEmpty {
            var answerLines: [String] = ["Q&A ANSWERS:"]
            for q in answers where q.isAnswered || q.isSkipped {
                if q.isSkipped {
                    answerLines.append("Q: \(q.question) — SKIPPED (decide for me)")
                } else {
                    answerLines.append("Q: \(q.question)")
                    answerLines.append("A: \(q.resolvedAnswer)")
                }
            }
            sections.append(answerLines.joined(separator: "\n"))
        }

        if !attachmentSummaries.isEmpty {
            sections.append("ATTACHED FILES:\n\(attachmentSummaries.joined(separator: "\n\n"))")
        }

        let trimmedContext = additionalContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedContext.isEmpty {
            sections.append("USER ADDITIONAL NOTES:\n\(trimmedContext)")
        }

        return sections.joined(separator: "\n\n")
    }

    // MARK: - Response Parsing

    private func parseQuestionResponse(_ response: String, taskID: UUID, round: Int) -> [IntakeQuestion] {
        // Extract JSON array from response (handle potential markdown wrapping)
        let cleaned = extractJSON(from: response)

        guard let data = cleaned.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            logger.warning("Failed to parse question response as JSON array")
            return []
        }

        var questions: [IntakeQuestion] = []

        for (index, dict) in array.prefix(questionsPerRound).enumerated() {
            guard let questionText = dict["question"] as? String else { continue }

            let typeStr = dict["type"] as? String ?? "multiple_choice"
            let type = IntakeQuestionType(rawValue: typeStr) ?? .multipleChoice
            let options = dict["options"] as? [String] ?? []
            let reason = dict["reason"] as? String ?? ""
            let autoAnswer = dict["autoAnswer"] as? String ?? ""
            let autoSource = dict["autoSource"] as? String ?? ""

            let question = IntakeQuestion(
                taskID: taskID,
                question: questionText,
                questionType: type,
                options: options,
                reason: reason,
                round: round,
                sortOrder: index
            )

            // Auto-fill if context provided an answer
            if !autoAnswer.isEmpty && !autoSource.isEmpty {
                question.autoFilledFrom = autoSource
                question.answerText = autoAnswer
                // Try to match to an option
                if let matchIndex = options.firstIndex(where: { $0.lowercased() == autoAnswer.lowercased() }) {
                    question.selectedOptionIndex = matchIndex
                }
                question.isAnswered = true
            }

            questions.append(question)
        }

        return questions
    }

    private func parseScopeResponse(_ response: String) -> TaskSpec {
        let cleaned = extractJSON(from: response)

        guard let data = cleaned.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            logger.warning("Failed to parse scope response, returning defaults")
            return TaskSpec()
        }

        let scopeStr = dict["scope"] as? String ?? "overnight"
        let scope = TaskScope(rawValue: scopeStr) ?? .overnight
        let estimatedMinutes = dict["estimatedMinutes"] as? Int ?? 240
        let deliverables = dict["deliverables"] as? [String] ?? []
        let successCriteria = dict["successCriteria"] as? [String] ?? []
        let techDecisions = dict["techDecisions"] as? [String: String] ?? [:]
        let contextSummary = dict["contextSummary"] as? String ?? ""
        let userPreferences = dict["userPreferences"] as? [String: String] ?? [:]

        return TaskSpec(
            scope: scope,
            estimatedMinutes: estimatedMinutes,
            deliverables: deliverables,
            successCriteria: successCriteria,
            techDecisions: techDecisions,
            contextSummary: contextSummary,
            userPreferences: userPreferences
        )
    }

    /// Extracts JSON from a response that might be wrapped in markdown code fences.
    private func extractJSON(from text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove markdown code fences
        if cleaned.hasPrefix("```json") {
            cleaned = String(cleaned.dropFirst(7))
        } else if cleaned.hasPrefix("```") {
            cleaned = String(cleaned.dropFirst(3))
        }
        if cleaned.hasSuffix("```") {
            cleaned = String(cleaned.dropLast(3))
        }

        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - LLM Call

    /// Calls the cheapest available LLM provider (same strategy as AgentPipeline).
    private func callLLM(
        prompt: String,
        purpose: String,
        taskTitle: String,
        projectName: String?,
        taskSpec: TaskSpec?,
        attachmentSummaries: [String],
        projectIntelSnippets: [String],
        taskID: UUID?
    ) async throws -> String {
        if let cognitiveEngine {
            let context = ContextBuilder.buildFromTaskIntake(
                taskTitle: taskTitle,
                projectName: projectName,
                taskSpecSummary: taskSpec?.contextSummary,
                taskSuccessCriteria: taskSpec?.successCriteria ?? [],
                recentTaskMessages: recentTaskMessages(for: taskID),
                attachmentSummaries: attachmentSummaries,
                projectIntelSnippets: projectIntelSnippets,
                projectID: nil
            )
            let (output, _) = await cognitiveEngine.processTaskInterpretation(
                prompt: prompt,
                context: context,
                purpose: purpose,
                preferredModelID: preferredModelID,
                affectedTaskID: taskID
            )
            if !output.isEmpty {
                return output
            }
            logger.warning("Cognitive task interpretation returned empty output, falling back to legacy provider path")
        }

        // Provider priority: Gemini Flash (cheapest) → OpenAI → Grok → Ollama
        let providerOrder: [(LLMProvider, KeychainHelper.Key?)] = [
            (.gemini, .geminiAPIKey),
            (.openai, .openaiAPIKey),
            (.grok, .grokAPIKey),
        ]

        for (provider, keychainKey) in providerOrder {
            guard let keychainKey,
                  let apiKey = KeychainHelper.load(key: keychainKey),
                  !apiKey.isEmpty
            else { continue }

            logger.info("IntakeEngine calling \(provider.label)")

            let result = try await APIProviderExecutor.execute(
                provider: provider,
                prompt: prompt,
                model: nil,
                apiKey: apiKey,
                outputPath: "",
                outputFormat: .plain,
                label: "intake"
            )

            if result.exitCode == 0 && !result.output.isEmpty {
                return result.output
            }
        }

        // Try Ollama as last resort
        let ollamaResult = try await APIProviderExecutor.execute(
            provider: .ollama,
            prompt: prompt,
            model: nil,
            apiKey: "",
            outputPath: "",
            outputFormat: .plain,
            label: "intake"
        )

        if ollamaResult.exitCode == 0 && !ollamaResult.output.isEmpty {
            return ollamaResult.output
        }

        throw IntakeError.noProviderAvailable
    }

    private func recentTaskMessages(for taskID: UUID?) -> [String] {
        guard let taskID else { return [] }
        var descriptor = FetchDescriptor<TaskMessage>(
            predicate: #Predicate<TaskMessage> { $0.taskID == taskID },
            sortBy: [SortDescriptor(\TaskMessage.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 6
        let messages = (try? modelContext.fetch(descriptor)) ?? []
        return messages.map { "[\($0.sender.rawValue)] \($0.content)" }
    }

    private func projectIntelSnippets(from context: ProjectContext) -> [String] {
        var snippets: [String] = []
        if let knowledge = context.gusKnowledge, !knowledge.isEmpty {
            snippets.append(String(knowledge.prefix(300)))
        }
        if !context.pastTaskNotes.isEmpty {
            snippets.append(contentsOf: context.pastTaskNotes.prefix(2).map { String($0.prefix(220)) })
        }
        if !context.contextFiles.isEmpty {
            snippets.append(contentsOf: context.contextFiles.prefix(2).map { key, value in
                "\(key): \(String(value.prefix(220)))"
            })
        }
        return snippets
    }

    // MARK: - Errors

    enum IntakeError: LocalizedError {
        case noProviderAvailable
        case questionGenerationFailed
        case scopeDeterminationFailed

        var errorDescription: String? {
            switch self {
            case .noProviderAvailable: "No API keys configured — set up at least one AI provider in Settings"
            case .questionGenerationFailed: "Failed to generate intake questions"
            case .scopeDeterminationFailed: "Failed to determine task scope"
            }
        }
    }
}
