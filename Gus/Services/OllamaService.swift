import Foundation
import os

/// Tracks an in-progress Ollama model download so any view can show live progress
/// regardless of which ViewModel instance is currently alive.
struct OllamaDownloadState: Sendable {
    var progress: Double   // 0.0 … 1.0
    var status: String
}

/// Client for the Ollama REST API (http://localhost:11434).
///
/// Provides model management (list, pull, delete) and generation (generate, chat).
/// Used by `LocalModelsViewModel` for model management and by `APIProviderExecutor`
/// for running local inference.
@Observable
final class OllamaService: @unchecked Sendable {
    // Use 127.0.0.1 instead of localhost to avoid IPv6 (::1) connection refused on macOS
    private let baseURL = "http://127.0.0.1:11434"
    private let logger = Logger(subsystem: "com.gus", category: "OllamaService")

    private(set) var isRunning = false
    private(set) var installedModels: [InstalledModel] = []

    /// Live download state keyed by model ID. Populated by pull(), cleared on completion/error.
    private(set) var activeDownloads: [String: OllamaDownloadState] = [:]

    // MARK: - Types

    struct InstalledModel: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let size: Int64          // bytes
        let modifiedAt: String
        let digest: String

        var sizeGB: Double {
            Double(size) / 1_073_741_824
        }

        var displaySize: String {
            if sizeGB >= 1.0 {
                return String(format: "%.1f GB", sizeGB)
            } else {
                return String(format: "%.0f MB", Double(size) / 1_048_576)
            }
        }
    }

    struct GenerateResponse: Sendable {
        let response: String
        let promptEvalCount: Int
        let evalCount: Int
        let totalDuration: Int64  // nanoseconds
    }

    // MARK: - Status

    /// Check if Ollama is running by pinging the tags endpoint.
    func checkStatus() async {
        do {
            let url = URL(string: "\(baseURL)/api/tags")!
            var request = URLRequest(url: url)
            request.timeoutInterval = 5

            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            isRunning = (status == 200)

            if isRunning {
                try await refreshInstalledModels()
            }
        } catch {
            isRunning = false
            logger.info("Ollama not reachable: \(error.localizedDescription)")
        }
    }

    // MARK: - List Models

    /// Refresh the list of installed models from Ollama.
    func refreshInstalledModels() async throws {
        let url = URL(string: "\(baseURL)/api/tags")!
        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw OllamaError.httpError((response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            throw OllamaError.parseError
        }

        installedModels = models.compactMap { dict in
            guard let name = dict["name"] as? String else { return nil }
            return InstalledModel(
                name: name,
                size: dict["size"] as? Int64 ?? 0,
                modifiedAt: dict["modified_at"] as? String ?? "",
                digest: dict["digest"] as? String ?? ""
            )
        }

        logger.info("Found \(self.installedModels.count) installed models")
    }

    // MARK: - Pull (Download)

    /// Download a model with streaming progress updates.
    /// - Parameters:
    ///   - model: Model name (e.g. "llama3.2:3b")
    ///   - onProgress: Callback with progress 0.0...1.0 and status message
    func pull(model: String, onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
        logger.info("Pulling model: \(model)")

        await MainActor.run {
            activeDownloads[model] = OllamaDownloadState(progress: 0.0, status: "Starting download…")
        }
        defer {
            Task { @MainActor in
                activeDownloads.removeValue(forKey: model)
            }
        }

        let url = URL(string: "\(baseURL)/api/pull")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 3600 // 1 hour for large models
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": model,
            "stream": true
        ])

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw OllamaError.httpError((response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        // Read streaming JSON lines
        for try await line in bytes.lines {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            let status = json["status"] as? String ?? ""

            // Calculate progress from completed/total bytes
            if let completed = json["completed"] as? Int64,
               let total = json["total"] as? Int64, total > 0 {
                let progress = Double(completed) / Double(total)
                await MainActor.run {
                    activeDownloads[model] = OllamaDownloadState(progress: progress, status: status)
                }
                onProgress(progress, status)
            } else {
                await MainActor.run {
                    activeDownloads[model] = OllamaDownloadState(progress: 0, status: status)
                }
                onProgress(0, status)
            }

            // Check for error
            if let error = json["error"] as? String {
                throw OllamaError.pullFailed(error)
            }
        }

        onProgress(1.0, "complete")
        logger.info("Successfully pulled model: \(model)")

        // Refresh installed models list
        try await refreshInstalledModels()
    }

    // MARK: - Delete

    /// Remove an installed model.
    func delete(model: String) async throws {
        logger.info("Deleting model: \(model)")

        let url = URL(string: "\(baseURL)/api/delete")!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["name": model])

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw OllamaError.httpError((response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        logger.info("Deleted model: \(model)")
        try await refreshInstalledModels()
    }

    // MARK: - Generate

    /// Generate a completion using a local model.
    func generate(model: String, prompt: String, system: String? = nil, temperature: Double? = nil, maxTokens: Int? = nil) async throws -> GenerateResponse {
        let url = URL(string: "\(baseURL)/api/generate")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 300

        var payload: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "stream": false
        ]
        if let system {
            payload["system"] = system
        }
        if temperature != nil || maxTokens != nil {
            var options: [String: Any] = [:]
            if let temperature { options["temperature"] = temperature }
            if let maxTokens { options["num_predict"] = maxTokens }
            payload["options"] = options
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw OllamaError.generateFailed(errorBody)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseText = json["response"] as? String else {
            throw OllamaError.parseError
        }

        return GenerateResponse(
            response: responseText,
            promptEvalCount: json["prompt_eval_count"] as? Int ?? 0,
            evalCount: json["eval_count"] as? Int ?? 0,
            totalDuration: json["total_duration"] as? Int64 ?? 0
        )
    }

    // MARK: - Check Model Availability

    /// Check if a specific model is installed.
    func isModelInstalled(_ model: String) -> Bool {
        installedModels.contains { $0.name == model || $0.name.hasPrefix(model + ":") }
    }

    // MARK: - Errors

    enum OllamaError: LocalizedError {
        case httpError(Int)
        case parseError
        case pullFailed(String)
        case generateFailed(String)
        case notRunning

        var errorDescription: String? {
            switch self {
            case .httpError(let code): "Ollama HTTP error: \(code)"
            case .parseError: "Failed to parse Ollama response"
            case .pullFailed(let msg): "Model pull failed: \(msg)"
            case .generateFailed(let msg): "Generation failed: \(msg)"
            case .notRunning: "Ollama is not running"
            }
        }
    }
}
