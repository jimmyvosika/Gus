import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "Client")

/// MCP client for a single server connection.
/// Handles JSON-RPC 2.0 messaging, MCP handshake, tool discovery, and tool invocation.
final class MCPClient: @unchecked Sendable {
    let serverKey: String
    private let transport: MCPTransport
    private let lock = NSLock()
    private var nextRequestID: Int = 1
    private var pendingRequests: [Int: CheckedContinuation<JSONRPCResponse, Error>] = [:]
    private var messageTask: Task<Void, Never>?
    private var _tools: [MCPTool] = []

    /// Discovered tools for this server.
    var tools: [MCPTool] {
        lock.withLock { _tools }
    }

    /// Timeout for individual requests (seconds).
    static let requestTimeout: TimeInterval = 30

    init(serverKey: String, transport: MCPTransport) {
        self.serverKey = serverKey
        self.transport = transport
    }

    // MARK: - Lifecycle

    /// Start listening for messages and perform MCP initialization handshake.
    func initialize() async throws {
        // Start message listener
        messageTask = Task { [weak self] in
            guard let self else { return }
            for await data in transport.messages {
                self.handleIncomingMessage(data)
            }
        }

        // Send initialize request
        let initParams: [String: AnyCodable] = [
            "protocolVersion": AnyCodable("2024-11-05"),
            "capabilities": AnyCodable([String: Any]()),
            "clientInfo": AnyCodable(["name": "GUS", "version": "1.0"] as [String: Any]),
        ]

        let response = try await sendRequest(method: "initialize", params: initParams)

        guard response.error == nil else {
            throw MCPClientError.initializationFailed(response.error?.message ?? "Unknown error")
        }

        // Send initialized notification
        let notification = JSONRPCNotification(method: "notifications/initialized")
        let notifData = try JSONEncoder().encode(notification)
        try await transport.send(notifData)

        logger.info("MCP client initialized for server: \(self.serverKey)")
    }

    /// Discover available tools from the server.
    func discoverTools() async throws {
        let response = try await sendRequest(method: "tools/list")

        guard let resultValue = response.result?.value as? [String: Any],
              let resultData = try? JSONSerialization.data(withJSONObject: resultValue) else {
            throw MCPClientError.invalidResponse("tools/list returned no result")
        }

        let tools = try Self.parseTools(from: resultData, serverKey: serverKey)
        lock.withLock { _tools = tools }

        logger.info("Discovered \(tools.count) tools from server \(self.serverKey)")
    }

    /// Call a tool by name with the given arguments.
    func callTool(name: String, argumentsJSON: String) async throws -> MCPToolResult {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8))) as? [String: Any] ?? [:]

        let params: [String: AnyCodable] = [
            "name": AnyCodable(name),
            "arguments": AnyCodable(args),
        ]

        let response = try await sendRequest(method: "tools/call", params: params)

        if let error = response.error {
            return MCPToolResult(content: error.message, isError: true)
        }

        guard let resultValue = response.result?.value as? [String: Any],
              let resultData = try? JSONSerialization.data(withJSONObject: resultValue) else {
            throw MCPClientError.invalidResponse("tools/call returned no result")
        }

        return try Self.parseToolResult(from: resultData)
    }

    /// Shut down the connection cleanly.
    func shutdown() async {
        messageTask?.cancel()
        await transport.close()
        lock.withLock {
            for (_, continuation) in pendingRequests {
                continuation.resume(throwing: MCPClientError.shutdown)
            }
            pendingRequests.removeAll()
        }
        logger.info("MCP client shut down for server: \(self.serverKey)")
    }

    // MARK: - JSON-RPC Messaging

    private func sendRequest(method: String, params: [String: AnyCodable]? = nil) async throws -> JSONRPCResponse {
        let requestID: Int = lock.withLock {
            let id = nextRequestID
            nextRequestID += 1
            return id
        }

        let request = JSONRPCRequest(id: requestID, method: method, params: params)
        let data = try JSONEncoder().encode(request)

        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                pendingRequests[requestID] = continuation
            }

            Task {
                do {
                    try await transport.send(data)
                } catch {
                    lock.withLock {
                        pendingRequests.removeValue(forKey: requestID)
                    }
                    continuation.resume(throwing: error)
                }
            }

            // Timeout
            Task {
                try? await Task.sleep(for: .seconds(Self.requestTimeout))
                let cont: CheckedContinuation<JSONRPCResponse, Error>? = lock.withLock {
                    pendingRequests.removeValue(forKey: requestID)
                }
                cont?.resume(throwing: MCPTransportError.timeout)
            }
        }
    }

    private func handleIncomingMessage(_ data: Data) {
        guard let response = try? JSONDecoder().decode(JSONRPCResponse.self, from: data) else {
            // Could be a notification — ignore for now
            return
        }

        guard let id = response.id else { return }

        let continuation: CheckedContinuation<JSONRPCResponse, Error>? = lock.withLock {
            pendingRequests.removeValue(forKey: id)
        }
        continuation?.resume(returning: response)
    }

    // MARK: - Parsing Helpers (Static for testability)

    /// Parse tools from a tools/list result.
    static func parseTools(from data: Data, serverKey: String) throws -> [MCPTool] {
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        guard let toolsArray = json["tools"] as? [[String: Any]] else {
            return []
        }

        return toolsArray.compactMap { toolDict -> MCPTool? in
            guard let name = toolDict["name"] as? String else { return nil }
            let description = toolDict["description"] as? String ?? ""
            let schema = toolDict["inputSchema"] as? [String: Any] ?? [:]
            let schemaJSON: String
            if let schemaData = try? JSONSerialization.data(withJSONObject: schema) {
                schemaJSON = String(data: schemaData, encoding: .utf8) ?? "{}"
            } else {
                schemaJSON = "{}"
            }
            return MCPTool(name: name, description: description, inputSchemaJSON: schemaJSON, serverKey: serverKey)
        }
    }

    /// Parse a tool call result.
    static func parseToolResult(from data: Data) throws -> MCPToolResult {
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let isError = json["isError"] as? Bool ?? false
        let contentArray = json["content"] as? [[String: Any]] ?? []

        let texts = contentArray.compactMap { item -> String? in
            guard item["type"] as? String == "text" else { return nil }
            return item["text"] as? String
        }

        return MCPToolResult(
            content: texts.joined(separator: "\n"),
            isError: isError
        )
    }
}

// MARK: - Errors

enum MCPClientError: LocalizedError, Sendable {
    case initializationFailed(String)
    case invalidResponse(String)
    case toolNotFound(String)
    case shutdown

    var errorDescription: String? {
        switch self {
        case .initializationFailed(let msg): "MCP initialization failed: \(msg)"
        case .invalidResponse(let msg): "Invalid MCP response: \(msg)"
        case .toolNotFound(let name): "MCP tool not found: \(name)"
        case .shutdown: "MCP client is shutting down"
        }
    }
}
