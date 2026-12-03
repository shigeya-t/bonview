import Foundation

/// A minimal Model Context Protocol server (JSON-RPC 2.0, one message per line on stdio) exposing
/// `GuideTools`. Only what a tools-only server needs: initialize, ping, tools/list, tools/call.
public final class MCPServer {
    public static let supportedProtocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let tools: GuideTools
    let name: String
    let version: String

    public init(tools: GuideTools, name: String = "bonview-epg", version: String) {
        self.tools = tools
        self.name = name
        self.version = version
    }

    static let instructions = """
    BonView (日本のデジタル放送ビューアー) が保存した番組表 (EPG) を参照するツールです。時刻は日本時間 (JST)。
    まず whats_on (放送中の番組) か search_programs (キーワード検索) を使い、詳細は get_program で取得してください。
    データは BonView が放送から取得して保存したもので、BonView を起動している間か、BonView --update-epg (画面を表示しない更新) を実行したときに更新されます。
    """

    /// Handle one line; returns the response line (nil for notifications and responses).
    public func handle(line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) else {
            return encode(error(id: NSNull(), code: -32700, message: "Parse error"))
        }
        if let batch = message as? [Any] {
            guard !batch.isEmpty else { return encode(error(id: NSNull(), code: -32600, message: "Invalid Request")) }
            let replies = batch.compactMap { handle(message: $0) }
            return replies.isEmpty ? nil : encode(replies)
        }
        return handle(message: message).flatMap(encode)
    }

    func handle(message: Any) -> [String: Any]? {
        guard let m = message as? [String: Any], let method = m["method"] as? String else {
            // A response to a request of ours (we send none) or garbage.
            if let m = message as? [String: Any], m["result"] != nil || m["error"] != nil { return nil }
            return error(id: (message as? [String: Any])?["id"] ?? NSNull(), code: -32600, message: "Invalid Request")
        }
        guard let id = m["id"], !(id is NSNull) else { return nil } // notification
        let params = m["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let version = Self.supportedProtocolVersions.contains(requested) ? requested : Self.supportedProtocolVersions[0]
            return result(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": name, "title": "BonView 番組表", "version": self.version],
                "instructions": Self.instructions,
            ])
        case "ping":
            return result(id: id, [:])
        case "tools/list":
            return result(id: id, ["tools": tools.definitions])
        case "tools/call":
            guard let tool = params["name"] as? String else {
                return error(id: id, code: -32602, message: "Missing tool name")
            }
            guard GuideTools.names.contains(tool) else {
                return error(id: id, code: -32602, message: "Unknown tool: \(tool)")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let value = try tools.call(tool, arguments: args)
                let text = String(decoding: (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8), as: UTF8.self)
                return result(id: id, ["content": [["type": "text", "text": text]], "isError": false])
            } catch {
                return result(id: id, ["content": [["type": "text", "text": String(describing: error)]], "isError": true])
            }
        case "resources/list":
            return result(id: id, ["resources": []])
        case "prompts/list":
            return result(id: id, ["prompts": []])
        default:
            return error(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func result(id: Any, _ value: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": value]
    }

    private func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func encode(_ value: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
