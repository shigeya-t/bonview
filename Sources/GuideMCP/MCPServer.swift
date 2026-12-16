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

    /// Longest request line read (`LineReader`): tool calls are a few hundred bytes.
    public static let maxLineLength = 1 << 20
    /// Most messages in one batch.
    public static let maxBatch = 64

    /// The reply to a line longer than `maxLineLength` (its content is dropped unread).
    public func lineTooLong() -> String? {
        encode(error(id: NSNull(), code: -32600, message: "Request too large"))
    }

    /// Handle one line; returns the response line (nil for notifications and responses).
    public func handle(line: String) -> String? {
        guard line.utf8.count <= Self.maxLineLength else { return lineTooLong() }
        guard let data = line.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) else {
            return encode(error(id: NSNull(), code: -32700, message: "Parse error"))
        }
        if let batch = message as? [Any] {
            guard !batch.isEmpty else { return encode(error(id: NSNull(), code: -32600, message: "Invalid Request")) }
            guard batch.count <= Self.maxBatch else {
                return encode(error(id: NSNull(), code: -32600, message: "Too many requests in one batch (at most \(Self.maxBatch))"))
            }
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

/// Reads newline-terminated lines from a file descriptor (stdin), never holding more than
/// `maxLength` bytes of one: a longer line is skipped up to its newline and reported as `nil`
/// inside `.some` (`readLine` would buffer it whole).
public final class LineReader {
    let fd: Int32
    let maxLength: Int
    private var buffer: [UInt8] = []
    private var start = 0
    private var eof = false

    public init(fd: Int32 = STDIN_FILENO, maxLength: Int = MCPServer.maxLineLength) {
        self.fd = fd
        self.maxLength = maxLength
    }

    /// The next line without its newline (a trailing `\r` is dropped too); `.some(nil)` for a line
    /// over `maxLength`; `nil` at the end of input.
    public func next() -> String?? {
        var skipping = false
        while true {
            if let nl = buffer[start...].firstIndex(of: UInt8(ascii: "\n")) {
                defer { start = nl + 1; compact() }
                if skipping || nl - start > maxLength { return .some(nil) }
                var end = nl
                if end > start, buffer[end - 1] == UInt8(ascii: "\r") { end -= 1 }
                return .some(String(decoding: buffer[start..<end], as: UTF8.self))
            }
            if buffer.count - start > maxLength {
                // Too long already: drop what is held and the rest of the line as it comes.
                skipping = true
                buffer.removeAll(keepingCapacity: true)
                start = 0
            }
            if eof {
                guard start < buffer.count else { return nil }
                defer { buffer.removeAll(); start = 0 }
                return skipping ? .some(nil) : .some(String(decoding: buffer[start...], as: UTF8.self))
            }
            var chunk = [UInt8](repeating: 0, count: 1 << 16)
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n > 0 {
                buffer.append(contentsOf: chunk[..<n])
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                eof = true
                if skipping && start >= buffer.count { return .some(nil) }
            }
        }
    }

    private func compact() {
        if start > 1 << 16 || start == buffer.count {
            buffer.removeFirst(start)
            start = 0
        }
    }
}
