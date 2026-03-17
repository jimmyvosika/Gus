# MCP Client Protocol Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give GUS the ability to discover and invoke MCP tools during agent pipeline step execution, with per-project server configs, on-demand lifecycle management, and native LLM tool-use integration.

**Architecture:** `MCPTransport` protocol abstracts stdio/SSE wire formats. `MCPClient` handles JSON-RPC 2.0 messaging per server. `MCPServerManager` manages lifecycle with idle timeout. `MCPConfigLoader` merges per-project + global configs. `MCPToolProvider` bridges MCP tools into the pipeline's LLM calls with validation and retry.

**Tech Stack:** Swift 6, SwiftData, XcodeGen, macOS 15+, JSON-RPC 2.0

---

## Files to Create

| File | Purpose |
|------|---------|
| `Gus/Models/MCPTypes.swift` | MCPServerConfig, MCPTool, MCPToolCall, MCPToolResult |
| `Gus/Services/MCP/MCPTransport.swift` | Protocol + StdioTransport + SSETransport |
| `Gus/Services/MCP/MCPClient.swift` | JSON-RPC 2.0 client: initialize, listTools, callTool |
| `Gus/Services/MCP/MCPServerManager.swift` | Lifecycle: launch on demand, keep-alive, idle timeout |
| `Gus/Services/MCP/MCPConfigLoader.swift` | Parse & merge project + global configs, secrets resolution |
| `Gus/Services/MCP/MCPToolProvider.swift` | Bridge to pipeline: catalog, schema conversion, validation |
| `GusTests/MCPTypesTests.swift` | Config parsing, type construction |
| `GusTests/MCPClientTests.swift` | JSON-RPC messaging, response parsing |
| `GusTests/MCPConfigLoaderTests.swift` | Config merging, secrets resolution |
| `GusTests/MCPToolProviderTests.swift` | Validation, schema conversion |

## Files to Modify

| File | Change |
|------|--------|
| `Gus/Models/AuditEventKind.swift` | Add `toolCallExecuted` and `toolCallFailed` cases + discriminators |
| `Gus/Services/AgentPipeline.swift` | Add `toolProvider` property, tool-use loop in step execution |
| `Gus/ViewModels/TaskIntakeViewModel.swift` | Wire MCPToolProvider to pipeline |

---

### Task 1: Data Types + Audit Events

**Files:**
- Create: `Gus/Models/MCPTypes.swift`
- Create: `GusTests/MCPTypesTests.swift`
- Modify: `Gus/Models/AuditEventKind.swift`

- [ ] **Step 1: Write tests for MCPTypes**

Create `GusTests/MCPTypesTests.swift`:

```swift
import Foundation
import Testing
@testable import Gus

struct MCPTypesTests {
    // MARK: - MCPServerConfig

    @Test func stdioConfigDecodesFromJSON() throws {
        let json = """
        {
            "key": "github",
            "transport": "stdio",
            "command": "npx",
            "args": ["-y", "@modelcontextprotocol/server-github"],
            "env": {"GITHUB_TOKEN": "test-token"}
        }
        """.data(using: .utf8)!
        let config = try JSONDecoder().decode(MCPServerConfig.self, from: json)
        #expect(config.key == "github")
        #expect(config.transport == .stdio)
        #expect(config.command == "npx")
        #expect(config.args == ["-y", "@modelcontextprotocol/server-github"])
        #expect(config.env["GITHUB_TOKEN"] == "test-token")
    }

    @Test func sseConfigDecodesFromJSON() throws {
        let json = """
        {
            "key": "remote-db",
            "transport": "sse",
            "url": "https://mcp.example.com/db"
        }
        """.data(using: .utf8)!
        let config = try JSONDecoder().decode(MCPServerConfig.self, from: json)
        #expect(config.transport == .sse)
        #expect(config.url == "https://mcp.example.com/db")
        #expect(config.command == nil)
    }

    @Test func transportDefaultsToStdio() throws {
        let json = """
        {
            "key": "simple",
            "command": "/usr/local/bin/mcp-server"
        }
        """.data(using: .utf8)!
        let config = try JSONDecoder().decode(MCPServerConfig.self, from: json)
        #expect(config.transport == .stdio)
    }

    // MARK: - MCPTool

    @Test func mcpToolStoresSchema() {
        let tool = MCPTool(
            name: "read_file",
            description: "Read a file from disk",
            inputSchemaJSON: "{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"}}}",
            serverKey: "filesystem"
        )
        #expect(tool.name == "read_file")
        #expect(tool.serverKey == "filesystem")
        #expect(tool.inputSchemaJSON.contains("path"))
    }

    // MARK: - MCPToolResult

    @Test func toolResultCanBeError() {
        let result = MCPToolResult(content: "File not found", isError: true)
        #expect(result.isError)
    }

    @Test func toolResultCanBeSuccess() {
        let result = MCPToolResult(content: "Hello world", isError: false)
        #expect(!result.isError)
        #expect(result.content == "Hello world")
    }

    // MARK: - MCPToolCall

    @Test func toolCallStoresArguments() {
        let call = MCPToolCall(name: "read_file", argumentsJSON: "{\"path\":\"/tmp/test.txt\"}", serverKey: "filesystem")
        #expect(call.name == "read_file")
        #expect(call.serverKey == "filesystem")
    }
}
```

- [ ] **Step 2: Create MCPTypes.swift**

Create `Gus/Models/MCPTypes.swift`:

