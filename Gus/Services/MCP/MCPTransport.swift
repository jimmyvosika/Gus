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
struct AnyCodable: Codable, @unchecked Sendable {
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
        // Avoid blocking the cooperative thread pool
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in
                continuation.resume()
            }
        }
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
