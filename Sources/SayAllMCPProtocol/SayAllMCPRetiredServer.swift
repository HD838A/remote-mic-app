import Foundation

/// Minimal MCP stdio surface kept after Local Agent access was retired.
///
/// This type deliberately has no file-system or environment access. It keeps
/// the published tool names so existing client configurations receive a clear
/// removal message instead of a generic process-start failure.
public final class SayAllMCPRetiredServer {
    public static let retiredMessage = """
    此 MCP 已经下线，请删除 sayall_history 配置。
    This MCP is retired. Remove the sayall_history configuration from your AI client.
    """
    public static let toolRetiredMessage = """
    此 MCP 已经下线，请删除 sayall_history 配置。删除后请重新打开当前客户端。
    This MCP is retired. Remove the sayall_history configuration, then reopen this client.
    """
    public static let latestProtocolVersion = "2025-11-25"
    public static let supportedProtocolVersions: Set<String> = [
        "2025-11-25",
        "2025-06-18",
        "2025-03-26",
        "2024-11-05",
        "2024-10-07",
    ]

    private var negotiatedProtocolVersion: String?

    public init() {}

    public func run() {
        FileHandle.standardError.write(
            Data("sayall_history is retired; no local history access is available.\n".utf8)
        )
        while let line = readLine(strippingNewline: true) {
            guard let response = response(forLine: line) else { continue }
            FileHandle.standardOutput.write(response)
            FileHandle.standardOutput.write(Data([0x0A]))
        }
    }

    public func response(forLine line: String) -> Data? {
        guard !line.isEmpty else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
              let request = object as? [String: Any]
        else {
            return errorResponse(id: NSNull(), code: -32700, message: "Parse error")
        }
        return response(for: request)
    }

    public func response(for request: [String: Any]) -> Data? {
        guard request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String
        else {
            return errorResponse(
                id: request["id"] ?? NSNull(),
                code: -32600,
                message: "Invalid Request"
            )
        }
        guard let identifier = request["id"] else { return nil }

        let parameters = request["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            if let requested = parameters["protocolVersion"] as? String,
               Self.supportedProtocolVersions.contains(requested) {
                negotiatedProtocolVersion = requested
            }
            return resultResponse(
                id: identifier,
                result: [
                    "protocolVersion": negotiatedProtocolVersion ?? Self.latestProtocolVersion,
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": [
                        "name": "sayall-remote-mic-history",
                        "version": "1.0.0",
                    ],
                    "instructions": Self.retiredMessage,
                ]
            )
        case "ping":
            return resultResponse(id: identifier, result: [:])
        case "tools/list":
            return resultResponse(id: identifier, result: ["tools": Self.tools])
        case "tools/call":
            return resultResponse(
                id: identifier,
                result: [
                    "isError": true,
                    "content": [["type": "text", "text": Self.toolRetiredMessage]],
                ]
            )
        default:
            return errorResponse(id: identifier, code: -32601, message: "Method not found")
        }
    }

    private func resultResponse(id: Any, result: Any) -> Data? {
        responseObject(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func errorResponse(id: Any, code: Int, message: String) -> Data? {
        responseObject([
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ])
    }

    private func responseObject(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
    }

    private static let tools: [[String: Any]] = [
        [
            "name": "list_transcript_apps",
            "title": "List SayAll transcript applications (retired)",
            "description": "此工具已下线，调用会返回删除提示。This tool is retired and returns removal instructions.",
            "inputSchema": ["type": "object", "additionalProperties": false],
            "outputSchema": [
                "type": "object",
                "additionalProperties": false,
                "required": ["applications", "skippedFileCount"],
                "properties": [
                    "applications": ["type": "array", "items": applicationSchema],
                    "skippedFileCount": ["type": "integer", "minimum": 0],
                ],
            ],
            "annotations": readOnlyAnnotations,
        ],
        [
            "name": "query_transcripts",
            "title": "Query SayAll transcripts (retired)",
            "description": "此工具已下线，调用会返回删除提示。This tool is retired and returns removal instructions.",
            "inputSchema": [
                "type": "object",
                "additionalProperties": false,
                "properties": [
                    "startedAtOrAfter": ["type": "string", "format": "date-time"],
                    "endedAtBefore": ["type": "string", "format": "date-time"],
                    "bundleIdentifiers": [
                        "type": "array",
                        "maxItems": 100,
                        "items": ["type": "string", "minLength": 1, "maxLength": 500],
                    ],
                    "order": ["type": "string", "enum": ["ascending", "descending"]],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 500],
                    "cursor": ["type": "string", "maxLength": 2048],
                ],
            ],
            "outputSchema": [
                "type": "object",
                "additionalProperties": false,
                "required": ["records", "nextCursor", "hasMore", "skippedFileCount"],
                "properties": [
                    "records": ["type": "array", "items": transcriptSchema],
                    "nextCursor": ["type": ["string", "null"]],
                    "hasMore": ["type": "boolean"],
                    "skippedFileCount": ["type": "integer", "minimum": 0],
                ],
            ],
            "annotations": readOnlyAnnotations,
        ],
    ]

    private static let readOnlyAnnotations: [String: Any] = [
        "readOnlyHint": true,
        "destructiveHint": false,
        "idempotentHint": true,
        "openWorldHint": false,
    ]

    private static let applicationSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "required": [
            "applicationName", "bundleIdentifier", "recordCount",
            "earliestEndedAt", "latestEndedAt",
        ],
        "properties": [
            "applicationName": ["type": "string"],
            "bundleIdentifier": ["type": "string"],
            "recordCount": ["type": "integer", "minimum": 0],
            "earliestEndedAt": ["type": "string", "format": "date-time"],
            "latestEndedAt": ["type": "string", "format": "date-time"],
        ],
    ]

    private static let transcriptSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "required": [
            "id", "startedAt", "endedAt", "localDateKey", "timeZoneIdentifier",
            "applicationName", "bundleIdentifier", "source", "text",
        ],
        "properties": [
            "id": ["type": "string", "format": "uuid"],
            "startedAt": ["type": "string", "format": "date-time"],
            "endedAt": ["type": "string", "format": "date-time"],
            "localDateKey": ["type": "string", "pattern": "^\\d{4}-\\d{2}-\\d{2}$"],
            "timeZoneIdentifier": ["type": "string"],
            "applicationName": ["type": "string"],
            "bundleIdentifier": ["type": "string"],
            "source": ["type": "string"],
            "text": ["type": "string"],
        ],
    ]
}