```swift
import Foundation

/// Configuration for a single MCP server.
struct MCPServerConfig: Codable, Sendable, Identifiable {
    let key: String
    var transport: TransportType = .stdio
    let command: String?
    let args: [String]
    let env: [String: String]
    let url: String?               // SSE transport endpoint

    var id: String { key }

    enum TransportType: String, Codable, Sendable {
        case stdio, sse
    }

    init(key: String, transport: TransportType = .stdio, command: String? = nil, args: [String] = [], env: [String: String] = [:], url: String? = nil) {
        self.key = key
        self.transport = transport
        self.command = command
        self.args = args
        self.env = env
        self.url = url
    }

    enum CodingKeys: String, CodingKey {
        case key, transport, command, args, env, url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        transport = try c.decodeIfPresent(TransportType.self, forKey: .transport) ?? .stdio
        command = try c.decodeIfPresent(String.self, forKey: .command)
        args = try c.decodeIfPresent([String].self, forKey: .args) ?? []
        env = try c.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
        url = try c.decodeIfPresent(String.self, forKey: .url)
    }
}

/// An MCP tool discovered from a server.
struct MCPTool: Sendable {
    let name: String
    let description: String
    let inputSchemaJSON: String    // JSON Schema as string, passed through to LLM APIs
    let serverKey: String          // which server owns this tool
}

/// A validated tool call to be executed.
struct MCPToolCall: Sendable {
    let name: String
    let argumentsJSON: String      // JSON string of arguments
    let serverKey: String          // resolved by MCPToolProvider
}

/// Result of executing an MCP tool call.
struct MCPToolResult: Sendable {
    let content: String
    let isError: Bool
}

/// Wrapper for the full MCP config file format.
struct MCPConfigFile: Codable, Sendable {
    let servers: [String: MCPServerConfigEntry]

    /// Entry as it appears in the JSON file (without the key — key comes from the dictionary).
    struct MCPServerConfigEntry: Codable, Sendable {
        var transport: MCPServerConfig.TransportType?
        let command: String?
        let args: [String]?
        let env: [String: String]?
        let url: String?

        func toConfig(key: String) -> MCPServerConfig {
            MCPServerConfig(
                key: key,
                transport: transport ?? .stdio,
                command: command,
                args: args ?? [],
                env: env ?? [:],
                url: url
            )
        }
    }
}
```

- [ ] **Step 3: Add audit event cases**

In `Gus/Models/AuditEventKind.swift`, add after the `taskUnblocked` case (line 37):

```swift
    // MCP tool events
    case toolCallExecuted(stepID: UUID, toolName: String, serverKey: String, modelID: String, durationMs: Int)
    case toolCallFailed(stepID: UUID, toolName: String, modelID: String, error: String)
```

And in the `discriminator` computed property, add before the closing `}`:

```swift
        case .toolCallExecuted: "toolCallExecuted"
        case .toolCallFailed: "toolCallFailed"
```

- [ ] **Step 4: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/MCPTypes.swift GusTests/MCPTypesTests.swift Gus/Models/AuditEventKind.swift
git commit -m "feat(6A): add MCP data types and tool audit events"
```

---

### Task 2: MCPTransport Protocol + StdioTransport

**Files:**
- Create: `Gus/Services/MCP/MCPTransport.swift`
- Append to: `GusTests/MCPClientTests.swift` (initial file)

The transport layer handles the raw message framing. StdioTransport launches a child process and communicates over stdin/stdout. SSETransport is structurally present as a stub.

- [ ] **Step 1: Write tests for transport message framing**

Create `GusTests/MCPClientTests.swift`:

```swift
import Foundation
import Testing
@testable import Gus

struct MCPClientTests {
    // MARK: - JSON-RPC message construction

    @Test func jsonRpcRequestFormatsCorrectly() throws {
        let request = JSONRPCRequest(id: 1, method: "initialize", params: ["protocolVersion": "2024-11-05"])
        let data = try JSONEncoder().encode(request)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["jsonrpc"] as? String == "2.0")
        #expect(json["id"] as? Int == 1)
        #expect(json["method"] as? String == "initialize")
    }

    @Test func jsonRpcResponseParsesResult() throws {
        let json = """
        {"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{}}}
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(JSONRPCResponse.self, from: json)
        #expect(response.id == 1)
        #expect(response.result != nil)
        #expect(response.error == nil)
    }

    @Test func jsonRpcResponseParsesError() throws {
        let json = """
        {"jsonrpc":"2.0","id":2,"error":{"code":-32601,"message":"Method not found"}}
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(JSONRPCResponse.self, from: json)
        #expect(response.id == 2)
        #expect(response.error?.code == -32601)
        #expect(response.error?.message == "Method not found")
    }

    @Test func jsonRpcNotificationHasNoId() throws {
        let notification = JSONRPCNotification(method: "notifications/initialized")
        let data = try JSONEncoder().encode(notification)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["id"] == nil)
        #expect(json["method"] as? String == "notifications/initialized")
    }
}
```

- [ ] **Step 2: Implement MCPTransport + StdioTransport + SSETransport stub + JSON-RPC types**

Create `Gus/Services/MCP/MCPTransport.swift`:

```swift
import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "Transport")

// MARK: - JSON-RPC 2.0 Types

/// JSON-RPC 2.0 request.
struct JSONRPCRequest: Codable, Sendable {
    let jsonrpc: String = "2.0"
    let id: Int
    let method: String
    let params: [String: AnyCodable]?

