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
}
