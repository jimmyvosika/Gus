import Foundation
import os

/// Executes AI prompts via HTTP API for providers that don't require CLI access
/// (OpenAI, Gemini, Grok). Writes output to a file in the working directory.
enum APIProviderExecutor {
    private static let logger = Logger(subsystem: "com.shyftblox", category: "APIProviderExecutor")

    struct Result {
        let output: String
        let exitCode: Int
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
    /// - Returns: Output text and exit code (0 = success, 1 = failure)
    static func execute(
        provider: LLMProvider,
        prompt: String,
        model: String?,
        apiKey: String,
        outputPath: String,
        outputFormat: OutputFormat,
        label: String
    ) async throws -> Result {
        let effectiveModel = model ?? provider.defaultModel

        logger.info("Executing \(provider.label) [\(effectiveModel)] prompt: \(String(prompt.prefix(80)))...")

        let output: String
        do {
            switch provider {
            case .openai:
                output = try await callOpenAI(apiKey: apiKey, model: effectiveModel, prompt: prompt)
            case .gemini:
                output = try await callGemini(apiKey: apiKey, model: effectiveModel, prompt: prompt)
            case .grok:
                output = try await callGrok(apiKey: apiKey, model: effectiveModel, prompt: prompt)
            default:
                throw ExecutionError.unsupportedProvider(provider.rawValue)
            }
        } catch {
            logger.error("API call failed for \(provider.label): \(error.localizedDescription)")
            return Result(output: "Error: \(error.localizedDescription)", exitCode: 1)
        }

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

        return Result(output: output, exitCode: 0)
    }

    // MARK: - OpenAI

    private static func callOpenAI(apiKey: String, model: String, prompt: String) async throws -> String {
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

    private static func callGemini(apiKey: String, model: String, prompt: String) async throws -> String {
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

    private static func callGrok(apiKey: String, model: String, prompt: String) async throws -> String {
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

    private static func parseOpenAIResponse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ExecutionError.unexpectedResponse
        }
        return content
    }

    private static func parseGeminiResponse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let firstPart = parts.first,
              let text = firstPart["text"] as? String else {
            throw ExecutionError.unexpectedResponse
        }
        return text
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