    init(id: Int, method: String, params: [String: AnyCodable]? = nil) {
        self.id = id
        self.method = method
        self.params = params
    }

    enum CodingKeys: String, CodingKey {
        case jsonrpc, id, method, params
    }
}

/// JSON-RPC 2.0 notification (no id, no response expected).
struct JSONRPCNotification: Codable, Sendable {
    let jsonrpc: String = "2.0"
    let method: String
    let params: [String: AnyCodable]?

    init(method: String, params: [String: AnyCodable]? = nil) {
        self.method = method
        self.params = params
    }

    enum CodingKeys: String, CodingKey {
        case jsonrpc, method, params
    }
}

/// JSON-RPC 2.0 response.
struct JSONRPCResponse: Codable, Sendable {
    let jsonrpc: String
    let id: Int?
    let result: AnyCodable?
    let error: JSONRPCError?
}

/// JSON-RPC 2.0 error object.
struct JSONRPCError: Codable, Sendable {
    let code: Int
    let message: String
    let data: AnyCodable?

    init(code: Int, message: String, data: AnyCodable? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }
}

/// Type-erased Codable wrapper for JSON values.
struct AnyCodable: Codable, Sendable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = NSNull()
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = double
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let array = try? container.decode([AnyCodable].self) {
            value = array.map(\.value)
        } else if let dict = try? container.decode([String: AnyCodable].self) {
            value = dict.mapValues(\.value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON type")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case is NSNull:
            try container.encodeNil()
        case let bool as Bool:
            try container.encode(bool)
        case let int as Int:
            try container.encode(int)
        case let double as Double:
            try container.encode(double)
        case let string as String:
            try container.encode(string)
        case let array as [Any]:
            try container.encode(array.map { AnyCodable($0) })
        case let dict as [String: Any]:
            try container.encode(dict.mapValues { AnyCodable($0) })
        default:
            try container.encodeNil()
        }
    }
}

// MARK: - Transport Protocol

/// Abstract transport for MCP communication.
protocol MCPTransport: Sendable {
    /// Send a message to the MCP server.
    func send(_ data: Data) async throws
    /// Stream of incoming messages from the MCP server.
    var messages: AsyncStream<Data> { get }
    /// Close the transport and clean up resources.
    func close() async
    /// Whether the transport is currently connected.
    var isConnected: Bool { get }
}

// MARK: - StdioTransport

/// Launches a child process and communicates over stdin/stdout using newline-delimited JSON.
final class StdioTransport: MCPTransport, @unchecked Sendable {
    private let process: Process
    private let stdinPipe: Pipe
    private let stdoutPipe: Pipe
    private let stderrPipe: Pipe
    private let lock = NSLock()
    private var _isConnected = false

    let messages: AsyncStream<Data>
    private let messageContinuation: AsyncStream<Data>.Continuation

    var isConnected: Bool {
        lock.withLock { _isConnected }
    }

    init(command: String, args: [String], env: [String: String] = [:]) {
        process = Process()
        stdinPipe = Pipe()
        stdoutPipe = Pipe()
        stderrPipe = Pipe()

        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + args

        var environment = ProcessInfo.processInfo.environment
        for (key, value) in env {
            environment[key] = value
        }
        process.environment = environment

        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let (stream, continuation) = AsyncStream<Data>.makeStream()
        messages = stream
        messageContinuation = continuation

        // Read stdout line-by-line
        let stdout = stdoutPipe.fileHandleForReading
        stdout.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                self?.messageContinuation.finish()
                return
            }
            // Split by newlines — each line is a JSON-RPC message
            if let text = String(data: data, encoding: .utf8) {
                for line in text.components(separatedBy: "\n") where !line.isEmpty {
                    if let lineData = line.data(using: .utf8) {
                        self?.messageContinuation.yield(lineData)
                    }
                }
            }
        }

        // Log stderr
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                logger.warning("MCP stderr: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
    }

    /// Launch the child process.
    func start() throws {
        try process.run()
        lock.withLock { _isConnected = true }
        logger.info("MCP stdio transport started: \(self.process.arguments?.joined(separator: " ") ?? "")")
    }

    func send(_ data: Data) async throws {
        guard isConnected else {
            throw MCPTransportError.notConnected
        }
        var message = data
        // Ensure newline termination
        if !message.isEmpty && message.last != UInt8(ascii: "\n") {
            message.append(UInt8(ascii: "\n"))
        }
        stdinPipe.fileHandleForWriting.write(message)
    }

    func close() async {
        lock.withLock { _isConnected = false }
        stdinPipe.fileHandleForWriting.closeFile()
        process.terminate()
        process.waitUntilExit()
        messageContinuation.finish()
        logger.info("MCP stdio transport closed")
    }
}

// MARK: - SSETransport (Structural Stub)

/// HTTP+SSE transport for remote MCP servers. Structural stub — full implementation deferred.
final class SSETransport: MCPTransport, @unchecked Sendable {
    private let endpoint: URL
    private let lock = NSLock()
    private var _isConnected = false

    let messages: AsyncStream<Data>
    private let messageContinuation: AsyncStream<Data>.Continuation

    var isConnected: Bool {
        lock.withLock { _isConnected }
    }

    init(url: String) {
        endpoint = URL(string: url)!
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        messages = stream
        messageContinuation = continuation
    }

    func send(_ data: Data) async throws {
        // SSE: send via HTTP POST to the endpoint
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw MCPTransportError.serverError("SSE POST failed")
        }
    }

    func close() async {
        lock.withLock { _isConnected = false }
        messageContinuation.finish()
    }
}

