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
