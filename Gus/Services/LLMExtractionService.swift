import Foundation

// MARK: - Extraction Types

struct ExtractedItem: Codable, Sendable {
    let title: String
    let body: String
    let suggestedProject: String
    let assignee: String
    let estimatedMinutes: Int
    let tags: [String]
    let confidence: Double
    let dependencies: [Int] // indices into same array
}

struct ExtractionResult: Codable, Sendable {
    let items: [ExtractedItem]
    let summary: String
}

// MARK: - LLM Extraction Service

/// Extracts action items from transcript text using Claude API (primary) or ollama (fallback).
/// Uses batch (non-streaming) responses — extraction results are consumed atomically.
@Observable
final class LLMExtractionService: @unchecked Sendable {
    private(set) var isProcessing: Bool = false
    private(set) var lastError: String? = nil
    private var activeTask: Task<ExtractionResult, Error>? = nil

    // MARK: - Public API

    func extract(
        transcript: String,
        projectNames: [String],
        provider: LLMProvider,
        apiKey: String? = nil,
        model: String? = nil
    ) async throws -> ExtractionResult {
        isProcessing = true
        lastError = nil

        defer { isProcessing = false }

        switch provider {
        case .claude:
            guard let key = apiKey ?? KeychainHelper.load(key: .claudeAPIKey) else {
                lastError = "Claude API key not configured"
                throw ExtractionError.missingAPIKey
            }
            return try await extractViaClaude(
                transcript: transcript,
                projectNames: projectNames,
                apiKey: key,
                model: model ?? "claude-3-haiku-20240307"
            )

        case .ollama:
            return try await extractViaOllama(
                transcript: transcript,
                projectNames: projectNames,
                model: model ?? "llama3"
            )

        case .bitnet:
            return try await extractViaOllama(
                transcript: transcript,
                projectNames: projectNames,
                model: model ?? LLMProvider.bitnet.builtInModel
            )

        case .claudeCode, .openai, .gemini, .grok:
            lastError = "\(provider.label) is not supported for transcript extraction"
            throw ExtractionError.missingAPIKey
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        isProcessing = false
    }

    // MARK: - Claude API

    func extractViaClaude(
        transcript: String,
        projectNames: [String],
        apiKey: String,
        model: String
    ) async throws -> ExtractionResult {
        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 60

        let systemPrompt = Self.buildSystemPrompt(projectNames: projectNames)

        let payload: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": transcript]
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ExtractionError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            lastError = "Claude API error \(httpResponse.statusCode): \(body)"
            throw ExtractionError.apiError(statusCode: httpResponse.statusCode, message: body)
        }

        return try parseClaudeResponse(data: data)
    }

    private func parseClaudeResponse(data: Data) throws -> ExtractionResult {
        // Claude messages API response: { "content": [{ "type": "text", "text": "..." }] }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]],
              let firstBlock = content.first,
              let text = firstBlock["text"] as? String else {
            throw ExtractionError.parseError("Could not extract text from Claude response")
        }

        return try parseExtractionJSON(text)
    }

    // MARK: - Ollama API

    func extractViaOllama(
        transcript: String,
        projectNames: [String],
        model: String
    ) async throws -> ExtractionResult {
        let url = URL(string: "http://localhost:11434/api/generate")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let systemPrompt = Self.buildSystemPrompt(projectNames: projectNames)

        let payload: [String: Any] = [
            "model": model,
            "prompt": "\(systemPrompt)\n\n---\n\nTranscript:\n\(transcript)",
            "stream": false
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ExtractionError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            lastError = "Ollama error \(httpResponse.statusCode): \(body)"
            throw ExtractionError.apiError(statusCode: httpResponse.statusCode, message: body)
        }

        return try parseOllamaResponse(data: data)
    }

    private func parseOllamaResponse(data: Data) throws -> ExtractionResult {
        // Ollama response: { "response": "..." }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["response"] as? String else {
            throw ExtractionError.parseError("Could not extract text from ollama response")
        }

        return try parseExtractionJSON(text)
    }

    // MARK: - Shared JSON Parsing

    /// Parse the LLM's JSON response text into ExtractionResult.
    /// Handles potential markdown fencing around JSON.
    private func parseExtractionJSON(_ text: String) throws -> ExtractionResult {
        // Strip markdown code fences if present
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```json") {
            cleaned = String(cleaned.dropFirst(7))
        } else if cleaned.hasPrefix("```") {
            cleaned = String(cleaned.dropFirst(3))
        }
        if cleaned.hasSuffix("```") {
            cleaned = String(cleaned.dropLast(3))
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let jsonData = cleaned.data(using: .utf8) else {
            throw ExtractionError.parseError("Could not encode response as UTF-8")
        }

        do {
            let result = try JSONDecoder().decode(ExtractionResult.self, from: jsonData)
            return result
        } catch {
            lastError = "JSON parse error: \(error.localizedDescription)"
            throw ExtractionError.parseError("Failed to decode ExtractionResult: \(error)")
        }
    }

    // MARK: - Prompt

    static func buildSystemPrompt(projectNames: [String]) -> String {
        let projectList = projectNames.isEmpty
            ? "No existing projects — suggest project names freely."
            : "Existing projects: \(projectNames.joined(separator: ", "))"

        return """
        You are an action item extractor. Given a meeting transcript, extract all action items, \
        decisions, and tasks discussed.

        \(projectList)

        Return ONLY valid JSON matching this exact schema (no markdown, no explanation):

        {
          "items": [
            {
              "title": "Short action item title",
              "body": "Additional context or details",
              "suggestedProject": "Best matching project name from the list above, or a new name",
              "assignee": "Person responsible (empty string if unclear)",
              "estimatedMinutes": 30,
              "tags": ["tag1", "tag2"],
              "confidence": 0.9,
              "dependencies": []
            }
          ],
          "summary": "Brief one-sentence summary of the meeting"
        }

        Rules:
        - Extract ALL actionable items, even small ones
        - Match to existing project names when possible (case-insensitive)
        - estimatedMinutes should be a reasonable estimate (15, 30, 60, 120, etc.)
        - confidence is 0.0-1.0 indicating how confident you are this is a real action item
        - dependencies is an array of indices (0-based) referencing other items that must complete first
        - Return valid JSON only — no markdown fencing, no explanation text
        """
    }

    // MARK: - Errors

    enum ExtractionError: Error, LocalizedError {
        case missingAPIKey
        case invalidResponse
        case apiError(statusCode: Int, message: String)
        case parseError(String)

        var errorDescription: String? {
            switch self {
            case .missingAPIKey: "API key not configured"
            case .invalidResponse: "Invalid response from API"
            case .apiError(let code, let msg): "API error \(code): \(msg)"
            case .parseError(let msg): "Parse error: \(msg)"
            }
        }
    }
}