// MARK: - Errors

enum MCPTransportError: LocalizedError, Sendable {
    case notConnected
    case serverError(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .notConnected: "Transport not connected"
        case .serverError(let msg): "MCP server error: \(msg)"
        case .timeout: "MCP request timed out"
        }
    }
}
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/MCP/MCPTransport.swift GusTests/MCPClientTests.swift
git commit -m "feat(6A): add MCPTransport protocol with Stdio and SSE implementations"
```

---

### Task 3: MCPClient — JSON-RPC 2.0

**Files:**
- Create: `Gus/Services/MCP/MCPClient.swift`
- Append to: `GusTests/MCPClientTests.swift`

The MCPClient handles the MCP protocol lifecycle: initialize handshake, tool discovery, and tool invocation, all over JSON-RPC 2.0.

- [ ] **Step 1: Write tests for MCPClient**

Append to `GusTests/MCPClientTests.swift` (inside the struct, before `}`):

```swift
    // MARK: - MCPClient tool parsing

    @Test func parseToolsFromListResponse() throws {
        let json = """
        {
            "tools": [
                {
                    "name": "read_file",
                    "description": "Read a file from disk",
                    "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]}
                },
                {
                    "name": "write_file",
                    "description": "Write content to a file",
                    "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}, "content": {"type": "string"}}}
                }
            ]
        }
        """.data(using: .utf8)!

        let tools = try MCPClient.parseTools(from: json, serverKey: "filesystem")
        #expect(tools.count == 2)
        #expect(tools[0].name == "read_file")
        #expect(tools[0].serverKey == "filesystem")
        #expect(tools[1].name == "write_file")
        #expect(tools[0].inputSchemaJSON.contains("path"))
    }

    @Test func parseToolCallResultSuccess() throws {
        let json = """
        {"content": [{"type": "text", "text": "Hello world"}], "isError": false}
        """.data(using: .utf8)!

        let result = try MCPClient.parseToolResult(from: json)
        #expect(result.content == "Hello world")
        #expect(!result.isError)
    }

    @Test func parseToolCallResultError() throws {
        let json = """
        {"content": [{"type": "text", "text": "File not found: /tmp/missing.txt"}], "isError": true}
        """.data(using: .utf8)!

        let result = try MCPClient.parseToolResult(from: json)
        #expect(result.isError)
        #expect(result.content.contains("File not found"))
    }

    @Test func parseToolCallResultMultipleContent() throws {
        let json = """
        {"content": [{"type": "text", "text": "Line 1"}, {"type": "text", "text": "Line 2"}]}
        """.data(using: .utf8)!

        let result = try MCPClient.parseToolResult(from: json)
        #expect(result.content.contains("Line 1"))
        #expect(result.content.contains("Line 2"))
    }
```

- [ ] **Step 2: Implement MCPClient**

Create `Gus/Services/MCP/MCPClient.swift`:

```swift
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
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/MCP/MCPClient.swift GusTests/MCPClientTests.swift
git commit -m "feat(6A): add MCPClient with JSON-RPC 2.0 messaging and tool parsing"
```

---

### Task 4: MCPConfigLoader

**Files:**
- Create: `Gus/Services/MCP/MCPConfigLoader.swift`
- Create: `GusTests/MCPConfigLoaderTests.swift`

Reads and merges per-project `.gus/mcp.json` + global `~/.config/gus/mcp-servers.json`. Resolves `${secrets.xyz}` env vars via SecretsStore.

- [ ] **Step 1: Write tests**

Create `GusTests/MCPConfigLoaderTests.swift`:

```swift
import Foundation
import Testing
@testable import Gus

struct MCPConfigLoaderTests {
    // MARK: - Config file parsing

    @Test func parsesConfigFile() throws {
        let json = """
        {
            "servers": {
                "github": {
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": {"GITHUB_TOKEN": "test-token"}
                },
                "database": {
                    "command": "mcp-server-postgres",
                    "args": ["postgresql://localhost/test"]
                }
            }
        }
        """.data(using: .utf8)!

        let configs = try MCPConfigLoader.parseConfigData(json)
        #expect(configs.count == 2)
        let github = configs.first(where: { $0.key == "github" })
        #expect(github?.command == "npx")
        #expect(github?.env["GITHUB_TOKEN"] == "test-token")
    }

    @Test func projectConfigOverridesGlobal() throws {
        let global = """
        {
            "servers": {
                "github": {
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": {"GITHUB_TOKEN": "global-token"}
                },
                "slack": {
                    "command": "mcp-server-slack",
                    "args": []
                }
            }
        }
        """.data(using: .utf8)!

        let project = """
        {
            "servers": {
                "github": {
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": {"GITHUB_TOKEN": "project-token"}
                }
            }
        }
        """.data(using: .utf8)!

        let globalConfigs = try MCPConfigLoader.parseConfigData(global)
        let projectConfigs = try MCPConfigLoader.parseConfigData(project)
        let merged = MCPConfigLoader.merge(global: globalConfigs, project: projectConfigs)

        #expect(merged.count == 2) // github (overridden) + slack (from global)
        let github = merged.first(where: { $0.key == "github" })
        #expect(github?.env["GITHUB_TOKEN"] == "project-token")
    }

    @Test func emptyConfigReturnsEmptyArray() throws {
        let json = """
        {"servers": {}}
        """.data(using: .utf8)!

        let configs = try MCPConfigLoader.parseConfigData(json)
        #expect(configs.isEmpty)
    }

