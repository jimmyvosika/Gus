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
