import Foundation
import os

/// Executes AI prompts via HTTP API for providers that don't require CLI access
/// (OpenAI, Gemini, Grok). Writes output to a file in the working directory.
enum APIProviderExecutor {
    private static let logger = Logger(subsystem: "com.gus", category: "APIProviderExecutor")

    struct TokenUsage {
        let inputTokens: Int
        let outputTokens: Int
        let totalTokens: Int
    }

    struct Result {
        let output: String
        let exitCode: Int
        let usage: TokenUsage
    }

    /// Execute a prompt against an API-based AI provider.
    /// - Parameters:
    ///   - provider: The LLM provider to use (.openai, .gemini, .grok)
    ///   - prompt: The task/prompt text
    ///   - model: Optional model override (uses provider default if nil)
    ///   - apiKey: The API key for authentication
    ///   - outputPath: Directory to write the output file
    ///   - outputFormat: Desired output format (affects file extension)
    ///   - label: Task label used for the output filename
    ///   - tokenRecorder: Optional callback to record token usage after each API call
    /// - Returns: Output text, exit code (0 = success, 1 = failure), and token usage
    static func execute(
        provider: LLMProvider,
        prompt: String,
        model: String?,
        apiKey: String,
        outputPath: String,
        outputFormat: OutputFormat,
        label: String,
        tokenRecorder: ((TokenUsage) -> Void)? = nil
    ) async throws -> Result {
        let effectiveModel = model ?? provider.defaultModel

        logger.info("Executing \(provider.label) [\(effectiveModel)] prompt: \(String(prompt.prefix(80)))...")

        let output: String
        let responseUsage: TokenUsage
        do {
            switch provider {
            case .openai:
                let parsed = try await callOpenAI(apiKey: apiKey, model: effectiveModel, prompt: prompt)
                output = parsed.content
                responseUsage = parsed.usage
            case .gemini:
                let parsed = try await callGemini(apiKey: apiKey, model: effectiveModel, prompt: prompt)
                output = parsed.content
                responseUsage = parsed.usage
            case .grok:
                let parsed = try await callGrok(apiKey: apiKey, model: effectiveModel, prompt: prompt)
                output = parsed.content
                responseUsage = parsed.usage
            case .ollama, .bitnet:
                let parsed = try await callOllama(model: effectiveModel, prompt: prompt)
                output = parsed.content
                responseUsage = parsed.usage
            default:
                throw ExecutionError.unsupportedProvider(provider.rawValue)
            }
        } catch {
            logger.error("API call failed for \(provider.label): \(error.localizedDescription)")
            return Result(output: "Error: \(error.localizedDescription)", exitCode: 1, usage: TokenUsage(inputTokens: 0, outputTokens: 0, totalTokens: 0))
        }

        tokenRecorder?(responseUsage)

        // Write output to file
        if !outputPath.isEmpty {
            let sanitizedLabel = label
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespaces)
                .prefix(60)
            let filename = "\(sanitizedLabel).\(outputFormat.fileExtension)"
            let filePath = (outputPath as NSString).appendingPathComponent(String(filename))

            do {
                try output.write(toFile: filePath, atomically: true, encoding: .utf8)
                logger.info("Output written to: \(filePath)")
            } catch {
                logger.warning("Failed to write output file: \(error.localizedDescription)")
            }
        }