    @Test func resolveSecretsPlaceholders() {
        var env: [String: String] = [
            "GITHUB_TOKEN": "${secrets.github_token}",
            "PLAIN_VALUE": "hello",
        ]
        MCPConfigLoader.resolveSecrets(in: &env, secretsResolver: { key in
            key == "github_token" ? "resolved-token" : nil
        })
        #expect(env["GITHUB_TOKEN"] == "resolved-token")
        #expect(env["PLAIN_VALUE"] == "hello")
    }

    @Test func unresolvedSecretBecomesEmpty() {
        var env: [String: String] = [
            "MISSING": "${secrets.nonexistent}",
        ]
        MCPConfigLoader.resolveSecrets(in: &env, secretsResolver: { _ in nil })
        #expect(env["MISSING"] == "")
    }
}
```

- [ ] **Step 2: Implement MCPConfigLoader**

Create `Gus/Services/MCP/MCPConfigLoader.swift`:

```swift
import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "ConfigLoader")

/// Loads and merges MCP server configurations from per-project and global config files.
enum MCPConfigLoader {
    /// Global config file path.
    static let globalConfigPath = NSString("~/.config/gus/mcp-servers.json").expandingTildeInPath

    /// Per-project config file name (relative to project root).
    static let projectConfigName = ".gus/mcp.json"

    /// Regex for `${secrets.key_name}` placeholders.
    private static let secretsPattern = try! NSRegularExpression(
        pattern: #"\$\{secrets\.([^}]+)\}"#,
        options: []
    )

    // MARK: - Public API

    /// Load merged configs for a project. Project configs override global configs with the same key.
    static func loadConfigs(
        projectPath: String?,
        secretsResolver: ((String) -> String?)? = nil
    ) -> [MCPServerConfig] {
        var globalConfigs: [MCPServerConfig] = []
        var projectConfigs: [MCPServerConfig] = []

        // Load global
        if let data = try? Data(contentsOf: URL(fileURLWithPath: globalConfigPath)) {
            globalConfigs = (try? parseConfigData(data)) ?? []
            logger.info("Loaded \(globalConfigs.count) global MCP server configs")
        }

        // Load project
        if let projectPath, !projectPath.isEmpty {
            let projectConfigPath = (projectPath as NSString).appendingPathComponent(projectConfigName)
            if let data = try? Data(contentsOf: URL(fileURLWithPath: projectConfigPath)) {
                projectConfigs = (try? parseConfigData(data)) ?? []
                logger.info("Loaded \(projectConfigs.count) project MCP server configs from \(projectConfigPath)")
            }
        }

        var merged = merge(global: globalConfigs, project: projectConfigs)

        // Resolve secrets in env vars
        if let resolver = secretsResolver {
            for i in merged.indices {
                var env = merged[i].env
                resolveSecrets(in: &env, secretsResolver: resolver)
                merged[i] = MCPServerConfig(
                    key: merged[i].key,
                    transport: merged[i].transport,
                    command: merged[i].command,
                    args: merged[i].args,
                    env: env,
                    url: merged[i].url
                )
            }
        }

        return merged
    }

    // MARK: - Parsing

    /// Parse a config file's data into server configs.
    static func parseConfigData(_ data: Data) throws -> [MCPServerConfig] {
        let configFile = try JSONDecoder().decode(MCPConfigFile.self, from: data)
        return configFile.servers.map { (key, entry) in
            entry.toConfig(key: key)
        }
    }

    // MARK: - Merging

    /// Merge global and project configs. Project configs with the same key override global.
    static func merge(global: [MCPServerConfig], project: [MCPServerConfig]) -> [MCPServerConfig] {
        var configsByKey: [String: MCPServerConfig] = [:]

        for config in global {
            configsByKey[config.key] = config
        }
        for config in project {
            configsByKey[config.key] = config // override
        }

        return Array(configsByKey.values)
    }

    // MARK: - Secrets Resolution

    /// Resolve `${secrets.key}` placeholders in environment variables.
    static func resolveSecrets(in env: inout [String: String], secretsResolver: (String) -> String?) {
        for (envKey, envValue) in env {
            let range = NSRange(envValue.startIndex..., in: envValue)
            if let match = secretsPattern.firstMatch(in: envValue, range: range) {
                let keyRange = Range(match.range(at: 1), in: envValue)!
                let secretKey = String(envValue[keyRange])
                env[envKey] = secretsResolver(secretKey) ?? ""
            }
        }
    }
}
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/MCP/MCPConfigLoader.swift GusTests/MCPConfigLoaderTests.swift
git commit -m "feat(6A): add MCPConfigLoader with project/global merge and secrets resolution"
```

---

### Task 5: MCPServerManager — Lifecycle

**Files:**
- Create: `Gus/Services/MCP/MCPServerManager.swift`

This manages server processes: launch on demand, keep-alive with idle timeout, clean shutdown.

- [ ] **Step 1: Implement MCPServerManager**

Create `Gus/Services/MCP/MCPServerManager.swift`:

```swift
import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "ServerManager")

/// Manages lifecycle of MCP server connections.
/// Launches on demand, keeps alive with idle timeout, shuts down on app quit.
final class MCPServerManager: @unchecked Sendable {
    /// Default idle timeout before shutting down an unused server (seconds).
    static let defaultIdleTimeout: TimeInterval = 300 // 5 minutes

    private let lock = NSLock()
    private var activeServers: [String: ManagedServer] = [:]
    private let idleTimeout: TimeInterval

