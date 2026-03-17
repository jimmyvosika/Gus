import Foundation
import Testing
@testable import Gus

struct MCPClientTests {
    // MARK: - JSON-RPC message construction

    @Test func jsonRpcRequestFormatsCorrectly() throws {
        let request = JSONRPCRequest(id: 1, method: "initialize", params: ["protocolVersion": AnyCodable("2024-11-05")])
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
}