        return Result(output: output, exitCode: 0, usage: responseUsage)
    }

    // MARK: - OpenAI

    private static func callOpenAI(apiKey: String, model: String, prompt: String) async throws -> (content: String, usage: TokenUsage) {
        let url = URL(string: "https://api.openai.com/v1/chat/completions")!
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "user", "content": prompt]
            ],
            "max_tokens": 16384
        ]

        let data = try await apiRequest(url: url, body: body, bearerToken: apiKey)
        return try parseOpenAIResponse(data)
    }

    // MARK: - Gemini

    private static func callGemini(apiKey: String, model: String, prompt: String) async throws -> (content: String, usage: TokenUsage) {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)")!
        let body: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ]
        ]

        let data = try await apiRequest(url: url, body: body, bearerToken: nil)
        return try parseGeminiResponse(data)
    }

    // MARK: - Grok (xAI — OpenAI-compatible API)

    private static func callGrok(apiKey: String, model: String, prompt: String) async throws -> (content: String, usage: TokenUsage) {
        let url = URL(string: "https://api.x.ai/v1/chat/completions")!
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "user", "content": prompt]
            ],
            "max_tokens": 16384
        ]

        let data = try await apiRequest(url: url, body: body, bearerToken: apiKey)
        return try parseOpenAIResponse(data) // Grok uses OpenAI-compatible response format
    }

    // MARK: - Ollama (Local)

    private static func callOllama(model: String, prompt: String) async throws -> (content: String, usage: TokenUsage) {
        let url = URL(string: "http://localhost:11434/api/generate")!
        let body: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "stream": false
        ]

        // Ollama doesn't use bearer token auth, so we make a direct request
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            throw ExecutionError.serializationFailed
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData
        request.timeoutInterval = 300

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1

        guard statusCode == 200 else {
            let errorBody = String(data: data, encoding: .utf8) ?? ""
            throw ExecutionError.httpError(statusCode, String(errorBody.prefix(500)))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseText = json["response"] as? String else {
            throw ExecutionError.unexpectedResponse
        }

        let promptEvalCount = json["prompt_eval_count"] as? Int ?? 0
        let evalCount = json["eval_count"] as? Int ?? 0

        let usage = TokenUsage(
            inputTokens: promptEvalCount,
            outputTokens: evalCount,
            totalTokens: promptEvalCount + evalCount
        )

        return (content: responseText, usage: usage)
    }

    // MARK: - Shared HTTP

    private static func apiRequest(url: URL, body: [String: Any], bearerToken: String?) async throws -> Data {
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            throw ExecutionError.serializationFailed
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = bearerToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = bodyData
        request.timeoutInterval = 300 // 5 minutes for long-running generation

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1

        guard statusCode == 200 else {
            let errorBody = String(data: data, encoding: .utf8) ?? ""
            throw ExecutionError.httpError(statusCode, String(errorBody.prefix(500)))
        }

        return data
    }

    // MARK: - Response Parsing

    private static func parseOpenAIResponse(_ data: Data) throws -> (content: String, usage: TokenUsage) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ExecutionError.unexpectedResponse
        }

        let usage: TokenUsage
        if let usageDict = json["usage"] as? [String: Any] {
            usage = TokenUsage(
                inputTokens: usageDict["prompt_tokens"] as? Int ?? 0,
                outputTokens: usageDict["completion_tokens"] as? Int ?? 0,
                totalTokens: usageDict["total_tokens"] as? Int ?? 0
            )
        } else {
            usage = TokenUsage(inputTokens: 0, outputTokens: 0, totalTokens: 0)
        }

        return (content: content, usage: usage)
    }

    private static func parseGeminiResponse(_ data: Data) throws -> (content: String, usage: TokenUsage) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let firstPart = parts.first,
              let text = firstPart["text"] as? String else {
            throw ExecutionError.unexpectedResponse
        }

        let usage: TokenUsage
        if let meta = json["usageMetadata"] as? [String: Any] {
            // Check both camelCase (newer API) and snake_case (older API) key formats
            let inputTokens = (meta["promptTokenCount"] as? Int)
                ?? (meta["prompt_token_count"] as? Int)
                ?? 0
            let outputTokens = (meta["candidatesTokenCount"] as? Int)
                ?? (meta["candidates_token_count"] as? Int)
                ?? 0
            let totalTokens = (meta["totalTokenCount"] as? Int)
                ?? (meta["total_token_count"] as? Int)
                ?? (inputTokens + outputTokens)

            // If API returned 0 tokens but we got content, estimate from text length
            if totalTokens == 0 && !text.isEmpty {
                let estimatedTotal = max(text.count / 4, 1) // ~4 chars per token rough estimate
                usage = TokenUsage(inputTokens: 0, outputTokens: estimatedTotal, totalTokens: estimatedTotal)
            } else {
                usage = TokenUsage(inputTokens: inputTokens, outputTokens: outputTokens, totalTokens: totalTokens)
            }
        } else {
            // No usage metadata at all — estimate from response
            let estimatedTotal = max(text.count / 4, 1)
            usage = TokenUsage(inputTokens: 0, outputTokens: estimatedTotal, totalTokens: estimatedTotal)
        }

        return (content: text, usage: usage)
    }

    // MARK: - Errors

    enum ExecutionError: LocalizedError {
        case unsupportedProvider(String)
        case serializationFailed
        case httpError(Int, String)
        case unexpectedResponse

        var errorDescription: String? {
            switch self {
            case .unsupportedProvider(let p): "Unsupported provider: \(p)"
            case .serializationFailed: "Failed to serialize request body"
            case .httpError(let code, let body): "HTTP \(code): \(body)"
            case .unexpectedResponse: "Unexpected API response format"
            }
        }
    }
}