    struct ManagedServer {
        let client: MCPClient
        let config: MCPServerConfig
        var lastUsed: Date
        var isHealthy: Bool
        var idleTimer: Task<Void, Never>?
    }

    init(idleTimeout: TimeInterval = MCPServerManager.defaultIdleTimeout) {
        self.idleTimeout = idleTimeout
    }

    // MARK: - Public API

    /// Get or launch an MCP client for the given config.
    /// If already running and healthy, returns the existing client.
    func client(for config: MCPServerConfig) async throws -> MCPClient {
        // Check for existing healthy client
        let existing: MCPClient? = lock.withLock {
            if var server = activeServers[config.key], server.isHealthy {
                server.lastUsed = Date()
                activeServers[config.key] = server
                resetIdleTimer(for: config.key)
                return server.client
            }
            return nil
        }

        if let existing { return existing }

        // Launch new server
        let transport = try createTransport(for: config)
        let client = MCPClient(serverKey: config.key, transport: transport)

        // Start stdio transport if applicable
        if let stdioTransport = transport as? StdioTransport {
            try stdioTransport.start()
        }

        // MCP handshake
        try await client.initialize()
        try await client.discoverTools()

        let managedServer = ManagedServer(
            client: client,
            config: config,
            lastUsed: Date(),
            isHealthy: true,
            idleTimer: nil
        )

        lock.withLock {
            activeServers[config.key] = managedServer
        }
        resetIdleTimer(for: config.key)

        logger.info("MCP server launched: \(config.key) (\(client.tools.count) tools)")
        return client
    }

    /// Mark a server as unhealthy and attempt one relaunch.
    func reportUnhealthy(serverKey: String) async -> MCPClient? {
        let config: MCPServerConfig? = lock.withLock {
            activeServers[serverKey]?.isHealthy = false
            return activeServers[serverKey]?.config
        }

        guard let config else { return nil }

        // Shut down the old one
        await shutdown(serverKey: serverKey)

        // Try one relaunch
        do {
            logger.info("Attempting relaunch of MCP server: \(serverKey)")
            return try await client(for: config)
        } catch {
            logger.error("Relaunch failed for MCP server \(serverKey): \(error.localizedDescription)")
            return nil
        }
    }

    /// All currently active and healthy tools across all servers.
    func allTools() -> [MCPTool] {
        lock.withLock {
            activeServers.values
                .filter(\.isHealthy)
                .flatMap(\.client.tools)
        }
    }

    /// Shut down a specific server.
    func shutdown(serverKey: String) async {
        let server: ManagedServer? = lock.withLock {
            activeServers.removeValue(forKey: serverKey)
        }
        if let server {
            server.idleTimer?.cancel()
            await server.client.shutdown()
            logger.info("MCP server shut down: \(serverKey)")
        }
    }

    /// Shut down all servers. Called on app quit.
    func shutdownAll() async {
        let servers: [ManagedServer] = lock.withLock {
            let all = Array(activeServers.values)
            activeServers.removeAll()
            return all
        }

        for server in servers {
            server.idleTimer?.cancel()
            await server.client.shutdown()
        }
        logger.info("All MCP servers shut down (\(servers.count) total)")
    }

    // MARK: - Private

    private func createTransport(for config: MCPServerConfig) throws -> MCPTransport {
        switch config.transport {
        case .stdio:
            guard let command = config.command else {
                throw MCPClientError.initializationFailed("Stdio config missing 'command'")
            }
            return StdioTransport(command: command, args: config.args, env: config.env)
        case .sse:
            guard let url = config.url else {
                throw MCPClientError.initializationFailed("SSE config missing 'url'")
            }
            return SSETransport(url: url)
        }
    }

    private func resetIdleTimer(for key: String) {
        lock.withLock {
            activeServers[key]?.idleTimer?.cancel()
            activeServers[key]?.idleTimer = Task { [weak self, idleTimeout] in
                try? await Task.sleep(for: .seconds(idleTimeout))
                guard !Task.isCancelled else { return }
                await self?.shutdown(serverKey: key)
                logger.info("MCP server idle-timed out: \(key)")
            }
        }
    }
}
```

- [ ] **Step 2: Run tests (build verification)**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Gus/Services/MCP/MCPServerManager.swift
git commit -m "feat(6A): add MCPServerManager with on-demand lifecycle and idle timeout"
```

---

### Task 6: MCPToolProvider — Validation + Pipeline Bridge

**Files:**
- Create: `Gus/Services/MCP/MCPToolProvider.swift`
- Create: `GusTests/MCPToolProviderTests.swift`

The bridge between MCP and the pipeline. Validates tool calls, converts schemas for LLM APIs, executes calls with audit logging.

- [ ] **Step 1: Write tests**

Create `GusTests/MCPToolProviderTests.swift`:

