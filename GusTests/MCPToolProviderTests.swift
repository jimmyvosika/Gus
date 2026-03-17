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
