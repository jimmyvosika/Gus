import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "ToolProvider")

/// Bridges MCP tools into the agent pipeline.
/// Handles tool catalog management, schema conversion, validation, and execution.
final class MCPToolProvider: @unchecked Sendable {
    private let serverManager: MCPServerManager
    private let configLoader: () -> [MCPServerConfig]
    private let lock = NSLock()
    private var _catalog: [MCPTool] = []

    /// Max tool-call rounds per step to prevent runaway loops.
    static let maxToolRounds = 10

    /// Max retries for malformed tool calls at lower temperature.
    static let maxMalformedRetries = 2

    /// Lower temperature for retrying malformed tool calls.
    static let retryTemperature = 0.3

    init(serverManager: MCPServerManager, configLoader: @escaping () -> [MCPServerConfig]) {
        self.serverManager = serverManager
        self.configLoader = configLoader
    }

    // MARK: - Catalog Management

    /// Ensure all configured servers are running and build the tool catalog.
    func refreshCatalog() async {
        let configs = configLoader()
        var tools: [MCPTool] = []

        for config in configs {
            do {
                let client = try await serverManager.client(for: config)
                tools.append(contentsOf: client.tools)
            } catch {
                logger.error("Failed to start MCP server \(config.key): \(error.localizedDescription)")
            }
        }

        lock.withLock { _catalog = tools }
        logger.info("MCP tool catalog refreshed: \(tools.count) tools from \(configs.count) servers")
    }

    /// Current tool catalog.
    var catalog: [MCPTool] {
        lock.withLock { _catalog }
    }

    // MARK: - Tool Execution

    /// Execute a validated tool call.
    func execute(call: MCPToolCall) async throws -> MCPToolResult {
        let client = try await serverManager.client(for: MCPServerConfig(key: call.serverKey))
        return try await client.callTool(name: call.name, argumentsJSON: call.argumentsJSON)
    }

    /// Execute with crash recovery — attempts relaunch on failure.
    func executeWithRecovery(call: MCPToolCall) async -> MCPToolResult {
        do {
            return try await execute(call: call)
        } catch {
            logger.warning("Tool call failed, attempting server relaunch: \(call.name) on \(call.serverKey)")
            if let client = await serverManager.reportUnhealthy(serverKey: call.serverKey) {
                do {
                    return try await client.callTool(name: call.name, argumentsJSON: call.argumentsJSON)
                } catch {
                    return MCPToolResult(content: "Tool execution failed after relaunch: \(error.localizedDescription)", isError: true)
                }
            }
            return MCPToolResult(content: "Server \(call.serverKey) is unhealthy and could not be relaunched", isError: true)
        }
    }

    // MARK: - Validation (Static for testability)

    /// Validate a tool call before execution.
    /// Returns nil if valid, or an error description if invalid.
    static func validateToolCall(name: String, argumentsJSON: String, availableTools: [MCPTool]) -> String? {
        // Check for path separator injection
        if name.contains("/") || name.contains("\\") || name.contains("..") {
            return "Invalid tool name: contains path separators"
        }

        // Check tool exists
        guard availableTools.contains(where: { $0.name == name }) else {
            return "Tool '\(name)' not found in catalog"
        }

        // Check arguments are valid JSON
        guard let data = argumentsJSON.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            return "Invalid arguments JSON for tool '\(name)'"
        }

        return nil
    }

    // MARK: - Schema Conversion

    /// Convert an MCPTool to OpenAI function-calling format.
    static func toolToOpenAISchema(_ tool: MCPTool) throws -> Data {
        let schema: [String: Any] = [
            "type": "function",
            "function": [
                "name": tool.name,
                "description": tool.description,
                "parameters": (try? JSONSerialization.jsonObject(
                    with: Data(tool.inputSchemaJSON.utf8)
                )) ?? [:] as [String: Any],
            ] as [String: Any],
        ]
        return try JSONSerialization.data(withJSONObject: schema)
    }

    /// Convert the full catalog to OpenAI tools array format (JSON string for prompt injection).
    func catalogAsOpenAIJSON() -> String? {
        let tools = catalog
        guard !tools.isEmpty else { return nil }

        let schemas = tools.compactMap { try? Self.toolToOpenAISchema($0) }
        guard !schemas.isEmpty else { return nil }

        let objects = schemas.compactMap { try? JSONSerialization.jsonObject(with: $0) }
        guard let data = try? JSONSerialization.data(withJSONObject: objects, options: .prettyPrinted) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - LLM Response Parsing

    /// Parse tool calls from an LLM response (OpenAI format).
    /// Maps tool names to server keys using the available tools catalog.
    static func parseToolCalls(from response: String, availableTools: [MCPTool]) -> [MCPToolCall] {
        guard let data = response.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let toolCalls = message["tool_calls"] as? [[String: Any]] else {
            return []
        }

        let toolsByName = Dictionary(grouping: availableTools, by: \.name)

        return toolCalls.compactMap { callDict -> MCPToolCall? in
            guard let function = callDict["function"] as? [String: Any],
                  let name = function["name"] as? String,
                  let arguments = function["arguments"] as? String,
                  let tool = toolsByName[name]?.first else {
                return nil
            }
            return MCPToolCall(name: name, argumentsJSON: arguments, serverKey: tool.serverKey)
        }
    }
}