```swift
import Foundation
import Testing
@testable import Gus

struct MCPToolProviderTests {
    // MARK: - Tool call validation

    @Test func validatesExistingToolName() {
        let tools = [
            MCPTool(name: "read_file", description: "Read", inputSchemaJSON: "{}", serverKey: "fs"),
            MCPTool(name: "write_file", description: "Write", inputSchemaJSON: "{}", serverKey: "fs"),
        ]
        let result = MCPToolProvider.validateToolCall(name: "read_file", argumentsJSON: "{}", availableTools: tools)
        #expect(result == nil) // nil = no error
    }

    @Test func rejectsUnknownToolName() {
        let tools = [
            MCPTool(name: "read_file", description: "Read", inputSchemaJSON: "{}", serverKey: "fs"),
        ]
        let result = MCPToolProvider.validateToolCall(name: "delete_everything", argumentsJSON: "{}", availableTools: tools)
        #expect(result != nil)
        #expect(result!.contains("not found"))
    }

    @Test func rejectsMalformedArguments() {
        let tools = [
            MCPTool(name: "read_file", description: "Read", inputSchemaJSON: "{}", serverKey: "fs"),
        ]
        let result = MCPToolProvider.validateToolCall(name: "read_file", argumentsJSON: "not json!!!", availableTools: tools)
        #expect(result != nil)
        #expect(result!.contains("Invalid"))
    }

    @Test func rejectsToolNameWithPathSeparators() {
        let tools = [
            MCPTool(name: "read_file", description: "Read", inputSchemaJSON: "{}", serverKey: "fs"),
        ]
        let result = MCPToolProvider.validateToolCall(name: "../etc/passwd", argumentsJSON: "{}", availableTools: tools)
        #expect(result != nil)
    }

    // MARK: - Schema conversion

    @Test func convertsToolToOpenAIFormat() throws {
        let tool = MCPTool(
            name: "read_file",
            description: "Read a file from disk",
            inputSchemaJSON: "{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"}},\"required\":[\"path\"]}",
            serverKey: "fs"
        )
        let openAI = try MCPToolProvider.toolToOpenAISchema(tool)
        let json = try JSONSerialization.jsonObject(with: openAI) as! [String: Any]
        #expect(json["type"] as? String == "function")
        let function = json["function"] as! [String: Any]
        #expect(function["name"] as? String == "read_file")
        #expect(function["description"] as? String == "Read a file from disk")
    }

    // MARK: - LLM response parsing

    @Test func parsesToolCallsFromLLMResponse() throws {
        let response = """
        {
            "choices": [{
                "message": {
                    "tool_calls": [
                        {
                            "id": "call_1",
                            "type": "function",
                            "function": {
                                "name": "read_file",
                                "arguments": "{\\"path\\": \\"/tmp/test.txt\\"}"
                            }
                        }
                    ]
                }
            }]
        }
        """
        let calls = MCPToolProvider.parseToolCalls(from: response, availableTools: [
            MCPTool(name: "read_file", description: "", inputSchemaJSON: "{}", serverKey: "fs"),
        ])
        #expect(calls.count == 1)
        #expect(calls[0].name == "read_file")
        #expect(calls[0].serverKey == "fs")
    }

    @Test func returnsEmptyForNoToolCalls() {
        let response = """
        {
            "choices": [{
                "message": {
                    "content": "Here is the answer without tool calls."
                }
            }]
        }
        """
        let calls = MCPToolProvider.parseToolCalls(from: response, availableTools: [])
        #expect(calls.isEmpty)
    }
}
```

- [ ] **Step 2: Implement MCPToolProvider**

Create `Gus/Services/MCP/MCPToolProvider.swift`:

```swift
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
```

- [ ] **Step 3: Run tests**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Gus/Services/MCP/MCPToolProvider.swift GusTests/MCPToolProviderTests.swift
git commit -m "feat(6A): add MCPToolProvider with validation, schema conversion, and LLM parsing"
```

---

### Task 7: Pipeline Integration

**Files:**
- Modify: `Gus/Services/AgentPipeline.swift`
- Modify: `Gus/ViewModels/TaskIntakeViewModel.swift`

Wire MCPToolProvider into the pipeline. Add tool definitions to LLM prompts. Handle tool-use loop in step execution.

- [ ] **Step 1: Add toolProvider property to AgentPipeline**

In `Gus/Services/AgentPipeline.swift`, after the `contextIndex` property (around line 48), add:

```swift
    /// MCP tool provider — enables agent steps to discover and invoke MCP tools.
    var toolProvider: MCPToolProvider?
```

- [ ] **Step 2: Inject tool definitions into step prompts**

In `Gus/Services/AgentPipeline.swift`, find the enriched prompt construction (around line 927 where `enrichedPromptBase` is built). After the line:

```swift
enrichedPromptBase += "=== YOUR STEP INSTRUCTION ===\n\(step.instruction)\n\n"
```

Add:

```swift
            // MCP tool definitions
            if let toolProvider, !toolProvider.catalog.isEmpty {
                if let toolsJSON = toolProvider.catalogAsOpenAIJSON() {
                    enrichedPromptBase += """
                    === AVAILABLE TOOLS ===
                    You have access to the following MCP tools. To use a tool, include a "tool_calls" array in your JSON response:
                    {
                      "tool_calls": [{"name": "tool_name", "arguments": {"key": "value"}}],
                      "files": [...],
                      "commands": [...],
                      "summary": "...",
                      "confidence": 0.85
                    }

                    Available tools:
                    \(toolsJSON)


                    """
                }
            }
