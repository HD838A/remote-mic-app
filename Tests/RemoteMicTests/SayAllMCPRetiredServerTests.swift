import Foundation
import SayAllMCPProtocol
import Testing

@Suite("SayAll MCP retired server")
struct SayAllMCPRetiredServerTests {
    @Test func initializeReturnsRetiredInstructions() throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(
                forLine: request(
                    method: "initialize",
                    params: [
                        "protocolVersion": "2024-11-05",
                        "capabilities": [:],
                        "clientInfo": ["name": "test", "version": "1"],
                    ],
                    id: 1
                )
            )
        )

        let result = try #require(response["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2024-11-05")
        let instructions = try #require(result["instructions"] as? String)
        #expect(instructions.contains("已经下线"))
        #expect(instructions.contains("sayall_history"))
        let serverInfo = try #require(result["serverInfo"] as? [String: Any])
        #expect(serverInfo["name"] as? String == "sayall-remote-mic-history")
        let capabilities = try #require(result["capabilities"] as? [String: Any])
        #expect(capabilities["tools"] != nil)
    }

    @Test func toolsListKeepsPublishedNamesButMarksThemRetired() throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(
                forLine: request(method: "tools/list", id: 2)
            )
        )

        let result = try #require(response["result"] as? [String: Any])
        let tools = try #require(result["tools"] as? [[String: Any]])
        #expect(Set(tools.compactMap { $0["name"] as? String }) == Set([
            "list_transcript_apps", "query_transcripts",
        ]))
        for tool in tools {
            let description = try #require(tool["description"] as? String)
            #expect(description.contains("已经下线") || description.contains("retired"))
        }
    }

    @Test(arguments: ["list_transcript_apps", "query_transcripts", "unknown_tool"])
    func toolCallsReturnRemovalInstructions(toolName: String) throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(
                forLine: request(
                    method: "tools/call",
                    params: ["name": toolName, "arguments": [:]],
                    id: 3
                )
            )
        )

        let result = try #require(response["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true)
        #expect(result["structuredContent"] == nil)
        let content = try #require(result["content"] as? [[String: Any]])
        let text = try #require(content.first?["text"] as? String)
        #expect(text.contains("已经下线"))
        #expect(text.contains("sayall_history"))
    }

    @Test func notificationsAreIgnored() {
        let line = request(
            method: "notifications/initialized",
            params: [:],
            id: nil
        )
        #expect(SayAllMCPRetiredServer().response(forLine: line) == nil)
    }

    @Test func pingReturnsAnEmptyResult() throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(
                forLine: request(method: "ping", id: 4)
            )
        )
        let result = try #require(response["result"] as? [String: Any])
        #expect(result.isEmpty)
    }

    @Test func unknownMethodsReturnMethodNotFound() throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(
                forLine: request(method: "resources/list", id: 5)
            )
        )
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32601)
    }

    @Test func malformedLinesReturnParseError() throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(forLine: "{")
        )
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32700)
    }

    @Test func invalidRequestsReturnInvalidRequest() throws {
        let response = try decode(
            SayAllMCPRetiredServer().response(forLine: #"{"id":1}"#)
        )
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32600)
    }

    @Test func invalidNotificationWithoutIDIsIgnored() {
        #expect(
            SayAllMCPRetiredServer().response(
                forLine: #"{"jsonrpc":"2.0"}"#
            ) == nil
        )
    }

    @Test func retiredHelperSourceHasNoFileOrEnvironmentAccess() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mainSource = try String(
            contentsOf: root.appendingPathComponent("Sources/SayAllMCP/main.swift"),
            encoding: .utf8
        )
        let serverSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/SayAllMCPProtocol/SayAllMCPRetiredServer.swift"
            ),
            encoding: .utf8
        )

        #expect(mainSource.contains("arguments == [\"serve\"]"))
        #expect(!mainSource.contains("SayAllMCPKit"))
        #expect(!mainSource.contains("SAYALL_MCP_"))
        #expect(!serverSource.contains("FileManager"))
        #expect(!serverSource.contains("ProcessInfo"))
        #expect(!serverSource.contains("SAYALL_MCP_"))
        #expect(!serverSource.contains("access.json"))
        #expect(!serverSource.contains("Transcripts"))
        #expect(serverSource.contains("此 MCP 已经下线，请删除 sayall_history 配置。"))
    }

    private func request(
        method: String,
        params: [String: Any] = [:],
        id: Any?
    ) -> String {
        var object: [String: Any] = [
            "jsonrpc": "2.0",
            "method": method,
            "params": params,
        ]
        if let id {
            object["id"] = id
        }
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func decode(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
    }
}