```

- [ ] **Step 3: Add tool-use loop in step output processing**

In `Gus/Services/AgentPipeline.swift`, find the `processStepOutput` method or the section after the LLM call returns output (around the smart execution path where `result.output` is processed). After the step output is received and before it's marked complete, add a tool execution loop.

Find the section where `processStepOutput` is called on the result (in the smart execution path, around where the step's output is stored). Before the step is marked complete, add:

```swift
                // Tool-use loop: if the output contains tool_calls, execute them and loop
                if let toolProvider {
                    var currentOutput = result.output
                    var toolRound = 0
                    let modelID = "\(provider.label):\(model)"

                    while toolRound < MCPToolProvider.maxToolRounds {
                        // Parse tool calls from the output
                        let toolCalls = MCPToolProvider.parseToolCalls(from: currentOutput, availableTools: toolProvider.catalog)
                        guard !toolCalls.isEmpty else { break }

                        toolRound += 1
                        var toolResults: [(name: String, result: MCPToolResult)] = []

                        for call in toolCalls {
                            // Validate
                            if let error = MCPToolProvider.validateToolCall(name: call.name, argumentsJSON: call.argumentsJSON, availableTools: toolProvider.catalog) {
                                logger.warning("Invalid tool call: \(error)")
                                auditLedger?.recordStep(.toolCallFailed(stepID: step.id, toolName: call.name, modelID: modelID, error: error), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: modelID)
                                toolResults.append((call.name, MCPToolResult(content: error, isError: true)))
                                continue
                            }

                            // Execute with recovery
                            let start = Date()
                            let toolResult = await toolProvider.executeWithRecovery(call: call)
                            let durationMs = Int(Date().timeIntervalSince(start) * 1000)

                            if toolResult.isError {
                                auditLedger?.recordStep(.toolCallFailed(stepID: step.id, toolName: call.name, modelID: modelID, error: toolResult.content), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: modelID)
                            } else {
                                auditLedger?.recordStep(.toolCallExecuted(stepID: step.id, toolName: call.name, serverKey: call.serverKey, modelID: modelID, durationMs: durationMs), taskID: taskID, personalityID: activePersonality?.id ?? "unknown", modelID: modelID)
                            }

                            toolResults.append((call.name, toolResult))
                        }

                        // Build tool results context and send back to LLM
                        var toolContext = "=== TOOL RESULTS ===\n"
                        for (name, result) in toolResults {
                            toolContext += "Tool: \(name)\n"
                            toolContext += "Status: \(result.isError ? "ERROR" : "SUCCESS")\n"
                            toolContext += "Output: \(String(result.content.prefix(5000)))\n\n"
                        }
                        toolContext += "Continue with your task based on these tool results. Return your final response as JSON.\n"

                        // Re-call LLM with tool results appended
                        let followUpPrompt = enrichedPromptBase + "\n\n=== PREVIOUS RESPONSE ===\n\(currentOutput)\n\n\(toolContext)"

                        // Use same provider/model for follow-up
                        let followUpResult = await APIProviderExecutor.execute(
                            provider: provider,
                            model: model,
                            systemPrompt: "",
                            userPrompt: followUpPrompt,
                            apiKey: apiKey,
                            temperature: roleTemperature ?? 0.7
                        )

                        guard case .success(let followUp) = followUpResult else { break }
                        currentOutput = followUp.output

                        // Update step output with latest
                        step.output = currentOutput
                    }
                }
```

**Note to implementer:** The exact insertion point depends on the execution path used. Look for where `result.output` is assigned to `step.output` after a successful LLM call in the "smart" execution path (the one that uses `APIProviderExecutor.execute` with structured JSON output). The tool loop goes between receiving the output and processing it with `processStepOutput`. You may need to adjust variable names (`provider`, `model`, `apiKey`, `enrichedPromptBase`, `roleTemperature`) to match what's in scope at that point.

- [ ] **Step 4: Wire MCPToolProvider in TaskIntakeViewModel**

In `Gus/ViewModels/TaskIntakeViewModel.swift`, after `pipeline.contextIndex = ProjectContextIndex(intelService: intelService)` (around line 582), add:

```swift
        // MCP tool provider — per-project + global server configs
        let mcpServerManager = MCPServerManager()
        let projectPath = task.project?.localFolderPath
        pipeline.toolProvider = MCPToolProvider(
            serverManager: mcpServerManager,
            configLoader: { MCPConfigLoader.loadConfigs(projectPath: projectPath) }
        )
        // Pre-load tool catalog
        Task {
            await pipeline.toolProvider?.refreshCatalog()
        }
```

- [ ] **Step 5: Run full test suite**

Run: `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' test 2>&1 | grep -E "(TEST SUCCEEDED|TEST FAILED)"`
Expected: TEST SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Gus/Services/AgentPipeline.swift Gus/ViewModels/TaskIntakeViewModel.swift
git commit -m "feat(6A): wire MCP tool-use loop into agent pipeline"
```

---

## Verification

1. **Build:** `xcodegen generate && xcodebuild -project Gus.xcodeproj -scheme Gus build` succeeds
2. **Tests:** All new + existing tests pass (0 failures)
3. **Config parsing:** `.gus/mcp.json` and `~/.config/gus/mcp-servers.json` parse correctly
4. **Config merging:** Project configs override global configs with the same key
5. **Secrets resolution:** `${secrets.xyz}` placeholders resolve via SecretsStore
6. **JSON-RPC:** Request/response/notification encode and decode correctly
7. **Tool discovery:** `listTools` parses MCP tool schemas into MCPTool structs
8. **Tool validation:** Rejects unknown tools, malformed JSON, path-separator injection
9. **Schema conversion:** MCPTool converts to OpenAI function-calling format
10. **Lifecycle:** Servers launch on demand, stay alive across back-to-back tasks, idle-timeout after 5 min
11. **Audit logging:** `toolCallExecuted` and `toolCallFailed` events include modelID
12. **Pipeline integration:** Tool definitions injected into step prompts, tool-use loop executes and feeds results back to LLM
